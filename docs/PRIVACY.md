# Privacy

## Where your voice goes

Mac → your LiteLLM server → Google. The app contacts no other address: no telemetry, no update
check, no account.

- **Between Mac and server** the connection is encrypted if the address starts with `https`. The app
  warns when it does not and the server is not in your own network.
- **On the server** `openwhisper_live.py` passes the data on. It logs and stores neither audio nor
  text nor keys, even with LiteLLM's detailed logging.
- **At Google** the [Gemini API terms](https://ai.google.dev/gemini-api/terms) apply. On the free tier
  Google may use the data to improve its products and people may read it. On the paid tier it does not
  use it for that. Do not dictate confidential things on the free tier.

## What stays on the Mac

| What | Where | How to get rid of it |
|---|---|---|
| Text history | `~/Library/Application Support/OpenWhisper/history.json` | Settings > Keep a history, or delete single entries |
| Recordings that could not be turned into text | `…/OpenWhisper/Unsent/` | Sending or discarding them on the home page. Otherwise they go after 30 days, or after one day if the history is off |
| Log: times, errors, no text | see Help > Show log | Delete the file |
| LiteLLM key | Keychain | Clear the field |
| Settings, dictionary | `defaults` of `io.github.saschazesiger.openwhisper` | |

"Delete history" in the settings removes all texts and all recordings. A dictation that worked is never
written to disk as sound.

Both the text and the recordings are readable for your user account only.

## The microphone

It is open only while you dictate; macOS shows its orange dot for exactly that long. The app listens
for one key everywhere. Other key presses pass through it unread, except that it notices *that*
another key was pressed, to tell a shortcut from a dictation.

## The clipboard

Text is inserted with Command-V, because that is the one way every app understands. For that moment
it is on the clipboard, marked so that clipboard managers skip it. Then what you had copied comes back.
Where the app cannot recognise a text field, the text stays on the clipboard so that it is not lost.
