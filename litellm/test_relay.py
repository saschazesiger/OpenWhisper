"""Checks the whole contract of openwhisper_live.py against a real LiteLLM.

    pip install 'litellm[proxy]'      (Python 3.11 or newer)
    python test_relay.py

Google is played by a small server in this script; for the transcription checks it uses
mock_gemini.py. Nothing leaves the machine. Exit code 0 means every check passed. With
DATABASE_URL set (PostgreSQL, `prisma generate` done) virtual keys are checked as well.
"""

import asyncio
import base64
import contextlib
import http
import json
import os
import pathlib
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

import mock_gemini
from websockets.asyncio.client import connect
from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed, InvalidStatus

HERE = pathlib.Path(__file__).resolve().parent
MODEL = "gemini-transcribe-live-1"
MASTER = "sk-test-master"
GEMINI_KEY = "AIzaTESTKEYTESTKEY"
HEALTH = "/gemini/openwhisper/health"
LIVE = "/gemini/openwhisper/live"
SETUP = {"setup": {"model": f"models/{MODEL}"}}
START_TIMEOUT = 90

failures: list[str] = []


def check(name: str, ok: bool, detail: object = "") -> None:
    print(f"{'ok  ' if ok else 'FAIL'} {name}" + ("" if ok else f"   got: {detail!r}"), flush=True)
    if not ok:
        failures.append(name)


# --- the fake Google ---------------------------------------------------------


class Google:
    """`mode` decides how the next connection behaves."""

    def __init__(self) -> None:
        self.mode = "echo"
        self.frames: list[str | bytes] = []  # everything the last connection sent
        self.headers = None
        self.path = ""
        self.open = 0

    def request(self, connection, request):
        self.headers, self.path = request.headers, request.path
        if self.mode.isdigit():
            return connection.respond(http.HTTPStatus(int(self.mode)), "no")

    async def session(self, ws) -> None:
        self.open += 1
        try:
            if self.mode == "mock":
                return await mock_gemini.session(ws)
            frames = self.frames = []
            async for frame in ws:
                frames.append(frame)
                if self.mode == "echo":
                    await ws.send(frame)
                elif self.mode == "key_in_reason":
                    return await ws.close(1008, f"Consumer 'api_key:{GEMINI_KEY}' has been suspended.")
                elif self.mode == "last_words":
                    await ws.send("one")
                    await ws.send("two")
                    return await ws.close(1011, "You exceeded your current quota")
                elif self.mode == "normal_close":
                    return await ws.close(1000, "bye")
                elif self.mode == "vanish":
                    return ws.transport.abort()
        except ConnectionClosed:
            pass
        finally:
            self.open -= 1

    async def idle(self, seconds: float = 3) -> bool:
        """True once no connection from the relay is left."""
        end = time.monotonic() + seconds
        while self.open and time.monotonic() < end:
            await asyncio.sleep(0.02)
        return self.open == 0


# --- LiteLLM -----------------------------------------------------------------


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class LiteLLM:
    def __init__(self, google_port: int, gemini_key: str | None) -> None:
        self.port = free_port()
        self.log = tempfile.TemporaryFile("w+")
        env = {
            **os.environ,
            "LITELLM_MASTER_KEY": MASTER,
            "LITELLM_LOCAL_MODEL_COST_MAP": "True",
            "GEMINI_LIVE_BASE": f"ws://127.0.0.1:{google_port}",
            "NO_PROXY": "127.0.0.1,localhost",
            "no_proxy": "127.0.0.1,localhost",
        }
        for name in ("GEMINI_API_KEY", "GOOGLE_API_KEY"):
            env.pop(name, None)
        if gemini_key:
            env["GEMINI_API_KEY"] = gemini_key
        else:
            env.pop("DATABASE_URL", None)
        beside = pathlib.Path(sys.executable).parent / "litellm"
        self.process = subprocess.Popen(
            [str(beside) if beside.exists() else shutil.which("litellm") or "litellm",
             "--config", str(HERE / "config.yaml"), "--host", "127.0.0.1", "--port", str(self.port)],
            env=env, stdout=self.log, stderr=subprocess.STDOUT, start_new_session=True,
        )  # fmt: skip

    def output(self) -> str:
        self.log.seek(0)
        return self.log.read()

    def get(self, path: str, key: str | None = None, body: object = None) -> tuple[int, dict]:
        headers = {"Content-Type": "application/json"}
        if key:
            headers["Authorization"] = f"Bearer {key}"
        data = None if body is None else json.dumps(body).encode()
        request = urllib.request.Request(f"http://127.0.0.1:{self.port}{path}", data, headers)
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            with opener.open(request, timeout=20) as response:
                return response.status, json.loads(response.read())
        except urllib.error.HTTPError as error:
            with contextlib.suppress(ValueError):
                return error.code, json.loads(error.read())
            return error.code, {}

    async def ready(self) -> None:
        end = time.monotonic() + START_TIMEOUT
        while time.monotonic() < end and self.process.poll() is None:
            with contextlib.suppress(OSError, ValueError):
                if (await asyncio.to_thread(self.get, "/health/liveliness"))[0] == 200:
                    return
            await asyncio.sleep(0.3)
        raise SystemExit(f"LiteLLM did not start:\n{self.output()[-4000:]}")

    def live(self, key: str = MASTER, query: str = f"?model={MODEL}"):
        return connect(
            f"ws://127.0.0.1:{self.port}{LIVE}{query}",
            additional_headers={"Authorization": f"Bearer {key}"},
            compression=None,
        )

    def stop(self) -> None:
        with contextlib.suppress(ProcessLookupError):
            os.killpg(self.process.pid, signal.SIGTERM)
        try:
            self.process.wait(10)
        except subprocess.TimeoutExpired:
            os.killpg(self.process.pid, signal.SIGKILL)


# --- helpers -----------------------------------------------------------------


async def ending(ws) -> tuple[list, str | None, int | None, str]:
    """Read to the end: (normal frames, error code, close code, close reason)."""
    frames, error = [], None
    try:
        async with asyncio.timeout(8):
            while True:
                frame = await ws.recv()
                parsed = json.loads(frame) if frame[:1] in ("{", b"{") else {}
                if "error" in parsed:
                    error = parsed["error"]["code"]
                    assert parsed["error"]["message"] and isinstance(frame, str)
                else:
                    frames.append(frame)
    except ConnectionClosed:
        pass
    return frames, error, ws.close_code, ws.close_reason or ""


async def refused(proxy: LiteLLM, first_frame: str | bytes | None = json.dumps(SETUP), **kwargs):
    """Open a session that is expected to fail: (error code, close code, close reason)."""
    async with proxy.live(**kwargs) as ws:
        if first_frame is not None:
            with contextlib.suppress(ConnectionClosed):  # the error may be faster
                await ws.send(first_frame)
        _, error, code, reason = await ending(ws)
        return error, code, reason


async def handshake_status(proxy: LiteLLM, **kwargs) -> int:
    try:
        async with proxy.live(**kwargs):
            return 101
    except InvalidStatus as error:
        return error.response.status_code


def audio(chunk: bytes) -> str:
    data = base64.b64encode(chunk).decode()
    return json.dumps({"realtimeInput": {"audio": {"data": data, "mimeType": "audio/pcm;rate=16000"}}})


# --- checks ------------------------------------------------------------------


async def check_access(proxy: LiteLLM, keyless: LiteLLM) -> None:
    status, body = proxy.get(HEALTH, MASTER)
    expected = {"service": "openwhisper-live", "version": 1, "model": MODEL, "gemini_key": True}
    check("health with a good key", (status, body) == (200, expected), (status, body))
    status, _ = proxy.get(HEALTH, "sk-wrong")
    check("health with a bad key", status in (400, 401, 403), status)
    status, _ = proxy.get(HEALTH)
    check("health without a key", status in (401, 403), status)
    status, body = keyless.get(HEALTH, MASTER)
    check("health reports a missing Gemini key", status == 200 and body.get("gemini_key") is False, body)

    status, _ = proxy.get(LIVE, MASTER)
    check("live without a WebSocket upgrade", status == 426, status)
    status = await handshake_status(proxy, key="sk-wrong")
    check("live with a bad key", status in (401, 403), status)
    result = await refused(keyless, None)
    check("live without a Gemini key", result[:2] == ("gemini_key_missing", 1011), result)


async def check_virtual_keys(proxy: LiteLLM) -> None:
    def key(**options) -> str:
        return proxy.get("/key/generate", MASTER, options)[1]["key"]

    for name, value, allowed in (
        ("unrestricted", key(), True),
        ("limited to this model", key(models=[MODEL]), True),
        ("limited to another model", key(models=["other-model"]), False),
        ("the one the app and the README ask for", key(models=[MODEL], allowed_routes=[HEALTH, LIVE]), True),
    ):
        status, _ = proxy.get(HEALTH, value)
        check(f"virtual key, {name}: health", (status == 200) == allowed, status)
        status = await handshake_status(proxy, key=value)
        check(f"virtual key, {name}: live", status == (101 if allowed else 403), status)

    # `value` is the last one. LiteLLM would pass these on to Google with the server's key.
    for path in ("/gemini/v1beta/files", "/v1/models", "/key/info"):
        status, answer = proxy.get(path, value)
        check(f"and it opens nothing else: {path}", status in (401, 403), (status, answer))
    # The app reads this sentence to tell a limited key from a wrong one.
    said = str(proxy.get("/v1/models", value)[1]).lower()
    check("LiteLLM says that it is about the route", "route" in said and "allowed" in said, said)
    said = str(proxy.get("/v1/models", "sk-wrong")[1]).lower()
    check("and does not say so for a wrong key", not ("route" in said and "allowed" in said), said)


async def check_bad_requests(proxy: LiteLLM, google: Google) -> None:
    google.mode, google.path = "echo", ""
    bad = ("bad_request", 1008)
    for name, result in (
        ("wrong model in the query", await refused(proxy, query="?model=gemini-3.8-live")),
        ("no model in the query", await refused(proxy, query="")),
        ("first frame is not a setup", await refused(proxy, '{"realtimeInput":{"activityStart":{}}}')),
        ("first frame is not JSON", await refused(proxy, b"\x00\x01")),
        ("setup for another model", await refused(proxy, '{"setup":{"model":"models/gemini-3.8-live"}}')),
        ("setup names the model twice", await refused(
            proxy, '{"setup":{"model":"models/gemini-3.8-live","model":"models/%s"}}' % MODEL)),
    ):  # fmt: skip
        check(name, result[:2] == bad, result)
    check("none of these reached Google", google.path == "", google.path)

    async with proxy.live() as ws:
        await ws.send(json.dumps(SETUP))
        await ws.recv()
        await ws.send(b"x" * (1024 * 1024 + 1))
        result = await ending(ws)
    check("frame over 1 MiB", result[1:3] == bad, result[1:])


async def check_bytes(proxy: LiteLLM, google: Google) -> None:
    google.mode = "echo"
    sent = [
        # Odd spacing, key order and escapes must survive.
        '{ "setup" :{"inputAudioTranscription":{"mode":"SMART","languageCodes":["de-CH","en"],'
        f'"customVocabulary":["Zürich","\\u00c4hm"]}},  "model":"models/{MODEL}"}} }}\n',
        '{"realtimeInput":  {"activityStart":{}}}',
        "ümläut 🎙",
        os.urandom(70_000),
        b"",
        os.urandom(1024 * 1024),
    ]
    async with proxy.live() as ws:
        received = []
        for frame in sent:
            await ws.send(frame)
            received.append(await ws.recv())
    check("client to Google, byte for byte, text stays text", google.frames == sent, [len(f) for f in google.frames])
    check("Google to client, byte for byte, text stays text", received == sent, [len(f) for f in received])
    check("Google gets the Gemini key", google.headers.get("x-goog-api-key") == GEMINI_KEY)
    check("Google does not get the LiteLLM key", MASTER not in str(google.headers), str(google.headers))
    check("Google path", google.path.endswith("v1beta.GenerativeService.BidiGenerateContent"), google.path)


async def dictate(proxy: LiteLLM, mode: str) -> tuple[list[str], str, float]:
    """One dictation against mock_gemini: (interims before the end, final, first interim in s)."""
    setup = {"setup": {**SETUP["setup"], "inputAudioTranscription": {"mode": mode}}}
    interims, final, first = [], "", 0.0
    async with proxy.live() as ws, asyncio.timeout(10):
        await ws.send(json.dumps(setup))
        assert "setupComplete" in json.loads(await ws.recv())
        await ws.send('{"realtimeInput":{"activityStart":{}}}')
        started = time.monotonic()
        for _ in range(10):  # 1 s of sound
            await ws.send(audio(b"\x01\x02" * 1600))
        while len(interims) < 4:
            interims.append(json.loads(await ws.recv())["serverContent"]["interimInputTranscription"]["text"])
            first = first or time.monotonic() - started
        await ws.send('{"realtimeInput":{"activityEnd":{}}}')
        while True:
            content = json.loads(await ws.recv())["serverContent"]
            final = content.get("inputTranscription", {}).get("text", final)
            if content.get("turnComplete"):
                return interims, final, first


async def check_dictation(proxy: LiteLLM, google: Google) -> None:
    google.mode = "mock"
    with contextlib.redirect_stdout(None):  # the mock's own log
        (interims, smart, first), (_, verbatim, _) = await asyncio.gather(
            dictate(proxy, "SMART"), dictate(proxy, "VERBATIM")
        )
        await google.idle()
    check("interim transcripts grow while speaking", interims[0] in interims[3] and len(interims[3]) > len(interims[0]))
    check("interim arrives at once", first < 0.5, first)
    check(
        "two parallel sessions keep their own mode",
        (smart, verbatim) == (mock_gemini.SMART, mock_gemini.VERBATIM),
        (smart, verbatim),
    )


async def check_google_faults(proxy: LiteLLM, google: Google) -> None:
    google.mode = "403"
    result = await refused(proxy)
    check("Google refuses the handshake", result[:2] == ("gemini_refused", 1008), result)
    google.mode = "503"
    result = await refused(proxy)
    check("Google answers 503", result[:2] == ("gemini_unreachable", 1011), result)
    google.mode = "429"
    result = await refused(proxy)
    check("Google answers 429", result[:2] == ("gemini_quota", 1011), result)
    google.mode = "key_in_reason"
    result = await refused(proxy)
    expected = ("gemini_refused", 1008, "Consumer 'api_key:***' has been suspended.")
    check("Google's close is passed on, without the key", result == expected, result)
    google.mode = "vanish"
    result = await refused(proxy)
    check("connection to Google breaks", result[:2] == ("gemini_unreachable", 1011), result)

    async def close_after(mode: str):
        google.mode = mode
        async with proxy.live() as ws:
            await ws.send(json.dumps(SETUP))
            return await ending(ws)

    result = await close_after("last_words")
    expected = (["one", "two"], "gemini_quota", 1011, "You exceeded your current quota")
    check("frames before Google's close arrive, and a used-up quota is named", result == expected, result)
    result = await close_after("normal_close")
    check("normal close is no error", result == ([], None, 1000, "bye"), result)


async def check_client_leaves(proxy: LiteLLM, google: Google) -> None:
    google.mode = "echo"
    for name, leave in (("closes", lambda ws: ws.close()), ("vanishes", lambda ws: ws.transport.abort())):
        async with proxy.live() as ws:
            await ws.send(json.dumps(SETUP))
            await ws.recv()
            await ws.send(audio(b"\x01\x02" * 1600))
            was_open = google.open
            if (result := leave(ws)) is not None:
                await result
            check(f"client {name}: Google side is closed", was_open == 1 and await google.idle(), google.open)


async def main() -> None:
    started = time.monotonic()
    google = Google()
    port = free_port()
    options = {"compression": None, "max_size": None, "process_request": google.request}
    server = await serve(google.session, "127.0.0.1", port, **options)
    proxy, keyless = LiteLLM(port, GEMINI_KEY), LiteLLM(port, None)
    try:
        await asyncio.gather(proxy.ready(), keyless.ready())
        print(f"LiteLLM is up after {time.monotonic() - started:.0f} s", flush=True)
        await check_access(proxy, keyless)
        if os.getenv("DATABASE_URL"):
            await check_virtual_keys(proxy)
        elif os.getenv("CI") and sys.platform == "linux":
            check("virtual keys are checked in CI", False, "DATABASE_URL is not set")
        else:
            print("----  virtual keys: skipped, DATABASE_URL is not set")
        await check_bad_requests(proxy, google)
        await check_bytes(proxy, google)
        await check_dictation(proxy, google)
        await check_google_faults(proxy, google)
        await check_client_leaves(proxy, google)
        check("no connection to Google is left", await google.idle(), google.open)
        server.close()
        await server.wait_closed()
        result = await refused(proxy)
        check("Google cannot be reached", result[:2] == ("gemini_unreachable", 1011), result)
        output = proxy.output()
        leaked = [w for w in (GEMINI_KEY, MASTER, "Zürich", "treffen", "never retrieved") if w in output]
        check("no key, transcript or lost task in LiteLLM's log", not leaked, leaked)
        if failures:
            print(f"\n--- LiteLLM log ---\n{output[-6000:]}")
    finally:
        proxy.stop()
        keyless.stop()
    print(f"\n{len(failures)} failed, {time.monotonic() - started:.0f} s")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    asyncio.run(main())
