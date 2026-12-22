using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Interop;
using Microsoft.Win32;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// The icon next to the clock. A click opens the window, a right click the
/// menu. Asked from Windows directly: the class of .NET for it would bring
/// along a second set of windows and controls.
internal sealed class TrayIcon : IDisposable
{
    private const int callback = Native.WM_APP + 1;
    private readonly int taskbarCreated = Native.RegisterWindowMessageW("TaskbarCreated");

    private readonly Action onClick;
    private readonly HwndSource window;
    private System.Drawing.Icon? icon;
    private bool isThere;
    private IDisposable? trying;

    public TrayIcon(Action onClick)
    {
        this.onClick = onClick;
        // Windows tells every window when the taskbar has started again, but
        // not message-only ones. So this is a real one that is never shown.
        const int popup = unchecked((int)0x80000000);
        window = new HwndSource(new HwndSourceParameters("OpenWhisper tray")
        {
            Width = 0,
            Height = 0,
            WindowStyle = popup,
            ExtendedWindowStyle = Native.WS_EX_TOOLWINDOW,
        });
        window.AddHook(Hear);
        AppMenu.Owner = window.Handle;
        Theme.Changed += Refresh;
        SystemEvents.DisplaySettingsChanged += DisplayChanged;
        Dictation.Shared.Changed += Refresh;
        Preferences.Shared.Changed += PreferenceChanged;
        Refresh();
    }

    public void Dispose()
    {
        Theme.Changed -= Refresh;
        SystemEvents.DisplaySettingsChanged -= DisplayChanged;
        Dictation.Shared.Changed -= Refresh;
        Preferences.Shared.Changed -= PreferenceChanged;
        trying?.Dispose();
        var data = Data(0);
        Native.Shell_NotifyIconW(Native.NIM_DELETE, ref data);
        window.Dispose();
        icon?.Dispose();
    }

    private void DisplayChanged(object? sender, EventArgs e) => Ui.Post(() => { shown = null; Refresh(); });
    private void PreferenceChanged(string name) { if (name == nameof(Preferences.HotkeyPaused)) Ui.Post(Refresh); }

    // ------------------------------------------------------------ what it shows

    private (bool IsDark, int Size, string Tip)? shown;

    private void Refresh()
    {
        var phase = Dictation.Shared.Phase;
        var tip = phase.Kind switch
        {
            PhaseKind.Listening => Tr("OpenWhisper is listening", "OpenWhisper hört zu"),
            PhaseKind.Failed when phase.Failure is { IsHint: false } failure => "OpenWhisper: " + new FailureText(failure).Title,
            _ when Preferences.Shared.HotkeyPaused => Tr("OpenWhisper, key paused", "OpenWhisper, Taste pausiert"),
            _ => "OpenWhisper",
        };
        var primary = Native.MonitorFromWindow(IntPtr.Zero, Native.MONITOR_DEFAULTTOPRIMARY);
        var size = Native.GetSystemMetricsForDpi(Native.SM_CXSMICON, Native.DpiOf(primary));
        var next = (Theme.IsTaskbarDark, size, tip);
        if (next == shown) return;

        var old = icon;
        if (shown?.IsDark != next.IsTaskbarDark || shown?.Size != size) icon = Load(next.IsTaskbarDark ? "tray-light.ico" : "tray-dark.ico", size);
        shown = next;
        Put();
        if (!ReferenceEquals(old, icon)) old?.Dispose();
    }

    private static System.Drawing.Icon? Load(string name, int size)
    {
        using var stream = typeof(TrayIcon).Assembly.GetManifestResourceStream(name);
        return stream is null ? null : new System.Drawing.Icon(stream, size, size);
    }

    private void Put()
    {
        var data = Data(Native.NIF_MESSAGE | Native.NIF_ICON | Native.NIF_TIP | Native.NIF_SHOWTIP);
        if (isThere && Native.Shell_NotifyIconW(Native.NIM_MODIFY, ref data)) return;
        isThere = Native.Shell_NotifyIconW(Native.NIM_ADD, ref data);
        if (isThere)
        {
            data.uVersion = Native.NOTIFYICON_VERSION_4;
            Native.Shell_NotifyIconW(Native.NIM_SETVERSION, ref data);
            return;
        }
        // Right after signing in the taskbar may not be ready yet.
        trying?.Dispose();
        trying = Ui.After(2, Put);
    }

    private Native.NOTIFYICONDATAW Data(uint flags) => new()
    {
        cbSize = Marshal.SizeOf<Native.NOTIFYICONDATAW>(),
        hWnd = window.Handle,
        uID = 1,
        uFlags = flags,
        uCallbackMessage = callback,
        hIcon = icon?.Handle ?? IntPtr.Zero,
        szTip = Characters.Prefix(shown?.Tip ?? "OpenWhisper", 120),
        szInfo = "",
        szInfoTitle = "",
    };

    // ------------------------------------------------------------ clicks

    private IntPtr Hear(IntPtr handle, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message == taskbarCreated)
        {
            isThere = false;
            Put();
        }
        else if (message == callback)
        {
            handled = true;
            switch ((int)(lParam.ToInt64() & 0xFFFF))
            {
                case Native.NIN_SELECT:
                case Native.NIN_KEYSELECT:
                    onClick();
                    break;
                case Native.WM_CONTEXTMENU: AppMenu.Open(); break;
            }
        }
        return IntPtr.Zero;
    }
}
