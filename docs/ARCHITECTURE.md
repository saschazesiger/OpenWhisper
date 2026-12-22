# How the apps are built

Two native apps with the same structure and the same names, so that a change in one is easy to carry over
to the other.

| | Mac | Windows |
|---|---|---|
| Language | Swift, AppKit and SwiftUI | C#, WPF, .NET Framework 4.8 |
| Built by | one call of `swiftc` in `build.sh` | `windows/build.ps1`, or `dotnet build` on any system |
| Packages | none | none |
| Result | a universal app | one exe of half a megabyte, for x64 and ARM64 |

.NET Framework 4.8 is part of Windows. That is why the exe is small and needs nothing else.

```
Sources/OpenWhisper/   the Mac app
windows/               the Windows app
  Core/      protocol, text, gestures. No user interface, tested on Linux too.
  System/    key, microphone, clipboard, files, permissions.
  UI/        the bar, the card, the window.
litellm/     the extension for a server of one's own
```

The app talks to Gemini directly, with a Google key, or through LiteLLM. The messages are the same: the
extension passes them on unchanged. `LiveSession` is the only place that knows the difference.

## One dictation

1. **Key down.** `KeyListener` hears it on its own thread. `Dictation` starts the microphone and opens
   the connection at the same time. Nothing waits for the network: audio is collected until Gemini is
   ready.
2. **While speaking.** `Utterance` streams 16 kHz PCM. Gemini answers with a growing preview, and
   `WordTracker` finds out which words are the same as before, so that only new ones move.
3. **Key up.** The last samples and `activityEnd` go out. Gemini sends the final text in its SMART
   mode: without fillers, with punctuation. This is why there is no second language model.
4. **Insert.** `Inserter` puts the text on the clipboard, presses Command-V or Ctrl+V and brings the
   old content back.

## When something goes wrong

- **The connection breaks.** The whole recording is in memory. `Utterance` connects again and replays
  it, faster than real time. Speaking goes on meanwhile.
- **The final text looks wrong.** SMART understands spoken commands such as "delete that". Useful,
  until it follows a sentence that was meant to be written down. `Plausibility` compares the result
  with the preview, word by word. If a stretch, the end or a command is missing, the recording is sent once
  more in the VERBATIM mode, and that wording is used.
- **Nothing helps.** The recording is saved, and the history offers to send it again.

## The bar

Two windows (`UI/Stage`). One only draws and lets every click through. The other lies exactly over the
buttons. The card may therefore cover other apps without stealing a click.

The waveform is drawn only during a dictation. Idle, nothing is drawn at all.

## Trying it without Google

`litellm/mock_gemini.py` plays Gemini, including broken connections and empty answers.

| Variable | |
|---|---|
| `OPENWHISPER_DEMO=1` | Made-up data, nothing is saved. For screenshots. |
| `OPENWHISPER_SERVER`, `OPENWHISPER_KEY` | This LiteLLM server instead of the saved connection |
| `OPENWHISPER_GOOGLE_KEY` | This Google key instead of the saved connection |
| `OPENWHISPER_GEMINI_BASE` | Another address instead of Google's, such as `ws://127.0.0.1:9911` |
| `OPENWHISPER_DATA` | Another folder for history and recordings, on Windows also for settings and log |
| `OPENWHISPER_LANG=en\|de` | Language of the interface |
| `OPENWHISPER_MOTION=1` | Animations even with "Reduce motion" |

## Tests

```bash
./tests/run-tests.sh     # logic, and on a Mac everything that needs AppKit
./tests/network.sh       # the network code against a real LiteLLM and directly, with faults
python litellm/test_relay.py
./tools/make-shots.sh    # photographs every view
```

GitHub runs these for every change, and the same for Windows. On both systems a computer voice also speaks
into the finished app, and the sentence has to arrive in a text field. Google is played by a stand-in there.
