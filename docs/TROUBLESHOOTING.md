# When something does not work

The Help page inside OpenWhisper covers all of this with buttons that open the right
settings pane. This is the same list, plus the parts that need a terminal.

## First, the three lights

The bottom of the sidebar always shows the truth:

- **Hotkey active** — the keyboard tap is installed and listening.
- **Microphone allowed** — the app may record.
- **Accessibility granted** — the app may watch the keyboard and press ⌘V.

Anything red or orange there is the answer to almost every question below.

## Holding the key does nothing, or the Accessibility switch is on but the app says it is missing

These two are the same problem, and it is worth understanding once, because it comes back
after every update.

macOS ties the Accessibility permission to **one exact build of one exact copy** of the app.
An app that is not signed with a paid Apple certificate is identified by a hash of its
contents, so any change — a new release, a rebuild from source — produces something macOS
considers a different app. The old entry stays in the list with its switch still on, and it
now refers to a build that no longer exists.

The fix:

1. **System Settings → Privacy & Security → Accessibility**
2. Select OpenWhisper, press **–**
3. Press **+**, choose OpenWhisper from your Applications folder
4. Make sure the switch is on

No restart is needed — the app notices within two seconds.

Two things that make this worse, both worth checking:

- **Several copies of the app.** A copy left in `~/Downloads`, on the mounted disk image, or
  in a build folder is a different app to macOS. Keep one, in `/Applications`, and delete
  the rest.
- **A stale entry that will not go away.** Clear every entry for the app and start over:

  ```bash
  tccutil reset Accessibility com.saschazesiger.OpenWhisper
  ```

  Then open OpenWhisper, which asks again, and switch it on.

### Rebuilding from source without losing it every time

This is worth doing once if you build the app yourself. macOS decides what an app *is* from
its signature. Ad hoc, that means a hash of the build:

```
designated => cdhash H"06eed750..."
```

so the next build is a different app and every permission stops matching. Signed with a
certificate — any certificate, self-signed is fine, this is about identity and not about
trust — it becomes:

```
designated => identifier "com.saschazesiger.OpenWhisper" and certificate leaf = H"ecfa28d5..."
```

which never changes. One command creates such a certificate in your login keychain, and
`build.sh` picks it up on its own from then on:

```bash
./tools/make-signing-cert.sh
```

No Apple developer account, no administrator password. You will have to grant the
permissions one final time after the first build that uses it, because the identity has
changed — and never again after that.

## What to send when reporting a problem

The Help page has a **Diagnostics** card with a *Copy diagnostics* button. It contains the
version, both permission states, whether the key tap is listening and what the last error
was — everything needed to tell these cases apart, and no transcript.

The app also keeps a short log at `~/Library/Logs/OpenWhisper.log`, reachable from the same
card. It records permission changes, tap installs and failures, and nothing you dictated.

## OpenWhisper is not in the Microphone list, and cannot be added

That list has no plus button on purpose: macOS fills it only when an app
actually asks for the microphone. An app that never asks never appears.

If OpenWhisper is missing from it, the request is being refused before it reaches you.
Under the hardened runtime, macOS blocks microphone access outright unless the app is
signed with the `com.apple.security.device.audio-input` entitlement, and it does so
silently — no dialog, no entry, nothing to switch on.

Check the copy you are running:

```bash
codesign -d --entitlements - /Applications/OpenWhisper.app | grep audio-input
```

If that prints nothing, the build is missing the entitlement. Rebuild it with `./build.sh`
(which signs with `packaging/OpenWhisper.entitlements`) or download the current release,
then open the app and press **Ask now** on the permissions step — or just hold your key
once. The dialog appears, and from then on OpenWhisper is in the list like any other app.

Builds from before this was fixed leave no trace in the permission system, so nothing needs
to be reset afterwards.

## Text is copied but not pasted

Same permission — the synthetic ⌘V needs it too.

Some applications refuse synthetic keystrokes by design:

- **Terminal** and **iTerm** while *Secure Keyboard Entry* is on
- Password managers, in their own fields
- Some remote-desktop and virtual-machine windows

There the transcript is still on the clipboard; press ⌘V yourself.

## The emoji picker appears when I dictate

You picked Fn, and macOS still has its own job for that key.

**System Settings → Keyboard → “Press 🌐 key to” → Do Nothing**

## Holding Fn does nothing at all

Some external keyboards handle Fn internally and never send it to the Mac. There is nothing
an app can do about that. Pick Right Command or another modifier in Settings.

## “Too short — hold the key while you speak”

The recording was under a quarter of a second. Usually a mis-tap; occasionally it means the
key was released before the microphone opened. Hold a beat longer.

## The transcript is empty

- Check the meter in the badge while speaking. Flat bars mean the wrong input device is
  selected in **System Settings → Sound → Input**, or the microphone is muted in hardware.
- Very short recordings give a model almost nothing to work with. Name the spoken language
  in Settings instead of leaving it automatic.
- Some models return nothing for quiet audio. Try another one — the model list is one click
  away in the OpenRouter page.

## “Rewrite failed — plain transcript used”

The second pass could not run, so the plain transcript was inserted instead. The reason is
in the app: open the window and look under the hero card on Overview, or at the top of the
menu. The usual causes are the same as for transcription — no credit, no network, or a
model that no longer exists. Switch the rewrite off in Settings if you want it out of the
way for now; nothing else changes.

## The rewrite changes too much, or too little

The instruction is doing exactly what it says, and presets are deliberately blunt. Press
*Start from this and write my own* in Settings and edit it: instructions written as orders
(“Remove every filler word. Change nothing else.”) work far better than polite suggestions.
Small models follow short instructions more reliably than long ones.

If a model keeps adding a preamble or its own commentary, it is the wrong model for the
job — try one of the ones marked *small and quick*.

## The transcript is in the wrong language

Set the language explicitly in **Settings → Spoken language**. Automatic detection is a
guess, and a five-word sentence is a poor basis for it.

## “OpenRouter rejected the API key”

The key was revoked or mistyped. Create a new one at
[openrouter.ai/keys](https://openrouter.ai/keys) and paste it in — the app checks it
immediately, so you will know within a second.

## “Your OpenRouter account is out of credit”

OpenRouter accounts are prepaid. Top up at
[openrouter.ai/credits](https://openrouter.ai/credits). The OpenRouter page in the app shows
what is left.

## “That model is not available any more”

Models come and go. Open the OpenRouter page, press the reload button next to the search
field, and pick another one.

## It worked yesterday and stopped today

macOS disables an event tap whose callback ever answered too slowly, and tells nobody.
OpenWhisper watches for that and switches the tap back on within two seconds. If the
"Hotkey active" light is green and the key still does nothing, something else is holding the
keyboard — a remote desktop session or a game in exclusive mode are the usual suspects.
Use the menu bar item (**Start dictation**) meanwhile.

## The app does not start at all

If macOS says the app is damaged or cannot be opened:

```bash
xattr -dr com.apple.quarantine /Applications/OpenWhisper.app
```

That clears the "downloaded from the internet" flag. It is the same decision as pressing
*Open Anyway* in System Settings.

## Where things are kept

| | |
|---|---|
| Transcripts | `~/Library/Application Support/OpenWhisper/history.json` |
| Settings | `~/Library/Preferences/com.saschazesiger.OpenWhisper.plist` |
| API key | login keychain, item **OpenWhisper** |

Deleting those three removes every trace of the app apart from the bundle itself.

## Still stuck

Open an issue: <https://github.com/saschazesiger/OpenWhisper/issues>. Useful details are
your macOS version, which key you chose, and what the three sidebar lights say.
