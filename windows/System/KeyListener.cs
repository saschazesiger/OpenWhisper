using System;
using System.Collections.Generic;

namespace OpenWhisper;

// Push-to-talk needs both edges of a key press, and it needs them while
// another app is in front. RegisterHotKey cannot do either for a bare
// modifier. So everything here runs through a low-level keyboard hook.
//
// Every key of the whole computer waits for that hook, and Windows removes it
// without a word if it is ever too slow. So it has a thread of its own
// (KeyboardThread) and does nothing here but compare numbers.

/// Decides at once whether a key belongs to this app, and passes on what it
/// means.
internal sealed class KeyListener
{
    /// Called on the UI thread.
    public Action<GestureAction>? OnAction;
    /// The modifier went down or up. Called on the keyboard thread.
    public Action<bool>? OnHeld;

    private readonly object gate = new();
    private KeyGesture gesture = new();
    private Hotkey hotkey = Hotkey.Default;
    private bool isPaused;
    private bool isKeyDown;
    private double downSince;
    /// The keys whose key-down was kept from the app in front, and when that
    /// was last. Their repetitions and their key-up must not reach it either.
    private readonly Dictionary<int, double> swallowed = new();
    /// AltGr is down, on a keyboard layout that has it.
    private bool isAltGr;
    private bool hasAltGr;

    /// Set while the settings wait for a new key.
    private Action<Hotkey?>? capture;
    private Mods captureMods;
    private int? captureAlone;

    private const int control = 0x11, alt = 0x12, shift = 0x10, leftWin = 0x5B, rightWin = 0x5C, rightAlt = 0xA5;

    // ------------------------------------------------------------ from the UI thread

    /// A dictation is being spoken, with the key or hands-free.
    public bool IsActive { get { lock (gate) return gesture.IsActive; } }
    public bool IsHeld { get { lock (gate) return isKeyDown; } }
    /// The right Alt key types @ and € here. Nobody wants a bar for that.
    public bool HasAltGr { get { lock (gate) return hasAltGr; } }
    public bool IsCapturing { get { lock (gate) return capture is not null; } }

    public void Use(Hotkey hotkey, bool isPaused)
    {
        lock (gate)
        {
            this.hotkey = hotkey;
            this.isPaused = isPaused;
            gesture = new KeyGesture();
            // Held modifiers repeat themselves, and the next repetition must
            // not look like a new press.
            isKeyDown = hotkey.Modifier is { } modifier && Win32.IsDown(modifier.Code());
            gesture.Reset(isKeyDown);
        }
    }

    /// Hands-free began with a click.
    public void LockFromOutside() { lock (gate) gesture.LockFromOutside(); }

    /// The dictation ended without the key.
    public void Reset() { lock (gate) gesture.Reset(isKeyDown); }

    /// The double-tap window has passed.
    public void Expire()
    {
        GestureAction action;
        lock (gate) action = gesture.Expire(Clock.Now);
        Report(action);
    }

    public void Capture(Action<Hotkey?>? done)
    {
        lock (gate)
        {
            capture = done;
            captureMods = Mods.None;
            captureAlone = null;
        }
    }

    /// A key-up can go missing: while the hook was away, in a game, or while
    /// an app with administrator rights is in front, whose keys nobody else
    /// may hear. Compares with what the keyboard really does.
    public void CompareWithKeyboard()
    {
        bool isGone;
        lock (gate)
        {
            if (!isKeyDown) return;
            // A swallowed key is up as far as Windows knows, whatever the
            // finger does. There only the app in front can tell.
            isGone = hotkey.Modifier is { } modifier && !Win32.IsDown(modifier.Code());
        }
        if (isGone || (hotkey.Modifier is null && FrontApp.Current().IsElevated)) LetGo();
    }

    /// Whatever was held is not any more: the lock screen or the question of
    /// the administrator has taken the keyboard.
    public void LetGo()
    {
        var action = GestureAction.None;
        var wasHeld = false;
        lock (gate)
        {
            swallowed.Clear();
            isAltGr = false;
            if (isKeyDown)
            {
                isKeyDown = false;
                wasHeld = true;
                action = gesture.Up(Clock.Now);
            }
        }
        if (wasHeld) OnHeld?.Invoke(false);
        Report(action);
    }

    private void Report(GestureAction action)
    {
        if (action != GestureAction.None) Ui.Post(() => OnAction?.Invoke(action));
    }

    // ------------------------------------------------------------ from the keyboard thread

    /// A click or the wheel while the key is held is a shortcut as well.
    /// Returns whether the mouse still matters.
    public bool HandleMouse()
    {
        GestureAction action;
        bool matters;
        lock (gate)
        {
            action = isPaused || hotkey.Modifier is null ? GestureAction.None : gesture.OtherKey(Clock.Now);
            matters = isKeyDown && Clock.Now - downSince < KeyGesture.ShortcutWindow;
        }
        Report(action);
        return matters && action == GestureAction.None;
    }

    /// Whether moving the mouse is still worth listening to.
    public bool IsMouseInteresting { get { lock (gate) return isKeyDown && Clock.Now - downSince < KeyGesture.ShortcutWindow; } }

    /// Returns true when the key is for this app only.
    public bool Handle(bool isDown, in Win32.KBDLLHOOKSTRUCT key)
    {
        if (key.dwExtraInfo == KeyPresses.OwnMark) return false;
        var code = Exact(key);

        // AltGr is reported as Ctrl and Alt. The Ctrl of the two is made up
        // and has a scan code no real key has.
        if (code == ModifierKey.LeftControl.Code() && key.scanCode == 0x21D)
        {
            lock (gate)
            {
                isAltGr = isDown;
                hasAltGr = true;
            }
            return false;
        }

        List<GestureAction> actions = new(2);
        bool isOurs;
        bool? held = null;
        var needsMask = false;
        lock (gate) isOurs = isDown
            ? Down(code, actions, ref held, ref needsMask)
            : Up(code, actions, ref held, ref needsMask);
        if (needsMask) KeyPresses.Mask();
        if (held is { } now) OnHeld?.Invoke(now);
        foreach (var action in actions) Report(action);
        return isOurs;
    }

    private bool Down(int code, List<GestureAction> actions, ref bool? held, ref bool needsMask)
    {
        var now = Clock.Now;
        if (swallowed.TryGetValue(code, out var last))
        {
            swallowed[code] = now;
            // A held key repeats itself after a second at the latest. Later
            // than that it is a new press, and the key-up was lost. For the
            // hotkey that makes no difference: the next key-up ends it.
            if (now - last < 1.2 || (isKeyDown && code == hotkey.KeyCode)) return true;
            swallowed.Remove(code);
        }
        if (capture is not null) return FrontApp.IsUs && CaptureDown(code, now);
        if (isPaused) return false;

        if (code == KeyNames.Escape && gesture.IsActive)
        {
            actions.Add(gesture.Escape());
            swallowed[code] = now;
            return true;
        }

        if (hotkey.Modifier is { } modifier)
        {
            if (code == modifier.Code())
            {
                // Held modifiers repeat themselves as well.
                if (isKeyDown) return false;
                isKeyDown = true;
                downSince = now;
                held = true;
                actions.Add(gesture.Down(now));
            }
            else if (code is not (0xE8 or 0xFF))
            {
                actions.Add(gesture.OtherKey(now));
            }
            // Never swallowed: another app would believe Ctrl is stuck.
            return false;
        }

        // AltGr and Q is an @, not Ctrl+Alt+Q.
        if (code != hotkey.KeyCode || (isAltGr && Win32.IsDown(rightAlt)) || HeldMods() != hotkey.Mods) return false;
        swallowed[code] = now;
        isKeyDown = true;
        downSince = now;
        needsMask = (hotkey.Mods & (Mods.Alt | Mods.Win)) != 0;
        if (code == KeyNames.Pause && !gesture.IsActive)
        {
            // This key reports its key-up at once, however long it is held.
            // So one press begins and the next one ends.
            actions.Add(gesture.Down(now));
            gesture.Up(now);
        }
        actions.Add(gesture.Down(now));
        return true;
    }

    private bool Up(int code, List<GestureAction> actions, ref bool? held, ref bool needsMask)
    {
        var now = Clock.Now;
        var isOurs = swallowed.Remove(code);
        if (capture is not null)
        {
            if (isOurs) CaptureUp(code);
            return isOurs;
        }
        if (isPaused || !isKeyDown) return isOurs;
        if (hotkey.Modifier is { } modifier && code == modifier.Code())
        {
            isKeyDown = false;
            held = false;
            needsMask = modifier is ModifierKey.LeftAlt or ModifierKey.RightAlt;
            actions.Add(gesture.Up(now));
        }
        else if (hotkey.Modifier is null && isOurs && code == hotkey.KeyCode)
        {
            isKeyDown = false;
            actions.Add(gesture.Up(now));
        }
        return isOurs;
    }

    private static int Exact(in Win32.KBDLLHOOKSTRUCT key)
    {
        // Programs that press keys often name only "Ctrl", without the side.
        var isExtended = (key.flags & Win32.LLKHF_EXTENDED) != 0;
        return (int)key.vkCode switch
        {
            shift => key.scanCode == 0x36 ? 0xA1 : 0xA0,
            control => isExtended ? 0xA3 : 0xA2,
            alt => isExtended ? 0xA5 : 0xA4,
            var code => code,
        };
    }

    private static Mods HeldMods()
    {
        var mods = Mods.None;
        if (Win32.IsDown(control)) mods |= Mods.Ctrl;
        if (Win32.IsDown(alt)) mods |= Mods.Alt;
        if (Win32.IsDown(shift)) mods |= Mods.Shift;
        if (Win32.IsDown(leftWin) || Win32.IsDown(rightWin)) mods |= Mods.Win;
        return mods;
    }

    // ------------------------------------------------------------ choosing a key

    /// Nothing that is pressed now reaches the window, or Alt would open its
    /// menu and Space would press a button.
    private bool CaptureDown(int code, double now)
    {
        swallowed[code] = now;
        if (code == KeyNames.Escape) { Captured(null); return true; }

        if (ModOf(code) is var mod && mod != Mods.None)
        {
            // On its own it counts when it is let go without another key:
            // until then it may be the beginning of a combination.
            captureAlone = captureMods == Mods.None ? code : null;
            captureMods |= mod;
            return true;
        }
        captureAlone = null;
        var key = Hotkey.Of(code, captureMods | HeldMods());
        // With AltGr it would look like Ctrl+Alt here, and later on it would
        // not be heard: see `Down`. The key-up of the made-up Ctrl may have
        // got lost, so the Alt has to be down as well.
        var withAltGr = isAltGr && (captureMods & Mods.Alt) != 0;
        if (key.IsUsable && !withAltGr) Captured(key); else Win32.MessageBeep(Win32.MB_OK);
        return true;
    }

    private void CaptureUp(int code)
    {
        captureMods &= ~ModOf(code);
        if (captureAlone == code && HoldKeys.Find(code) is { } modifier) Captured(Hotkey.Of(modifier));
        else if (captureAlone == code) captureAlone = null;
    }

    private void Captured(Hotkey? key)
    {
        var done = capture;
        capture = null;
        Ui.Post(() => done?.Invoke(key));
    }

    private static Mods ModOf(int code) => code switch
    {
        0xA0 or 0xA1 => Mods.Shift,
        0xA2 or 0xA3 => Mods.Ctrl,
        0xA4 or 0xA5 => Mods.Alt,
        leftWin or rightWin => Mods.Win,
        _ => Mods.None,
    };
}
