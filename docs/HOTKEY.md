# The hotkey

Push-to-talk asks for something ordinary hotkeys cannot give: both edges of a key press,
for a key that is often a bare modifier, while another application is in front. This is the
part of OpenWhisper most likely to break in a way nobody notices, so it is worth writing
down how it works.

What a press means is the same on both systems and lives in `Core/KeyGesture`. How the key is heard differs:
first the Mac ([`System/Hotkey.swift`](../Sources/OpenWhisper/System/Hotkey.swift)), then
[Windows](#windows).

## Why not RegisterEventHotKey

The Carbon hotkey API is the usual answer for global shortcuts, and it is the wrong tool
here:

- It fires **once**, on key down. Push-to-talk needs the release too.
- It cannot register a **bare modifier**. "Hold right Command" is not a hotkey to it.
- It cannot see **Fn** at all.

So OpenWhisper installs a `CGEventTap` for `flagsChanged`, `keyDown` and `keyUp` instead.
That requires the app to be listed under **Privacy & Security → Accessibility**, and it is
the same mechanism every other push-to-talk tool on macOS uses.

## Telling left from right

`CGEventFlags` only says "some Command is down". The side is in two other places, and
OpenWhisper uses both:

| Key | Keycode | Device-dependent bit |
|---|---|---|
| Left Command | 55 | `0x000008` |
| Right Command | 54 | `0x000010` |
| Left Shift | 56 | `0x000002` |
| Right Shift | 60 | `0x000004` |
| Left Option | 58 | `0x000020` |
| Right Option | 61 | `0x000040` |
| Left Control | 59 | `0x000001` |
| Right Control | 62 | `0x002000` |
| Fn | 63 | `maskSecondaryFn` (`0x800000`) |

The **keycode** of a `flagsChanged` event says *which physical key changed*. The **bit** in
the event's flags says *whether it is now down or up*. Using the keycode to decide "is this
my key" and the bit to decide "down or up" is what makes right Command distinguishable from
left, and it is what keeps the Fn handling honest.

## The two Fn traps

**The Fn flag is set by keys that are not Fn.** On built-in Apple keyboards the arrow keys,
Home, End, Page Up/Down and the F-row are all "function" keys internally, and events for
them carry `maskSecondaryFn`. Code that asks only *"is the Fn flag set?"* starts a recording
every time the user presses an arrow key. OpenWhisper never asks that question: a
`flagsChanged` event is only treated as Fn when its keycode is 63.

Some third-party keyboards report no keycode for Fn. That arrives as 0, the letter A, which never
produces a `flagsChanged` event, so accepting it costs nothing.

**macOS already owns Fn.** Out of the box it opens the emoji picker or switches the input source.
The app cannot change that. Pick Fn and it says so, with a button to the right settings pane.

## Hold, tap, shortcut

The same key starts a dictation, and the same key is part of Command-C. `KeyGesture` tells them apart:

| What happens | What it means |
|---|---|
| Down, held, up | A dictation. Recording starts at the down, so no syllable is lost. |
| Down, up, down within a moment | Hands-free, until the next press |
| Down, another key or a click within a second | A shortcut. The recording is thrown away. |
| One short tap | Nothing, apart from a hint |
| Escape while recording | Discard. Only then does the app keep the key to itself. |

## Staying alive

The tap runs on a thread of its own, so a busy interface can never slow down the keyboard. Even so,
it can be switched off:

- **`tapDisabledByTimeout`.** macOS sends this once and then nothing: the classic "it worked
  yesterday". The app switches the tap on again at once.
- **Sleep** can leave a tap that exists but hears nothing. It is rebuilt on wake.
- **Permission granted later.** Every two seconds the app tries again, so no restart is needed.
- **A missed key-up**, for example when a game grabs the keyboard. The same timer compares with the
  real state of the keyboard and ends the dictation.

## What is swallowed

Modifiers never: other apps would believe Command is stuck. A combination such as Control-Space is
swallowed completely, including its repetitions and its key-up.

## Inserting

The app presses Command-V itself. The user may still be lifting the key at that moment, and V with
Option held would be a different command, so it waits until no modifier is down. Its own key press
carries a mark, so it is not taken for a shortcut.

## Windows

`RegisterHotKey` has the same three gaps as its counterpart on the Mac, so the app uses a low-level keyboard
hook ([`windows/System/`](../windows/System)). It needs no permission, but it has traps of its own:

- **Speed.** Every key of the computer waits for the hook, and Windows removes a slow one without a word.
  It runs on a thread of its own, does nothing but decide, and is installed afresh from time to time while
  nobody is typing, and after sleep or a locked screen.
- **AltGr** arrives as left Ctrl plus right Alt. The left Ctrl is made up, recognisable by its scan code, and
  is ignored.
- **Alt on its own opens the menu** of the app in front. When Alt is the chosen key, an unassigned key is
  sent before it is let go, and the menu stays closed.
- **Apps that run as administrator** hide their keys from everybody else. The bar still works there, but the
  text has to be pasted by hand.
- **A lost key-up** is found the same way as on the Mac, by comparing with the real state of the keyboard.
