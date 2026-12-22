using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security;
using Microsoft.Win32;

namespace OpenWhisper;

// What the app needs from Windows itself: the microphone, the start after
// signing in, and a few pages of the settings.

internal static class MicrophoneAccess
{
    private const string store = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone";

    /// Windows has three switches: one for the whole computer, one for this
    /// user, and one for all programs that do not come from its Store. The
    /// app in front does not get asked, it just hears nothing.
    public static bool IsBlocked =>
        !Demo.IsOn && (IsDenied(Registry.LocalMachine, store) || IsDenied(Registry.CurrentUser, store)
                       || IsDenied(Registry.CurrentUser, store + @"\NonPackaged"));

    private static bool IsDenied(RegistryKey root, string path)
    {
        try
        {
            using var key = root.OpenSubKey(path);
            return key?.GetValue("Value") is string value && value.Equals("Deny", StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or SecurityException) { return false; }
    }

    public static void OpenSettings() => Links.Open("ms-settings:privacy-microphone");
}

internal static class SoundSettings
{
    public static void Open() => Links.Open("ms-settings:sound");
}

/// Hands an address to the program that is responsible for it.
internal static class Links
{
    public static void Open(string address)
    {
        try { Process.Start(new ProcessStartInfo(address) { UseShellExecute = true })?.Dispose(); }
        catch (Exception error) when (error is Win32Exception or InvalidOperationException or FileNotFoundException)
        {
            // Without the address: it may be the one of a private server.
            Log.Write($"nothing could be opened: {error.GetType().Name}");
        }
    }
}

/// Starts with Windows. The entry shows up in the task manager under
/// "Startup apps", where it can be switched off as well.
internal static class Autostart
{
    private const string name = "OpenWhisper";
    private const string run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    /// What the task manager writes when somebody switches an entry off.
    private const string approved = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";

    public static bool IsEnabled
    {
        get
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(run);
                if (key?.GetValue(name) is not string) return false;
                using var state = Registry.CurrentUser.OpenSubKey(approved);
                // Even: on. Odd: switched off by the user.
                return state?.GetValue(name) is not byte[] { Length: > 0 } flags || (flags[0] & 1) == 0;
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException or SecurityException) { return false; }
        }
    }

    public static void Set(bool on)
    {
        if (Runtime.IsTest) return;
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(run);
            if (on)
            {
                var exe = File.Exists(Installer.Target) ? Installer.Target : Runtime.ExePath;
                key.SetValue(name, $"\"{exe}\" {Runtime.BackgroundArgument}");
            }
            else
            {
                key.DeleteValue(name, false);
            }
            using var state = Registry.CurrentUser.OpenSubKey(approved, true);
            state?.DeleteValue(name, false);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or SecurityException)
        {
            Log.Write($"start with Windows could not be changed: {error.GetType().Name}");
        }
    }
}

/// Windows 11 slows down programs without a window, timers above all. Not
/// while somebody is speaking.
internal static class FullSpeed
{
    public static void Hold(bool on)
    {
        const uint both = Win32.PROCESS_POWER_THROTTLING_EXECUTION_SPEED | Win32.PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION;
        var state = new Win32.PROCESS_POWER_THROTTLING_STATE { Version = 1, ControlMask = on ? both : 0 };
        var size = (uint)Marshal.SizeOf<Win32.PROCESS_POWER_THROTTLING_STATE>();
        if (Win32.SetProcessInformation(Win32.GetCurrentProcess(), Win32.ProcessPowerThrottling, ref state, size)) return;
        // Windows 10 does not know the second flag and refuses both.
        if (on) state.ControlMask = Win32.PROCESS_POWER_THROTTLING_EXECUTION_SPEED;
        Win32.SetProcessInformation(Win32.GetCurrentProcess(), Win32.ProcessPowerThrottling, ref state, size);
    }
}
