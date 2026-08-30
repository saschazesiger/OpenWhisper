<p align="center">
  <img src="assets/wordmark.svg" alt="OpenWhisper" width="700">
</p>

<p align="center">
  <a href="https://github.com/saschazesiger/OpenWhisper/releases/latest"><img alt="Download" src="https://img.shields.io/github/v/release/saschazesiger/OpenWhisper?label=download&color=6d5cf0"></a>
  <a href="https://github.com/saschazesiger/OpenWhisper/actions/workflows/build.yml"><img alt="Build" src="https://github.com/saschazesiger/OpenWhisper/actions/workflows/build.yml/badge.svg"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-111?logo=apple">
  <img alt="MIT" src="https://img.shields.io/badge/license-MIT-111">
</p>

**OpenWhisper is push-to-talk dictation for the Mac.** Hold one key anywhere — in your
editor, your browser, a chat window — say a sentence, and let go. A second later the text
is at your cursor. No window to open, no button to press, no subscription.

The transcription happens on [OpenRouter](https://openrouter.ai), so you choose the model
and pay per recording. A minute of speech usually costs less than a cent.

<p align="center">
  <img alt="The OpenWhisper overview window" src="docs/screenshots/overview.png" width="900">
</p>

---

## Contents

- [How it works](#how-it-works)
- [Install](#install)
- [First run](#first-run)
- [The key you hold](#the-key-you-hold)
- [The second pass](#the-second-pass)
- [What it costs](#what-it-costs)
- [Settings](#settings)
- [History](#history)
- [Privacy](#privacy)
- [When something does not work](#when-something-does-not-work)
- [Build it yourself](#build-it-yourself)
- [How it is put together](#how-it-is-put-together)
- [Licence](#licence)

---

## How it works

| | |
|---|---|
| **1. Hold** | Press and hold your key — the right Command key unless you change it. A small badge appears and the microphone opens. |
| **2. Speak** | Talk normally. A small pill appears near the bottom of the screen with a live level meter, so you can see you are being heard. |
| **3. Let go** | The recording goes to OpenRouter, comes back as text, lands on the clipboard, and is pasted at your cursor. |

Optionally, a fourth thing happens in between: a [second pass](#the-second-pass) that sends
the transcript through a model again — to strip filler words, fix the grammar, or follow an
instruction you wrote yourself.

<p align="center">
  <img alt="The recording badge in its four states" src="docs/screenshots/indicator.png" width="400">
</p>

Nothing is recorded unless the key is down. Let go, and the microphone closes.

---

## Install

### The normal way

**[⬇ Download the latest release](https://github.com/saschazesiger/OpenWhisper/releases/latest)**,
open the disk image, and drag OpenWhisper onto Applications.

Requires macOS 13 (Ventura) or later. One download runs on both Apple Silicon and Intel.
The app is light-appearance only, by design.

> **The first launch shows a warning.**
> *"Apple could not verify OpenWhisper is free of malware."* That is what macOS says about
> every app whose author has not paid Apple's yearly developer fee — it is not a statement
> about this app in particular. Click **Done**, open **System Settings → Privacy &
> Security**, scroll to the bottom, and press **Open Anyway**. You do this once.

### One command instead

If you would rather skip the warning entirely:

```bash
curl -fsSL https://raw.githubusercontent.com/saschazesiger/OpenWhisper/main/install.sh | bash
```

This downloads the same release, puts it in `/Applications`, clears the quarantine flag,
and starts the app. Read [`install.sh`](install.sh) first if you like — it is 40 lines.

### From source

```bash
git clone https://github.com/saschazesiger/OpenWhisper.git
cd OpenWhisper
./build.sh
```

Needs only the Xcode command line tools (`xcode-select --install`), not Xcode. The build
signs the app with the microphone entitlement from `packaging/` — without it macOS refuses
the microphone before it can even ask you.

If you plan to rebuild often, run `./tools/make-signing-cert.sh` once first. It creates a
self-signed certificate in your keychain, which gives every build the same identity — and
macOS keeps the permissions you granted instead of quietly dropping them on each rebuild.

---

## First run

The app opens a short setup the first time. Five steps, and it does not let you past the
ones that matter.

<p align="center">
  <img alt="The welcome step" src="docs/screenshots/setup-welcome.png" width="820">
</p>

**1. An OpenRouter key.** Sign in at [openrouter.ai/keys](https://openrouter.ai/keys),
press *Create Key*, paste it into the app. It is checked immediately, and stored in your
macOS keychain — never in a settings file. Add a few dollars of credit at
[openrouter.ai/credits](https://openrouter.ai/credits).

**2. A model.** The list comes live from OpenRouter, filtered to models that can actually
listen to audio, sorted by price. OpenWhisper deliberately ships with **no default model**:
that choice decides both your bill and how well it hears you, so it is yours to make. Later
on, the OpenRouter page holds this model and the one used for rewriting side by side.

<p align="center">
  <img alt="Choosing a model" src="docs/screenshots/setup-model.png" width="820">
</p>

**3. Two permissions.** Microphone, to hear you. Accessibility, so the app can notice your
key while another app is in front and press ⌘V for you afterwards. The badges turn green on
their own once you grant them — no restart.

**4. A test.** The last step has a text box. Hold your key, say something, and watch it
appear exactly as it will everywhere else.

---

## The key you hold

Push-to-talk works best with a key you never press by accident. Any of these can be held on
its own:

| Option | Notes |
|---|---|
| **Right Command** (default) | Out of the way of every shortcut, and easy to reach with the right thumb. |
| Right / left Option, Control, Shift | Same idea, pick whichever your hands like. |
| Left Command | Works, but it is the busiest key on the keyboard. |
| **Fn (Globe)** | The most comfortable key on a laptop — with one caveat, below. |
| A key combination | Press *Use a key combination instead* and hold, for example, F13 or ⌃Space. |

<p align="center">
  <img alt="Settings" src="docs/screenshots/settings.png" width="900">
</p>

### About Fn

Fn is the one key macOS keeps for itself, and it cannot be registered as a normal hotkey at
all — it never reaches `RegisterEventHotKey`. OpenWhisper reads it from a `CGEventTap`
instead, which brings two traps that the code handles explicitly:

- **The Fn flag is not only set by the Fn key.** On built-in keyboards the arrow keys,
  Home/End and the F-row carry the same flag, so naive code starts recording every time you
  press an arrow. OpenWhisper checks the *keycode* of the event (63 is the physical Fn key)
  and ignores anything else.
- **macOS already uses Fn.** By default it opens the emoji picker or switches keyboard
  language. Set **System Settings → Keyboard → “Press 🌐 key to” → Do Nothing**, otherwise
  that panel appears every time you dictate. The app shows this reminder the moment you pick
  Fn, with a button that opens the right settings pane.

On some external keyboards Fn is handled inside the keyboard and never reaches the Mac. If
holding it does nothing, that is why — pick another modifier.

There is more on how the tap is kept alive in [`docs/HOTKEY.md`](docs/HOTKEY.md).

---

## The second pass

Dictation gives you what you said. Often that is not quite what you want written down —
there are *ums* in it, the sentence restarts halfway, or you would rather it read like an
email than like speech.

**Rewrite** has its own page in the sidebar. Switch it on and every transcript takes one
more step: it goes to a model with an instruction, and what comes back is what lands in
your document.

<p align="center">
  <img alt="The Rewrite page" src="docs/screenshots/rewrite.png" width="900">
</p>

Six instructions are built in — remove filler words, fix grammar and flow, tighten, turn
into a message, turn into bullet points, translate to English. Each one is shown in full,
with a before-and-after example, so you always know what the model is being told. Pick
**Something else…** to write your own, or press *Start from this and write my own* to take
a preset as a starting point.

| | |
|---|---|
| **Its own model** | Picked on the OpenRouter page next to the dictation model — both choices in one place. Any of the 350 text models, or *Same as the transcription model* if you would rather not think about it. Rewriting only reads text, so a small model does it well and cheaply. |
| **Never costs you words** | If the second request fails — no credit, model gone, no network — the plain transcript is used instead and the app says so. |
| **Both versions kept** | History entries marked *rewritten* keep the original underneath. Expand one to see exactly what changed. |
| **Off by default** | It doubles the number of requests, so it is yours to turn on. |

This is deliberately separate from the **Style** setting. Style shapes the transcript inside
the same request — verbatim, clean, or polished. The second pass is a request of its own,
with your own words, to a model of your own choosing.

---

## What it costs

The app is free. OpenRouter bills per recording, and what you pay depends entirely on the
model you picked. Roughly, a minute of speech is about two thousand audio tokens:

| Model | About | For an hour of dictation |
|---|---|---|
| A small “flash” or “lite” model | $0.0006–0.003 per minute | a few cents |
| A mid-size audio model | ~$0.002 per minute | around 10 cents |
| A large audio model | ~$0.06 per minute | a few dollars |

The picker shows an estimate for every model before you choose. The History page then
records what each transcript **actually** cost, straight from OpenRouter's own billing
figure — no guessing after the fact. A second pass adds one small text request on top, and
it is counted in the same figure: Overview and History show the total with the split
underneath, so no request is ever left out of the number.

---

## Settings

| | |
|---|---|
| **Push-to-talk key** | Any single modifier, Fn, or a key combination. Plus a pause switch for screen shares and games, and a cap that stops a stuck key from recording forever. |
| **Spoken language** | Automatic, or name the language. Naming it helps a lot on short recordings and with proper nouns. |
| **Style** | *Verbatim* keeps every word. *Clean* drops filler words, stutters and false starts. *Polished* also fixes grammar and flow for written text. |
| **Rewrite** | Lives on its own page: the [second pass](#the-second-pass) — a preset or your own instruction, and the model that carries it out. |
| **Insert at the cursor** | On by default. Off means transcripts are only copied. |
| **Put the old clipboard back** | Restores what you had copied, a second after pasting. |
| **Sounds** | A short tick when recording starts and stops. |
| **Recording indicator** | The badge, at the bottom or top of the screen. |
| **Start with the Mac** | A normal login item, added and removed by the app. |
| **Keep a history** | Turn off to store nothing at all. |

---

## History

Every transcript, with its length, model and real cost. Searchable, exportable as text or
JSON, and deletable — one entry or all of them. Entries marked *rewritten* keep the
original underneath, so it is always visible what the second pass changed.

<p align="center">
  <img alt="History" src="docs/screenshots/history.png" width="900">
</p>

---

## Privacy

- **Audio never touches the disk.** It lives in memory for the seconds between speaking and
  the reply, and is dropped afterwards.
- **Transcripts stay on your Mac**, in `~/Library/Application Support/OpenWhisper/history.json`.
  You can turn that off, export it, or delete it from inside the app.
- **The API key lives in the macOS keychain.**
- **No account, no telemetry, no analytics.** The only server the app talks to is
  `openrouter.ai` — once per recording, or twice if the second pass is on.
- What OpenRouter and the model provider do with a recording is governed by their own
  policies — worth reading if you dictate anything confidential.

More detail in [`docs/PRIVACY.md`](docs/PRIVACY.md).

---

## When something does not work

The Help page inside the app answers all of this, with buttons that open the right settings
pane. The short version:

| Symptom | Cause |
|---|---|
| Holding the key does nothing | Accessibility permission. macOS drops it whenever the app is replaced by a new version — remove OpenWhisper from the list with the minus button and add it again. |
| Text is copied but not inserted | Same permission. Some apps (Terminal in secure keyboard entry mode, some password managers) refuse synthetic keystrokes entirely. |
| The emoji picker appears when dictating | Fn still has its system job. Set *“Press 🌐 key to”* to *Do Nothing*. |
| Empty transcript, or the wrong language | Name the language in Settings instead of leaving it automatic, or try another model. |
| It worked yesterday, not today | macOS disables a keyboard tap that ever answers too slowly. The app notices and rebuilds it within two seconds; the sidebar light tells you whether it did. |

The full list is in [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md).

---

## Build it yourself

```bash
./build.sh              # builds OpenWhisper.app into /Applications
./build.sh ~/Desktop    # or anywhere else
./tests/run-tests.sh    # 61 checks: WAV header, cleanup, hotkey, presets, live API
./package.sh            # builds the .dmg and .zip in dist/
./tools/make-shots.sh   # regenerates every screenshot in this README
./assets/make-icon.sh   # rebuilds AppIcon.icns from logo.svg
./tools/make-signing-cert.sh   # once: a stable identity, so permissions survive rebuilds
```

Everything uses `swiftc` and what macOS already ships. There is no Xcode project, no
package manager, and nothing to download.

```
Sources/OpenWhisper/    the app
  Hotkey.swift          the event tap, left/right modifiers, Fn
  Recorder.swift        microphone to a 16 kHz mono WAV in memory
  OpenRouter.swift      the model list, both calls, the cost
  Rewrite.swift         the second pass: presets and the prompt around them
  Dictation.swift       key down, record, key up, transcribe, rewrite, paste
  Indicator.swift       the floating badge
  MenuBar.swift         the status item
  Window.swift          Pages.swift  Setup.swift  Help.swift   the window
assets/                 logo, wordmark, icon builder
docs/                   the longer explanations and the screenshots
tests/                  the self-test
tools/                  the screenshot renderer
```

---

## Licence

MIT. See [LICENSE](LICENSE).

OpenWhisper is not affiliated with OpenAI, OpenRouter, or Apple. “Whisper” here means the
everyday word, not any particular model — the app works with whichever audio model you pick.
