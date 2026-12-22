using System;
using System.Runtime.InteropServices;
using System.Windows.Interop;

namespace OpenWhisper;

/// A window nobody sees. Windows tells windows, not programs, that the lid
/// closes or the screen locks, and only a window can own the clipboard.
internal static class SystemWindow
{
    /// Nobody is sitting here any more: sleep, screen off, locked, another
    /// user, or the session ends.
    public static event Action? Left;
    /// Back from any of these.
    public static event Action? Returned;

    /// Text would land in the password field of the lock screen.
    public static bool IsLocked { get; private set; }
    public static bool IsLidClosed => isLidClosed;

    private static volatile bool isLidClosed;
    private static HwndSource? source;

    // From winnt.h.
    private static Guid consoleDisplayState = new("6fe69556-704a-47a0-8f24-c28d936fda47");
    private static Guid lidSwitchStateChange = new("ba3e0f4d-b817-4094-a2d1-d56379e6a0f3");

    /// Call it on the UI thread.
    public static IntPtr Handle => (source ??= Create()).Handle;

    private static HwndSource Create()
    {
        // Not a message-only window: those do not hear broadcasts.
        const int popup = unchecked((int)0x80000000), toolWindow = 0x80, noActivate = 0x08000000;
        var created = new HwndSource(new HwndSourceParameters("OpenWhisper system")
        {
            Width = 0,
            Height = 0,
            WindowStyle = popup,
            ExtendedWindowStyle = toolWindow | noActivate,
        });
        created.AddHook(Hear);
        Win32.WTSRegisterSessionNotification(created.Handle, 0);
        Win32.RegisterPowerSettingNotification(created.Handle, ref consoleDisplayState, 0);
        Win32.RegisterPowerSettingNotification(created.Handle, ref lidSwitchStateChange, 0);
        return created;
    }

    private static IntPtr Hear(IntPtr window, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        switch (message)
        {
            case Win32.WM_ENDSESSION when wParam != IntPtr.Zero:
                // The process ends when this returns.
                Left?.Invoke();
                Farewell.Save();
                break;
            case Win32.WM_POWERBROADCAST:
                Power((int)wParam.ToInt64(), lParam);
                break;
            case Win32.WM_WTSSESSION_CHANGE:
                Session((int)wParam.ToInt64());
                break;
        }
        return IntPtr.Zero;
    }

    private static void Power(int what, IntPtr lParam)
    {
        switch (what)
        {
            case Win32.PBT_APMSUSPEND: Left?.Invoke(); break;
            case Win32.PBT_APMRESUMEAUTOMATIC: Returned?.Invoke(); break;
            case Win32.PBT_POWERSETTINGCHANGE when lParam != IntPtr.Zero:
                var setting = Marshal.PtrToStructure<Win32.POWERBROADCAST_SETTING>(lParam);
                if (setting.PowerSetting == lidSwitchStateChange) isLidClosed = setting.Data == 0;
                else if (setting.PowerSetting == consoleDisplayState && setting.Data == 0) Left?.Invoke();
                break;
        }
    }

    private static void Session(int what)
    {
        switch (what)
        {
            case Win32.WTS_SESSION_LOCK:
                IsLocked = true;
                Left?.Invoke();
                break;
            case Win32.WTS_CONSOLE_DISCONNECT:
            case Win32.WTS_REMOTE_DISCONNECT:
                Left?.Invoke();
                break;
            case Win32.WTS_SESSION_UNLOCK:
                IsLocked = false;
                Returned?.Invoke();
                break;
            case Win32.WTS_CONSOLE_CONNECT:
            case Win32.WTS_REMOTE_CONNECT:
                Returned?.Invoke();
                break;
        }
    }
}

/// Before the app ends, for whatever reason: nothing that was said goes with
/// it. May be called more than once.
internal static class Farewell
{
    public static void Save()
    {
        Dictation.Shared.SaveOpenTakes();
        Inserter.GiveBack();
        Disk.Flush();
        Log.Flush();
    }
}
