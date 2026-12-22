# How the app is built

Swift, AppKit and SwiftUI, compiled by one call of `swiftc` in `build.sh`. No packages, no Xcode
project.

```
Core/      Foundation only: protocol, text, gestures. Compiled and tested on Linux too.
System/    macOS: key, microphone, clipboard, files, permissions.
UI/        the bar, the card, the window.
../litellm the other end of the line.
```

## One dictation

1. **Key down.** `KeyListener` hears it on its own thread. `Dictation` starts the microphone and opens
   the connection at the same time. Nothing waits for the network: audio is collected until Gemini is
   ready.
2. **While speaking.** `Utterance` streams 16 kHz PCM. Gemini answers with a growing preview, and
   `WordTracker` finds out which words are the same as before, so that only new ones move.
3. **Key up.** The last samples and `activityEnd` go out. Gemini sends the final text in its SMART
   mode: without fillers, with punctuation. This is why there is no second language model.
4. **Insert.** `Inserter` puts the text on the clipboard, presses Command-V and brings the old
   content back.

## When something goes wrong

- **The connection breaks.** The whole recording is in memory. `Utterance` connects again and replays
  it, faster than real time. Speaking goes on meanwhile.
- **The final text looks wrong.** SMART understands spoken commands such as "delete that". Useful,
  until it follows a sentence that was meant to be written down. `Plausibility` compares the result
  with the preview, word by word. If a stretch, the end or a command is missing, the recording is sent once
  more in the VERBATIM mode, and that wording is used.
- **Nothing helps.** The recording is saved, and the home page offers to send it again.

## The bar

Two windows (`UI/Stage.swift`). The large one only draws and lets every click through. A small
invisible one lies exactly over the buttons. Animations may therefore be as large as they like without
stealing a click.

Everything that moves constantly exists only during a dictation. Idle, nothing is drawn at all.

## Trying it without Google

`litellm/mock_gemini.py` plays Gemini, including broken connections and empty answers.

| Variable | |
|---|---|
| `OPENWHISPER_DEMO=1` | Made-up data, nothing is saved. For screenshots. |
| `OPENWHISPER_SERVER`, `OPENWHISPER_KEY` | This server instead of the saved one |
| `OPENWHISPER_DATA` | Another folder for history and log |
| `OPENWHISPER_LANG=en\|de` | Language of the interface |
| `OPENWHISPER_MOTION=1` | Animations even with "Reduce motion" |
