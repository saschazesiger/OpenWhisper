"""OpenWhisper Live: a raw relay to Google's Gemini Live API for a LiteLLM proxy.

Why: LiteLLM's own /v1/realtime route drops Gemini's SMART mode, custom vocabulary,
language codes and interim transcripts. This file adds two routes that keep them:

    GET  /gemini/openwhisper/health    is the relay installed, is this key allowed?
    WS   /gemini/openwhisper/live      frames pass through unchanged, both ways

Install: put this file next to config.yaml and add to that config

    litellm_settings:
      callbacks: ["openwhisper_live.handler"]

Clients sign in with a normal LiteLLM key. The Gemini key stays on the server
(GEMINI_API_KEY or GOOGLE_API_KEY). Audio, transcripts and keys are never logged.

The routes live below /gemini/ because LiteLLM lets non-admin virtual keys call its
known provider prefixes only, and answers 401 or 403 on any other custom path.
"""

import asyncio
import contextlib
import json
import logging
import os
import ssl

import certifi
from fastapi import APIRouter, Depends, Request, WebSocket, WebSocketDisconnect
from fastapi.responses import JSONResponse
from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed, InvalidStatus, WebSocketException

from litellm._logging import verbose_proxy_logger as log
from litellm.integrations.custom_logger import CustomLogger
from litellm.proxy._types import UserAPIKeyAuth
from litellm.proxy.auth.user_api_key_auth import user_api_key_auth, user_api_key_auth_websocket
from litellm.proxy.proxy_server import app

MODEL = "gemini-transcribe-live-1"
HEALTH_PATH = "/gemini/openwhisper/health"
LIVE_PATH = "/gemini/openwhisper/live"

GEMINI_BASE = "wss://generativelanguage.googleapis.com"
GEMINI_PATH = "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"

MAX_FRAME = 1024 * 1024  # 1 MiB, about 24 s of 16 kHz audio in one frame
MAX_SESSION = 12 * 60  # seconds; dictations last up to 10 minutes
SETUP_TIMEOUT = 15  # seconds the client has to send its first frame
CONNECT_TIMEOUT = 5  # seconds to reach Google; the app itself gives up after 8

# System certificates (or SSL_CERT_FILE) plus the bundle LiteLLM's HTTP client uses.
TLS = ssl.create_default_context()
TLS.load_verify_locations(certifi.where())

# At DEBUG level the websockets library logs headers and frames, so the Gemini key and
# the transcripts. Its logger for the Google side therefore never goes below WARNING.
quiet = logging.getLogger("openwhisper_live.websockets")
quiet.setLevel(logging.WARNING)

router = APIRouter()


class RelayError(Exception):
    """Ends a session: one JSON error frame, then a close with this code and reason."""

    def __init__(self, code: str, message: str, close_code: int, reason: str | None = None):
        super().__init__(message)
        self.code, self.message, self.close_code = code, message, close_code
        self.reason = message if reason is None else reason


def gemini_key() -> str:
    return (os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY") or "").strip()


# --- sign-in -----------------------------------------------------------------


async def release_budget(user: UserAPIKeyAuth) -> None:
    """Auth may reserve budget for the call it expects. This traffic is not billed by
    LiteLLM, so hand the reservation back at once or it would block the key for a while."""
    if getattr(user, "budget_reservation", None):
        from litellm.proxy.spend_tracking.budget_reservation import release_budget_reservation

        await release_budget_reservation(user.budget_reservation)


async def http_auth(request: Request) -> None:
    """LiteLLM's normal key check, told which model this is about. A key limited to
    other models therefore fails here already and not only when dictation starts."""

    async def body() -> bytes:
        return json.dumps({"model": MODEL}).encode()

    request.body = body  # type: ignore[method-assign]  # LiteLLM does the same for WebSockets
    user = await user_api_key_auth(request=request, api_key=request.headers.get("authorization", ""))
    await release_budget(user)


async def live_auth(websocket: WebSocket) -> None:
    """The same check for the WebSocket. LiteLLM takes the model from ?model= and
    refuses the handshake with HTTP 403 if the key is bad or may not use the model.

    It does the same when its database is down. The app would then blame the key and
    give up, so that case is answered with 503, which means: try again."""
    refusal: list = []
    close = websocket.close

    async def remember(*args, **kwargs) -> None:
        refusal[:] = [args, kwargs]

    websocket.close = remember  # type: ignore[method-assign]
    try:
        user = await user_api_key_auth_websocket(websocket)
    except Exception as error:
        websocket.close = close  # type: ignore[method-assign]
        cause = error.__context__ or error
        code = str(getattr(cause, "code", None) or getattr(cause, "status_code", None) or "")
        if code.startswith("5"):
            with contextlib.suppress(Exception):  # a server without this ASGI extension
                await websocket.send_denial_response(JSONResponse({"error": {"code": "unavailable"}}, status_code=503))
                refusal.clear()
        if refusal:
            await close(*refusal[0], **refusal[1])
        raise
    websocket.close = close  # type: ignore[method-assign]
    await release_budget(user)


# --- routes ------------------------------------------------------------------


@router.get(HEALTH_PATH, dependencies=[Depends(http_auth)])
async def health() -> dict:
    return {"service": "openwhisper-live", "version": 1, "model": MODEL, "gemini_key": bool(gemini_key())}


@router.get(LIVE_PATH)
async def live_without_upgrade() -> JSONResponse:
    """A WebSocket request lands here if a reverse proxy dropped its Upgrade header.
    Without this route it would reach LiteLLM's catch-all and return a puzzling error."""
    message = (
        "This address needs a WebSocket. If OpenWhisper shows this message, "
        "the reverse proxy in front of LiteLLM does not pass WebSockets on."
    )
    return JSONResponse({"error": {"code": "websocket_required", "message": message}}, status_code=426)


@router.websocket(LIVE_PATH, dependencies=[Depends(live_auth)])
async def live(websocket: WebSocket) -> None:
    await websocket.accept()
    try:
        # The key was checked against this query value, so it must be our model.
        if websocket.query_params.get("model") != MODEL:
            raise RelayError("bad_request", f"Only ?model={MODEL} is allowed.", 1008)
        if not gemini_key():
            raise RelayError("gemini_key_missing", "GEMINI_API_KEY is not set on the LiteLLM server.", 1011)
        await relay(websocket, await read_setup(websocket))
    except WebSocketDisconnect:
        pass  # the client left, nobody to tell
    except RelayError as error:
        log.warning("openwhisper-live: %s: %s", error.code, error.message)
        await close(websocket, error)


async def close(websocket: WebSocket, error: RelayError) -> None:
    frame = json.dumps({"error": {"code": error.code, "message": error.message}})
    # A close reason may hold 123 bytes; cut there without splitting a character.
    reason = error.reason.encode()[:123].decode(errors="ignore")
    with contextlib.suppress(Exception):  # the client may be gone by now
        await websocket.send_text(frame)
        await websocket.close(error.close_code, reason)


# --- relay -------------------------------------------------------------------


async def receive(websocket: WebSocket) -> str | bytes:
    """Next client frame, text or binary, exactly as sent."""
    message = await websocket.receive()
    if message["type"] == "websocket.disconnect":
        raise WebSocketDisconnect(message.get("code") or 1005)
    text = message.get("text")
    frame = text if text is not None else message["bytes"]
    if len(frame) > MAX_FRAME:
        raise RelayError("bad_request", f"Frame larger than {MAX_FRAME} bytes.", 1008)
    return frame


async def read_setup(websocket: WebSocket) -> str | bytes:
    """The first frame must be a setup for our model. It is forwarded unchanged."""

    def unique(pairs: list) -> dict:
        # A repeated "model" could be read differently here and at Google.
        if len(dict(pairs)) != len(pairs):
            raise ValueError("duplicate key")
        return dict(pairs)

    try:
        frame = await asyncio.wait_for(receive(websocket), SETUP_TIMEOUT)
        message = json.loads(frame, object_pairs_hook=unique)
        valid = list(message) == ["setup"] and message["setup"]["model"] == f"models/{MODEL}"
    except asyncio.TimeoutError:
        raise RelayError("bad_request", "No setup frame received.", 1008) from None
    except (ValueError, TypeError, KeyError, RecursionError):
        valid = False
    if not valid:
        raise RelayError("bad_request", f"The first frame must be a setup for models/{MODEL}.", 1008)
    return frame


async def relay(websocket: WebSocket, setup: str | bytes) -> None:
    url = (os.getenv("GEMINI_LIVE_BASE") or GEMINI_BASE).rstrip("/") + GEMINI_PATH
    key = gemini_key()
    try:
        gemini = await connect(
            url,
            additional_headers={"x-goog-api-key": key},
            ssl=TLS if url.startswith("wss:") else None,
            compression=None,
            max_size=MAX_FRAME,
            open_timeout=CONNECT_TIMEOUT,
            close_timeout=2,
            logger=quiet,
        )
    except InvalidStatus as error:
        status = error.response.status_code
        code, close_code = ("gemini_refused", 1008) if 400 <= status < 500 else ("gemini_unreachable", 1011)
        if status == 429:
            code, close_code = "gemini_quota", 1011
        raise RelayError(code, f"Google answered HTTP {status}.", close_code) from None
    except (OSError, asyncio.TimeoutError, WebSocketException) as error:
        raise RelayError("gemini_unreachable", f"No connection to Google ({type(error).__name__}).", 1011) from None

    async def upstream() -> None:
        await gemini.send(setup)
        while True:
            await gemini.send(await receive(websocket))

    async def downstream() -> None:
        while True:
            frame = await gemini.recv()
            await (websocket.send_text(frame) if isinstance(frame, str) else websocket.send_bytes(frame))

    # Both directions run until one side ends. Then the other task is cancelled and
    # awaited, and the Google socket is closed, whatever the reason was.
    tasks = [asyncio.create_task(downstream()), asyncio.create_task(upstream())]
    try:
        done, _ = await asyncio.wait(tasks, timeout=MAX_SESSION, return_when=asyncio.FIRST_COMPLETED)
        if not done:
            raise RelayError("bad_request", f"Session longer than {MAX_SESSION // 60} minutes.", 1008)
        # If the send side noticed Google's close first, what Google said before it is
        # still queued: let the receive side deliver that.
        if tasks[0] not in done and isinstance(tasks[1].exception(), ConnectionClosed):
            await asyncio.wait(tasks[:1], timeout=2)
        await next(task for task in tasks if task.done())
    except ConnectionClosed:
        await google_closed(websocket, gemini.close_code, gemini.close_reason or "", key)
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        await gemini.close()


async def google_closed(websocket: WebSocket, code: int | None, reason: str, key: str) -> None:
    """Pass Google's close on. Anything but a normal close also gets an error frame."""
    reason = reason.replace(key, "***")  # Google quotes the key in some refusals
    if code in (1000, 1001, 1005):
        with contextlib.suppress(Exception):
            await websocket.close(1000 if code == 1005 else code, reason)
        return
    if code in (None, 1006, 1015):  # no close frame was received; these cannot be sent
        raise RelayError("gemini_unreachable", "The connection to Google was lost.", 1011)
    # 1007 and 1008 mean Google rejected the request or the key; the rest are its own faults.
    name = "gemini_refused" if code in (1003, 1007, 1008) else "gemini_unreachable"
    if "quota" in reason.lower() or "resource_exhausted" in reason.lower():
        name = "gemini_quota"
    raise RelayError(name, reason or f"Google closed the session with code {code}.", code, reason)


# --- registration ------------------------------------------------------------

# In front of LiteLLM's catch-all /gemini/{endpoint:path}. LiteLLM can load this file
# more than once, so routes from an earlier load are replaced and not doubled.
app.router.routes[:] = [
    *router.routes,
    *(route for route in app.router.routes if getattr(route, "path", None) not in (HEALTH_PATH, LIVE_PATH)),
]


class OpenWhisperLive(CustomLogger):
    """Does nothing. LiteLLM needs an object to load; loading it registers the routes."""


handler = OpenWhisperLive()
