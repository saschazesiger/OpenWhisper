# Privacy

## Where your voice goes

With a Google key: your computer → Google. With your own server: your computer → your LiteLLM server →
Google. The app contacts no other address: no telemetry, no update check, no account.

- **The connection** is encrypted. The one exception is a server of your own whose address starts with
  `http`; the app warns when that server is not in your own network.
- **On your server** `openwhisper_live.py` passes the data on. It logs and stores neither audio nor
  text nor keys, even with LiteLLM's detailed logging.
- **At Google** the [Gemini API terms](https://ai.google.dev/gemini-api/terms) apply. On the free tier
  Google may use the data to improve its products and people may read it. On the paid tier it does not
  use it for that. Do not dictate confidential things on the free tier.

## What stays on your computer

| What | Mac | Windows | How to get rid of it |
|---|---|---|---|
| Text history | `~/Library/Application Support/OpenWhisper/history.json` | `%LOCALAPPDATA%\OpenWhisper\history.json` | Settings > Keep history, or delete single entries |
| Recordings that could not be turned into text | `…/OpenWhisper/Unsent/` | `…\OpenWhisper\Unsent\` | Send or discard them in the history. Otherwise they go after 30 days, or after one day if the history is off |
| Log: times, errors, no text | `~/Library/Logs/OpenWhisper.log` | `…\OpenWhisper\OpenWhisper.log` | Delete the file |
| Google or LiteLLM key | Keychain | Credential Manager | Empty the field in the settings |
| Settings, your own words | `defaults` of `com.saschazesiger.OpenWhisper` | `…\OpenWhisper\settings.json` | |

"Delete history" in the settings removes all texts and all recordings. A dictation that worked is never
written to disk as sound.

## The microphone and the keyboard

The microphone is open only while you dictate. macOS and Windows show their microphone symbol for exactly
that long. The app listens for one key everywhere. Other key presses pass through it unread, except that
it notices *that* another key was pressed, to tell a shortcut from a dictation.

## The clipboard

Text is inserted with Command-V or Ctrl+V, because that is the one way every app understands. For that
moment it is on the clipboard, marked so that clipboard managers and the clipboard history of Windows skip
it. Then what you had copied comes back. Where the app cannot recognise a text field, the text stays on the
clipboard so that it is not lost.
