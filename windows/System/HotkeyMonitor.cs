using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace OpenWhisper;

/// Installs the hook, keeps it alive, and tells the rest of the app about it.
/// All of it on the UI thread.
internal static class HotkeyMonitor
{
    public static readonly KeyListener Listener = new();

    /// Set when Windows refused the hook.
    public static string? LastError { get; private set; }

    private static KeyboardThread? keyboard;
    private static IDisposable? watchdog;
    private static double installed;
    private static bool isWatching;

    public static bool IsRunning => Demo.IsOn || keyboard?.IsHooked == true;

    public static void Start()
    {
        if (!isWatching)
        {
            isWatching = true;
            Preferences.Shared.Changed += name =>
            {
                if (name is nameof(Preferences.Hotkey) or nameof(Preferences.HotkeyPaused)) Reload();
            };
            // Sleep and the lock screen can leave a hook behind that looks
            // fine and hears nothing.
            SystemWindow.Returned += () => keyboard?.Reinstall();
        }
        Reload();
        watchdog?.Dispose();
        watchdog = Ui.Every(2, Check);
    }

    public static void Stop()
    {
        watchdog?.Dispose();
        watchdog = null;
        keyboard?.Stop();
        keyboard = null;
    }

    private static void Reload()
    {
        Listener.Use(Preferences.Shared.Hotkey, Preferences.Shared.HotkeyPaused);
        Dictation.Shared.KeyWasReconfigured();
        Adjust();
        if (IsRunning && !Demo.IsOn) Log.Write($"listening for {Preferences.Shared.Hotkey.Label}");
    }

    /// While a new key is being chosen, the old one has a rest.
    public static void PauseForRecording(bool on) =>
        Listener.Use(Preferences.Shared.Hotkey, on || Preferences.Shared.HotkeyPaused);

    /// The next key or combination pressed while one of our windows is in
    /// front. Null: Escape. The caller stores it.
    public static void Capture(Action<Hotkey?> done)
    {
        // The key can no longer end what is being spoken right now.
        Dictation.Shared.KeyWasReconfigured();
        PauseForRecording(true);
        Listener.Capture(hotkey =>
        {
            PauseForRecording(false);
            Adjust();
            done(hotkey);
        });
        Adjust();
    }

    /// The window was closed or left while it was waiting for a key.
    public static void CancelCapture()
    {
        if (!Listener.IsCapturing) return;
        Listener.Capture(null);
        PauseForRecording(false);
        Adjust();
    }

    /// No hook without a reason: paused means that nobody listens.
    private static void Adjust()
    {
        if (Demo.IsOn) return;
        var isWanted = !Preferences.Shared.HotkeyPaused || Listener.IsCapturing;
        if (!isWanted) { keyboard?.Stop(); keyboard = null; return; }
        if (keyboard?.IsHooked == true) return;
        keyboard?.Stop();
        keyboard = new KeyboardThread(Listener);
        installed = Clock.Now;
        if (!keyboard.IsHooked && LastError != keyboard.Error) Log.Write($"Windows refused the keyboard hook: {keyboard.Error}");
        LastError = keyboard.Error;
    }

    /// Repairs three things: a hook that could not be installed, one that
    /// Windows removed silently, and a key-up that never came.
    private static void Check()
    {
        Adjust();
        Listener.CompareWithKeyboard();
        // There is no way to ask whether a hook is still there. A fresh one
        // every minute costs nothing.
        if (Clock.Now - installed > 60 && !Listener.IsActive && !Listener.IsHeld && !Listener.IsCapturing)
        {
            installed = Clock.Now;
            keyboard?.Reinstall();
        }
    }
}

/// A thread with a message loop, for the hooks and nothing else.
internal sealed class KeyboardThread
{
    private const uint mouseOn = Win32.WM_APP + 1, mouseOff = Win32.WM_APP + 2, again = Win32.WM_APP + 3;

    private readonly KeyListener listener;
    private readonly ManualResetEventSlim ready = new();
    private uint id;
    private volatile IntPtr keyboardHook;
    private IntPtr mouseHook;
    // Held here, or the garbage collector would take them from under Windows.
    private readonly Win32.HookProc onKey;
    private readonly Win32.HookProc onMouse;
    private readonly Win32.WinEventProc onDesktop;

    public bool IsHooked => keyboardHook != IntPtr.Zero;
    public string? Error { get; private set; }

    public KeyboardThread(KeyListener listener)
    {
        this.listener = listener;
        onKey = Key;
        onMouse = Mouse;
        onDesktop = Desktop;
        listener.OnHeld = held => Post(held ? mouseOn : mouseOff);
        var thread = new Thread(Run) { Name = "keyboard", IsBackground = true, Priority = ThreadPriority.Highest };
        thread.Start();
        ready.Wait(3_000);
    }

    public void Reinstall() => Post(again);
    public void Stop() => Post(Win32.WM_QUIT);

    private void Post(uint message) => Win32.PostThreadMessageW(id, message, IntPtr.Zero, IntPtr.Zero);

    private void Run()
    {
        id = Win32.GetCurrentThreadId();
        // The first look creates the queue. Messages posted before are lost.
        Win32.PeekMessageW(out _, IntPtr.Zero, 0, 0, 0);
        WarmUp();
        Hook();
        // User account control, Ctrl+Alt+Del and the lock screen have a
        // desktop of their own. Key-ups that happen there never arrive.
        var desktop = Win32.SetWinEventHook(Win32.EVENT_SYSTEM_DESKTOPSWITCH, Win32.EVENT_SYSTEM_DESKTOPSWITCH,
                                            IntPtr.Zero, onDesktop, 0, 0, Win32.WINEVENT_OUTOFCONTEXT);
        ready.Set();

        while (Win32.GetMessageW(out var message, IntPtr.Zero, 0, 0) > 0)
        {
            if (message.hwnd != IntPtr.Zero) { Win32.DispatchMessageW(ref message); continue; }
            switch (message.message)
            {
                case mouseOn when mouseHook == IntPtr.Zero && listener.IsMouseInteresting:
                    mouseHook = Win32.SetWindowsHookExW(Win32.WH_MOUSE_LL, onMouse, Win32.GetModuleHandleW(null), 0);
                    break;
                case mouseOff: UnhookMouse(); break;
                case again: Hook(); break;
            }
        }

        if (desktop != IntPtr.Zero) Win32.UnhookWinEvent(desktop);
        UnhookMouse();
        Unhook();
    }

    /// .NET compiles a method when it is called for the first time. The first
    /// key somebody types must not wait for that.
    private void WarmUp()
    {
        if (listener.IsCapturing) return;
        var nothing = new Win32.KBDLLHOOKSTRUCT { vkCode = 0xFF };
        listener.Handle(true, nothing);
        listener.Handle(false, nothing);
    }

    private void Hook()
    {
        // The new one first, so that no key slips through in between.
        var hook = Win32.SetWindowsHookExW(Win32.WH_KEYBOARD_LL, onKey, Win32.GetModuleHandleW(null), 0);
        Error = hook == IntPtr.Zero ? Marshal.GetLastWin32Error().ToString() : null;
        Unhook();
        keyboardHook = hook;
    }

    private void Unhook()
    {
        if (IsHooked) Win32.UnhookWindowsHookEx(keyboardHook);
        keyboardHook = IntPtr.Zero;
    }

    private void UnhookMouse()
    {
        if (mouseHook != IntPtr.Zero) Win32.UnhookWindowsHookEx(mouseHook);
        mouseHook = IntPtr.Zero;
    }

    private IntPtr Key(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code == 0)
        {
            var message = (int)wParam.ToInt64();
            var isDown = message is Win32.WM_KEYDOWN or Win32.WM_SYSKEYDOWN;
            if (listener.Handle(isDown, Marshal.PtrToStructure<Win32.KBDLLHOOKSTRUCT>(lParam))) return new IntPtr(1);
        }
        return Win32.CallNextHookEx(IntPtr.Zero, code, wParam, lParam);
    }

    /// Only there during the first second of a held key.
    private IntPtr Mouse(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code == 0)
        {
            var isInteresting = (int)wParam.ToInt64() switch
            {
                Win32.WM_LBUTTONDOWN or Win32.WM_RBUTTONDOWN or Win32.WM_MBUTTONDOWN or Win32.WM_XBUTTONDOWN
                    or Win32.WM_MOUSEWHEEL or Win32.WM_MOUSEHWHEEL => listener.HandleMouse(),
                _ => listener.IsMouseInteresting,
            };
            if (!isInteresting) Post(mouseOff);
        }
        return Win32.CallNextHookEx(IntPtr.Zero, code, wParam, lParam);
    }

    private void Desktop(IntPtr hook, uint kind, IntPtr window, int idObject, int idChild, uint thread, uint time)
    {
        listener.LetGo();
        Hook();
    }
}
