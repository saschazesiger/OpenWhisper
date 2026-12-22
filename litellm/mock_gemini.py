"""A stand-in for the Gemini Live transcription API, for tests without Google or a key.

    python mock_gemini.py --port 9911
    GEMINI_LIVE_BASE=ws://127.0.0.1:9911 GEMINI_API_KEY=test litellm --config config.yaml

It answers like the real service: setup -> setupComplete, growing interim transcripts
while audio arrives, and after activityEnd the final transcript, generationComplete and
turnComplete. Google sends its JSON in binary frames, so this does too; set
MOCK_FRAMES=text for text frames.

MOCK_SCENARIO selects a fault:
    normal           no fault (default)
    empty_final      the final transcript is empty
    truncated_final  the final transcript has the first 3 words only (SMART mode only)
    drop_midway      closes with 1011 after 2 s of audio (first connection only)
    never_final      no answer to activityEnd (first connection only)
    refuse_key       closes with 1008 and an API key message after setup (the real
                     service was seen to use 1007 for an invalid key)
    slow_setup       setupComplete takes 1.5 s

One JSON line per event goes to stdout. Audio is only ever counted, never logged.
"""

import argparse
import asyncio
import base64
import contextlib
import itertools
import json
import os

from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

VERBATIM = "Ähm also ich wollte äh kurz fragen ob wir uns morgen um zehn Uhr treffen können"
SMART = "Ich wollte kurz fragen, ob wir uns morgen um zehn Uhr treffen können."
SCENARIOS = (
    "normal", "empty_final", "truncated_final", "drop_midway", "never_final", "refuse_key", "slow_setup",
)  # fmt: skip

BYTES_PER_SECOND = 16000 * 2  # 16 kHz, 16 bit, mono
BYTES_PER_WORD = BYTES_PER_SECOND // 4  # one interim word per 250 ms of audio
FINAL_DELAY = 0.3

numbers = itertools.count(1)


def log(connection: int, event: str, **fields) -> None:
    print(json.dumps({"connection": connection, "event": event, **fields}, ensure_ascii=False), flush=True)


async def session(ws) -> None:
    number = next(numbers)
    log(number, "open", path=ws.request.path, has_key=bool(ws.request.headers.get("x-goog-api-key")))
    total = {"audio_bytes": 0, "audio_frames": 0}
    try:
        await talk(ws, number, total)
    except ConnectionClosed:
        pass
    finally:
        await ws.close()
        log(number, "close", code=ws.close_code, **total)


async def talk(ws, number: int, total: dict) -> None:
    scenario = os.getenv("MOCK_SCENARIO") or "normal"
    first = number == 1
    binary = os.getenv("MOCK_FRAMES", "binary") != "text"

    async def send(message: dict) -> None:
        data = json.dumps(message, ensure_ascii=False)
        await ws.send(data.encode() if binary else data)

    async def content(**fields) -> None:
        await send({"serverContent": fields})

    # Setup must come first.
    setup = json.loads(await ws.recv()).get("setup")
    log(number, "setup", setup=setup)
    if setup is None:
        return await ws.close(1007, "setup must be the first message")
    if scenario == "refuse_key":
        return await ws.close(1008, "API key not valid. Please pass a valid API key.")
    if scenario == "slow_setup":
        await asyncio.sleep(1.5)
    await send({"setupComplete": {}})

    transcription = setup.get("inputAudioTranscription") or {}
    verbatim = transcription.get("mode") == "VERBATIM"
    words = VERBATIM.split()
    heard = shown = 0  # bytes of this turn, words already sent
    sound = False  # anything but digital silence in this turn?

    async for raw in ws:
        data = json.loads(raw).get("realtimeInput", {})

        if "activityStart" in data:
            log(number, "activityStart")
            heard = shown = 0
            sound = False

        if "audio" in data:
            pcm = base64.b64decode(data["audio"]["data"])
            if total["audio_frames"] == 0:
                log(number, "audio", mimeType=data["audio"].get("mimeType"))
            total["audio_bytes"] += len(pcm)
            total["audio_frames"] += 1
            heard += len(pcm)
            sound = sound or any(pcm)
            if scenario == "drop_midway" and first and total["audio_bytes"] >= 2 * BYTES_PER_SECOND:
                return await ws.close(1011, "Internal error encountered.")
            due = min(heard // BYTES_PER_WORD, len(words))
            while sound and shown < due:
                shown += 1
                await content(interimInputTranscription={"text": " ".join(words[:shown])})

        if "activityEnd" in data:
            log(number, "activityEnd", **total)
            if scenario == "never_final" and first:
                continue
            await asyncio.sleep(FINAL_DELAY)
            if sound:
                text = VERBATIM if verbatim else SMART
                if scenario == "empty_final":
                    text = ""
                elif scenario == "truncated_final" and not verbatim:
                    text = " ".join(text.split()[:3])
                await content(inputTranscription={"text": text})
            await content(generationComplete=True)
            await content(turnComplete=True)
            log(number, "turnComplete")


async def main() -> None:
    parser = argparse.ArgumentParser(description="Gemini Live stand-in")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=9911)
    args = parser.parse_args()
    if os.getenv("MOCK_SCENARIO", "normal") not in SCENARIOS:
        parser.error(f"MOCK_SCENARIO must be one of {', '.join(SCENARIOS)}")
    async with serve(session, args.host, args.port, compression=None):
        log(0, "listening", port=args.port, scenario=os.getenv("MOCK_SCENARIO") or "normal")
        await asyncio.Future()


if __name__ == "__main__":
    with contextlib.suppress(KeyboardInterrupt):
        asyncio.run(main())
