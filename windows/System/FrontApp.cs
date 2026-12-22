using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace OpenWhisper;

/// The app the keys go to right now.
internal sealed class FrontApp
{
    public IntPtr Window { get; private set; }
    public uint Process { get; private set; }
    public uint Thread { get; private set; }
    public bool IsOurs { get; private set; }
    /// Runs as administrator while we do not: Windows drops the keys we send
    /// there without a word.
    public bool IsElevated { get; private set; }
    private string? path;

    private static readonly uint me = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
    private static readonly int? ownLevel = Level(Win32.GetCurrentProcess(), out _);

    public static bool IsUs
    {
        get
        {
            Win32.GetWindowThreadProcessId(Win32.GetForegroundWindow(), out var process);
            return process == me;
        }
    }

    /// The taskbar, or what folds out of it. In front after a click on the
    /// icon of this app, and nothing one could write in.
    public static bool IsTaskbar(IntPtr window)
    {
        var name = new StringBuilder(256);
        return Win32.GetClassNameW(window, name, name.Capacity) > 0 && name.ToString() is "Shell_TrayWnd"
            or "Shell_SecondaryTrayWnd" or "NotifyIconOverflowWindow" or "TopLevelWindowForOverflowXamlIsland";
    }

    public static FrontApp Current()
    {
        var window = Win32.GetForegroundWindow();
        var thread = Win32.GetWindowThreadProcessId(window, out var process);
        var app = new FrontApp { Window = window, Process = process, Thread = thread, IsOurs = process == me };
        if (window == IntPtr.Zero || app.IsOurs) return app;

        var handle = Win32.OpenProcess(Win32.PROCESS_QUERY_LIMITED_INFORMATION, false, process);
        if (handle == IntPtr.Zero) return app;
        try
        {
            app.path = PathOf(handle);
            var level = Level(handle, out var isDenied);
            // An ordinary process may not even look at the rights of an
            // elevated one. That is an answer, too.
            app.IsElevated = ownLevel is { } own && (level is { } theirs ? theirs > own : isDenied && own < High);
        }
        finally { Win32.CloseHandle(handle); }
        return app;
    }

    // ------------------------------------------------------------ name

    private static readonly Dictionary<string, string> names = new(StringComparer.OrdinalIgnoreCase);

    /// "Google Chrome", not "chrome.exe". Reads the file the first time, so
    /// not on the UI thread.
    public string? FindName()
    {
        if (IsOurs) return "OpenWhisper";
        var file = path;
        if (file is not null && Path.GetFileName(file).Equals("ApplicationFrameHost.exe", StringComparison.OrdinalIgnoreCase))
            file = InsideFrame() ?? file;
        if (string.IsNullOrEmpty(file)) return null;
        lock (names)
        {
            if (names.TryGetValue(file!, out var known)) return known;
            string? name = null;
            try { name = FileVersionInfo.GetVersionInfo(file!).FileDescription?.Trim(); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException) { }
            if (string.IsNullOrEmpty(name)) name = Path.GetFileNameWithoutExtension(file);
            return names[file!] = name!;
        }
    }

    /// Apps from the Store all live inside the same frame. The window of the
    /// app itself belongs to another process.
    private string? InsideFrame()
    {
        string? found = null;
        Win32.EnumChildWindows(Window, (child, _) =>
        {
            Win32.GetWindowThreadProcessId(child, out var owner);
            if (owner == 0 || owner == Process) return true;
            var handle = Win32.OpenProcess(Win32.PROCESS_QUERY_LIMITED_INFORMATION, false, owner);
            if (handle == IntPtr.Zero) return true;
            try { found = PathOf(handle); } finally { Win32.CloseHandle(handle); }
            return found is null;
        }, IntPtr.Zero);
        return found;
    }

    private static string? PathOf(IntPtr process)
    {
        var text = new StringBuilder(1_024);
        var length = (uint)text.Capacity;
        return Win32.QueryFullProcessImageNameW(process, 0, text, ref length) ? text.ToString() : null;
    }

    // ------------------------------------------------------------ rights

    /// SECURITY_MANDATORY_HIGH_RID
    private const int High = 0x3000;

    public static bool AreWeElevated => ownLevel >= High;

    /// Administrator only for this one start, while the desktop belongs to an
    /// ordinary user. Not the same as an account that is always administrator.
    public static bool HasFullToken
    {
        get
        {
            if (!Win32.OpenProcessToken(Win32.GetCurrentProcess(), Win32.TOKEN_QUERY, out var token)) return false;
            var buffer = Marshal.AllocHGlobal(4);
            try
            {
                return Win32.GetTokenInformation(token, Win32.TokenElevationType, buffer, 4, out _)
                    && Marshal.ReadInt32(buffer) == Win32.TokenElevationTypeFull;
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
                Win32.CloseHandle(token);
            }
        }
    }

    /// The integrity level: 0x2000 for ordinary apps, 0x3000 for administrators.
    private static int? Level(IntPtr process, out bool isDenied)
    {
        isDenied = false;
        if (!Win32.OpenProcessToken(process, Win32.TOKEN_QUERY, out var token))
        {
            isDenied = Marshal.GetLastWin32Error() == Win32.ERROR_ACCESS_DENIED;
            return null;
        }
        var buffer = IntPtr.Zero;
        try
        {
            Win32.GetTokenInformation(token, Win32.TokenIntegrityLevel, IntPtr.Zero, 0, out var size);
            if (size == 0) return null;
            buffer = Marshal.AllocHGlobal((int)size);
            if (!Win32.GetTokenInformation(token, Win32.TokenIntegrityLevel, buffer, size, out _)) return null;
            // TOKEN_MANDATORY_LABEL begins with the pointer to the SID, and
            // the level is the last part of that SID.
            var sid = Marshal.ReadIntPtr(buffer);
            var count = Marshal.ReadByte(Win32.GetSidSubAuthorityCount(sid));
            return count == 0 ? null : Marshal.ReadInt32(Win32.GetSidSubAuthority(sid, (uint)(count - 1)));
        }
        finally
        {
            if (buffer != IntPtr.Zero) Marshal.FreeHGlobal(buffer);
            Win32.CloseHandle(token);
        }
    }
}
