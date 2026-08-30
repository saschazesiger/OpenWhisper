# How OpenWhisper is put together

A menu bar app in about 3,500 lines of Swift, built with `swiftc` and nothing else. This
page is the map.

## No Xcode project

There is no `.xcodeproj`, no `Package.swift`, and no dependency to fetch.
[`build.sh`](../build.sh) compiles every file in `Sources/OpenWhisper` twice — once for
Apple Silicon, once for Intel — joins them with `lipo`, writes an `Info.plist`, copies the
icon, and ad-hoc signs the bundle. It takes about a minute on a laptop and needs only the
Xcode command line tools.

The reason is longevity: an Xcode project is a moving target that needs the matching Xcode
to open, while a shell script that calls `swiftc` will still work in five years.

## The path of one sentence

```
  key down                         key up
     │                                │
     ▼                                ▼
HotkeyMonitor ──▶ Dictation ──▶ Recorder ──▶ WAV in memory
 (CGEventTap)         │                          │
                      │                          ▼
                      │                   OpenRouter.transcribe ── HTTPS ──▶ openrouter.ai
                      │                          │
                      │                          ▼
                      │                        text
                      │                          │
                      │              (optional)  ▼
                      │                   OpenRouter.rewrite ──── HTTPS ──▶ openrouter.ai
                      ▼                          │
                 Indicator                       ▼
                 MenuBar             ┌────────── text ─────────┐
                                     ▼           ▼             ▼
                               clipboard    synthetic ⌘V    History
```

The second pass is off by default. When it fails, the transcript from the first request is
used and the failure is reported — the flow never ends with nothing in the clipboard.

## The files

| File | What lives there |
|---|---|
| `App.swift` | Start-up. Accessory activation policy, the status item, the main menu that exists only so text fields get ⌘C and ⌘V. |
| `Hotkey.swift` | The event tap, the modifier table, the Fn special cases, the watchdog. See [HOTKEY.md](HOTKEY.md). |
| `Recorder.swift` | `AVAudioEngine` to 16 kHz mono 16-bit, converted on the audio thread, plus the 44-byte WAV header. |
| `OpenRouter.swift` | The model list, both requests, error mapping, and the cleanup that strips code fences and "Transcript:" prefixes. One `/models` call feeds two pickers: models that accept audio for dictation, all of them for rewriting. |
| `Rewrite.swift` | The second pass: the six presets, and the frame put around whichever instruction is in force. |
| `RewriteSettings.swift` | Its page — switch, instruction, example — and the line in Settings that leads there. Both model pickers live on the OpenRouter page instead, so choosing a model is one place and not two. |
| `Dictation.swift` | The state machine and the only place that knows the whole flow. |
| `Indicator.swift` | The floating badge — a non-activating panel that ignores the mouse so focus never moves. |
| `MenuBar.swift` | The status item and its menu. The icon is the live state indicator. |
| `Preferences.swift` | Settings, the keychain, and the system prompt built from language and style. |
| `History.swift` | Transcripts as JSON in Application Support. |
| `System.swift` | Permissions, clipboard, synthetic paste, sounds, login item. |
| `Status.swift` | Polls the two permissions so the interface never lies about them. |
| `Log.swift` | A short technical log at `~/Library/Logs/OpenWhisper.log`, and the diagnostics block behind the Help page's copy button. Permission states and errors only — never a transcript. |
| `Window.swift`, `Pages.swift`, `Setup.swift`, `Help.swift`, `Design.swift` | The window: sidebar, six pages, the first-run flow, and the shared building blocks. |
| `Catalog.swift` | The fetched model list and the account credit, shared by setup and settings. |
| `Demo.swift` | Fixtures for the screenshot tool. Inert unless `OPENWHISPER_DEMO=1`. |

## Threads

Everything with `@MainActor` on it is on the main thread, which is nearly all of the app.
Two exceptions:

- The **audio tap** runs on a real-time thread. It touches only a `SampleStore` behind a
  lock, never the UI.
- The **event tap callback** runs on the main run loop but must return quickly, so it does
  the minimum and hands off.

The network call is `async` and never blocks the interface; a recording can start while an
earlier transcript is still on its way back.

## Screenshots

`tools/shots.swift` builds the real views with the fixtures from `Demo.swift` and copies the
window into a bitmap — no screen recording permission and no cropping by hand.
`./tools/make-shots.sh` regenerates every picture in the README after a UI change. The app
runs in light appearance only (`NSApp.appearance` in `App.swift`, plus
`NSRequiresAquaSystemAppearance` in the bundle), so there is one picture per view.

The one difference from a live screenshot: the sidebar's translucent backdrop is drawn by
the window server and cannot be copied into a bitmap, so the shots use the same `Sidebar`
view on an opaque background.

## Tests

`./tests/run-tests.sh` compiles the app sources together with `tests/SelfTest.swift` and
runs 61 checks: the WAV header down to the byte (and a round-trip through the system's own
`afinfo`), the transcript cleanup, hotkey encoding and the modifier tables, the system
prompt, the rewrite presets and their prompt frame, that a history file written before the
second pass existed still decodes, cost formatting, a live call to OpenRouter's model list,
and a live rewrite call with a deliberately invalid key to check the request shape and the
error mapping. No API key needed; the network checks are skipped when offline.
