# Privacy

OpenWhisper has no server of its own, no account, and no analytics. This page says exactly
what leaves your Mac and what stays on it.

## What leaves the Mac

One request, made only when you release the key:

```
POST https://openrouter.ai/api/v1/chat/completions
  Authorization: Bearer <your OpenRouter key>
  {
    "model":    "<the model you picked>",
    "messages": [ the dictation instructions, and your recording as base64 WAV ],
    "usage":    { "include": true }
  }
```

If the optional second pass is switched on, a second request follows with the transcript as
text — same endpoint, same account, no audio:

```
POST https://openrouter.ai/api/v1/chat/completions
  { "model": "<the rewrite model>",
    "messages": [ your instruction, and the transcript ] }
```

Two smaller requests support the interface: the public model list (no key, no personal
data) and a check of your key's remaining credit.

Nothing else is sent anywhere. There is no crash reporting, no usage counter, no update
check.

## What stays on the Mac

| | Where | Notes |
|---|---|---|
| Audio | memory only | Held for the seconds between speaking and the reply, then dropped. It is never written to disk, not even to a temporary file. |
| Transcripts | `~/Library/Application Support/OpenWhisper/history.json` | Plain JSON, readable by you. Turn the history off in Settings and nothing is written at all. When the second pass runs, both the original and the rewritten text are kept. |
| API key | login keychain, item **OpenWhisper** | Never in a preferences file, never in the history, never in a log. |
| Settings | `~/Library/Preferences/com.saschazesiger.OpenWhisper.plist` | The usual macOS defaults file. |

## Permissions, and why

- **Microphone** — to record while the key is held. The app opens the microphone on key
  down and closes it on key up; there is no code path that records at any other time.
- **Accessibility** — two jobs: seeing your key while another app is in front, and pressing
  ⌘V for you afterwards. macOS grants this as one permission, and it is the same one every
  push-to-talk tool needs.

The app is not sandboxed, because an event tap cannot work inside the sandbox.

## What OpenRouter sees

Your recording, the instructions, and your account. OpenRouter forwards the request to the
provider behind the model you picked (Google, OpenAI, Mistral, and so on) and passes the
answer back. Their retention and training policies are theirs, not this app's — and worth
reading before dictating anything confidential:

- <https://openrouter.ai/docs/features/privacy-and-logging>
- OpenRouter's account settings let you disable prompt logging and restrict which providers
  may be used.

## Deleting everything

```bash
rm -rf ~/Library/Application\ Support/OpenWhisper
defaults delete com.saschazesiger.OpenWhisper
security delete-generic-password -s OpenWhisper
rm -rf /Applications/OpenWhisper.app
```

The history and the key can also be deleted from inside the app, on the History and
OpenRouter pages.
