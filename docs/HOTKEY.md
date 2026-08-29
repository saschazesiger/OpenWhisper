# The hotkey

Push-to-talk asks for something ordinary hotkeys cannot give: both edges of a key press,
for a key that is often a bare modifier, while another application is in front. This is the
part of OpenWhisper most likely to break in a way nobody notices, so it is worth writing
down how it works.

The code is [`Sources/OpenWhisper/Hotkey.swift`](../Sources/OpenWhisper/Hotkey.swift).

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

```swift
private func matchesFlagsChanged(modifier: ModifierKey, code: Int64) -> Bool {
    if code == modifier.keyCode { return true }
    if modifier == .fn, code == 0 { return true }   // keyboards that send no keycode
    return false
}
```

The second line is for third-party keyboards that report no keycode for Fn. Keycode 0 is the
letter A, which never produces a `flagsChanged` event, so accepting it costs nothing.

**macOS already owns Fn.** Out of the box, pressing it opens the emoji picker or switches
input source. The app cannot change that setting for you, so it says so: pick Fn and a
notice appears with a button to **System Settings → Keyboard → “Press 🌐 key to” → Do
Nothing**.

## Staying alive

An event tap is not permanent. Three things switch it off, and all three are handled.

**`tapDisabledByTimeout`.** If a callback ever takes too long — a slow disk, a stalled main
thread, a debugger breakpoint — macOS disables the tap and sends this event once. Nothing
else warns you; the hotkey simply stops working until the app is restarted. That is the
classic *"it worked yesterday"* bug. OpenWhisper switches the tap straight back on, ends any
recording in progress, and counts the event so the number can be shown in the interface:

```swift
if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
    if type == .tapDisabledByTimeout { timeoutRecoveries += 1 }
    if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    if isHeld { releaseNow() }
    return Unmanaged.passUnretained(event)
}
```

**Sleep.** Waking can leave a tap that exists but delivers nothing. The app rebuilds it on
`NSWorkspace.didWakeNotification`.

**Permission granted later.** The tap cannot be created before Accessibility is granted. A
two-second watchdog retries, so granting the permission takes effect while the settings
window is still open — no relaunch.

The same watchdog fixes a fourth problem: a **missed key-up**. If the tap is disabled, a
Space is switched, or a full-screen game grabs the keyboard while the key is down, the
release event never arrives and the app would record forever. Every two seconds it compares
its own state against the real one and stops if the key is no longer physically down:

```swift
if isHeld, hotkey.kind == .modifier, let modifier = hotkey.modifier {
    let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
    if flags & modifier.mask == 0 { releaseNow() }
}
```

There is also a hard cap on recording length in Settings, as the last line of defence.

## What is swallowed and what is not

The tap is a `defaultTap`, so it *can* consume events — and mostly does not.

- **Modifier events are always passed through.** Swallowing a `flagsChanged` would leave
  every other app believing Command is still held. Holding right Command on its own does
  nothing in macOS anyway, so there is nothing to suppress.
- **Key combinations are swallowed.** If the hotkey is ⌃Space or F13, its `keyDown` and
  `keyUp` are consumed so the key does not also type into whatever is in front. Auto-repeat
  is consumed too, but only the first press starts a recording.
- **Escape is never swallowed**, but while a recording is running it cancels it.

## Pasting

After the transcript arrives, the text goes on the clipboard and — if enabled — a synthetic
⌘V is posted. One detail matters: the user may still be lifting the hotkey. A synthetic V
that lands while Option is physically down becomes ⌥⌘V, which pastes as plain text in some
apps and does nothing in others. So the app waits, up to half a second, until no modifier is
physically held, and only then presses the key.
