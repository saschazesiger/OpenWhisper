# When something does not work

The Help page inside OpenWhisper covers all of this with buttons that open the right
settings pane. This is the same list, plus the parts that need a terminal.

## First, the three lights

The bottom of the sidebar always shows the truth:

- **Hotkey active** — the keyboard tap is installed and listening.
- **Microphone allowed** — the app may record.
- **Accessibility granted** — the app may watch the keyboard and press ⌘V.

Anything red or orange there is the answer to almost every question below.

## Holding the key does nothing

Accessibility permission is missing. The most common reason is that it was granted to an
*older copy* of the app: macOS ties the permission to the exact binary, and every new
version is a new binary as far as it is concerned.

1. **System Settings → Privacy & Security → Accessibility**
2. Select OpenWhisper, press **–**
3. Press **+**, choose OpenWhisper from Applications
4. Make sure the switch is on

No restart is needed — the app notices within two seconds.

If it still does nothing, reset the permission entirely:

```bash
tccutil reset Accessibility com.saschazesiger.OpenWhisper
```

Then reopen the app and grant it again.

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
