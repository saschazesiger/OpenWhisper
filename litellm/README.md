# OpenWhisper through your own LiteLLM

`openwhisper_live.py` adds two routes to a LiteLLM proxy, so OpenWhisper can dictate with
`gemini-transcribe-live-1` and your Gemini key never leaves the server.

LiteLLM has its own `/v1/realtime` route, but that one drops what makes this model good for
dictation: SMART mode, your vocabulary, the language codes and the live preview while you speak.
This file passes everything through unchanged and adds about 1 ms.

| Route | |
|---|---|
| `GET /gemini/openwhisper/health` | Is the file installed, is this key allowed? |
| `WS /gemini/openwhisper/live?model=gemini-transcribe-live-1` | The dictation itself |

## You need

- **LiteLLM 1.81.0 or newer**, started with a `config.yaml`. Tested with 1.81.0, 1.83.0, 1.84.0,
  1.90.0, 1.98.0, 1.108.33 and 1.114.2.
- **A Gemini API key** from [Google AI Studio](https://aistudio.google.com/apikey).
- **HTTPS and WebSockets** in whatever stands in front of LiteLLM, see
  [Reverse proxy](#reverse-proxy).

## Install

### You already run LiteLLM

1. Put the file into the same folder as your `config.yaml`:

   ```sh
   curl -fsSLO https://raw.githubusercontent.com/saschazesiger/OpenWhisper/main/litellm/openwhisper_live.py
   ```

   In Docker, mount it next to the config, for example
   `-v ./openwhisper_live.py:/app/openwhisper_live.py:ro` if the config is `/app/config.yaml`.

2. Add it to `config.yaml`. If you already have `callbacks`, add it to that list.

   ```yaml
   litellm_settings:
     callbacks: ["openwhisper_live.handler"]
   ```

3. Give the LiteLLM process the environment variable `GEMINI_API_KEY` (or `GOOGLE_API_KEY`). A
   Gemini key saved only in the LiteLLM admin page is not used.

4. Restart LiteLLM and run the [check](#check).

### From scratch with Docker

In a copy of this folder:

```sh
cp .env.example .env    # then fill in the four values
docker compose up -d
```

This starts LiteLLM and a PostgreSQL database for its keys. The first start takes about a minute.
LiteLLM listens on `127.0.0.1:4000` only; put a reverse proxy with HTTPS in front of it.

## A key for the app

Do not put the master key on your computer. Create a key that can dictate and nothing else:

```sh
curl https://litellm.example.com/key/generate \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" -H "Content-Type: application/json" \
  -d '{"key_alias": "openwhisper", "models": ["gemini-transcribe-live-1"],
       "allowed_routes": ["/gemini/openwhisper/health", "/gemini/openwhisper/live"]}'
```

`allowed_routes` matters. LiteLLM passes every other request below `/gemini/` on to Google with your
Gemini key, and does not compare those with the model list. Without it, the key could also reach files
and agents of your Google project.

The `key` in the answer goes into OpenWhisper. The admin page (`/ui`, Virtual Keys) works too, once
the model is in your `model_list` as in [`config.yaml`](config.yaml). LiteLLM needs a database to
create keys.

## Check

**Is the file loaded?** This needs no key and must answer `websocket_required`. Anything else means
that LiteLLM did not load the file:

```sh
curl https://litellm.example.com/gemini/openwhisper/live
```

**Is the key right?**

```sh
curl https://litellm.example.com/gemini/openwhisper/health -H "Authorization: Bearer sk-..."
```

```json
{"service":"openwhisper-live","version":1,"model":"gemini-transcribe-live-1","gemini_key":true}
```

`gemini_key` says that a key is set, not that Google accepts it. The first dictation shows that.

**Do WebSockets get through your reverse proxy?**

```sh
curl -s -i -N --http1.1 -m 3 "https://litellm.example.com/gemini/openwhisper/live?model=gemini-transcribe-live-1" \
  -H "Authorization: Bearer sk-..." -H "Connection: Upgrade" -H "Upgrade: websocket" \
  -H "Sec-WebSocket-Version: 13" -H "Sec-WebSocket-Key: b3BlbndoaXNwZXItdGVzdA=="
```

`101 Switching Protocols` is right. `426` means the proxy removed the upgrade.

## Reverse proxy

**nginx** needs three extra lines:

```nginx
location / {
    proxy_pass http://127.0.0.1:4000;
    proxy_set_header Host $host;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
}
```

**Caddy** needs nothing special:

```caddy
litellm.example.com {
    reverse_proxy 127.0.0.1:4000
}
```

**Traefik** passes WebSockets on by itself. A normal router and service to port 4000 is enough.

**Cloudflare**: WebSockets must be on (Network > WebSockets). A login page in front, such as
Cloudflare Access, locks the app out.

LiteLLM sends a ping every 20 seconds, so the usual idle timeouts do not cut a session.

## When something does not work

Answers over HTTP, from the health check or when a dictation connects:

| Status | Meaning |
|---|---|
| 401 or 403 | LiteLLM refuses the key: wrong, blocked, expired, over budget or not allowed to use this model. A dictation always gets 403; the health check says why. |
| 400, 422 or 429 | The same. Some LiteLLM versions use these for an expired key, a used-up budget or a missing database. |
| 400 or 401, but the key is right | LiteLLM did not load the file and answers for its own `/gemini` route. Check the `callbacks` line, the file's place and the LiteLLM log. |
| 426 | The reverse proxy does not pass WebSockets on. |

Errors during a dictation arrive as `{"error": {"code": "...", "message": "..."}}`, then the
connection closes:

| Code | Meaning |
|---|---|
| `gemini_key_missing` | Neither `GEMINI_API_KEY` nor `GOOGLE_API_KEY` is set on the server. |
| `gemini_refused` | Google rejects the request, most often because the Gemini key is not valid. The message is Google's. |
| `gemini_unreachable` | No connection to Google, the connection broke, or Google reports a fault. Trying again can help. |
| `gemini_quota` | The quota of the Gemini project is used up, for this minute or for today. |
| `bad_request` | Wrong model, a first message that is no setup, a message over 1 MiB, or a session over 12 minutes. |

LiteLLM's log has the same code and message in a line with `openwhisper-live`.

## Good to know

- **LiteLLM does not count this traffic.** It does not appear in the spend figures or request logs,
  so a key's budget never fills up from dictation, and `rpm`, `tpm` and parallel request limits do
  not apply. What it really costs is in Google AI Studio; set limits there.
- **What LiteLLM does check** on every connection: is the key valid, not expired, not blocked, not
  over budget, and allowed to use this model.
- **Audio, transcripts and keys are never logged or stored** by this file.

## Files

| | |
|---|---|
| `openwhisper_live.py` | The extension. The only file an existing LiteLLM needs. |
| `config.yaml`, `docker-compose.yml`, `.env.example` | A complete setup from scratch |
| `mock_gemini.py` | A stand-in for Google, for tests |
| `test_relay.py`, `requirements-test.txt` | Tests all of the above against a real LiteLLM: `python test_relay.py` |
