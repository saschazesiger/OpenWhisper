using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;

namespace OpenWhisper;

/// A short technical log at %LOCALAPPDATA%\OpenWhisper\OpenWhisper.log.
///
/// Never a transcript, never a key, never the server's address. Only what the
/// app tried and what Windows and the server answered.
internal static class Log
{
    public static readonly string Path = AppFolder.File("OpenWhisper.log");

    private static readonly SerialQueue queue = new();
    private static readonly UTF8Encoding utf8 = new(false);

    public static void Write(string message)
    {
        var line = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff", CultureInfo.InvariantCulture) + "  " + message + "\r\n";
        queue.PostQuietly(() =>
        {
            File.AppendAllText(Path, line, utf8);
            if (new FileInfo(Path).Length > 300_000) Shorten();
        });
    }

    private static void Shorten()
    {
        var lines = File.ReadAllLines(Path);
        File.WriteAllLines(Path, lines.Skip(lines.Length * 2 / 3), utf8);
    }

    /// The block behind "Copy diagnostics". Call it on the UI thread.
    public static string Snapshot()
    {
        var preferences = Preferences.Shared;
        var connection = !preferences.UsesServer ? $"Google, key {(preferences.GoogleKey.Length == 0 ? "missing" : "stored")}"
            : ServerAddress.Parse(preferences.Server) is { } server
                ? $"LiteLLM, {(server.IsEncrypted ? "https" : "http")}, {(server.IsLocal ? "local" : "internet")}, key {(preferences.ApiKey.Length == 0 ? "missing" : "stored")}"
                : "LiteLLM, no address";
        var key = preferences.HotkeyPaused ? "paused" : HotkeyMonitor.IsRunning ? "listening" : $"NOT listening ({HotkeyMonitor.LastError ?? "not started"})";
        return string.Join("\r\n", new[]
        {
            $"OpenWhisper {Runtime.Version}, {WindowsName}",
            $"Rights:        {(FrontApp.AreWeElevated ? "administrator" : "user")}, {(Installer.IsInstalled ? "installed" : "not installed")}",
            $"Microphone:    {(MicrophoneAccess.IsBlocked ? "BLOCKED" : "allowed")}, {(preferences.Microphone.Length == 0 ? "automatic" : "chosen")}",
            $"Key:           {preferences.Hotkey.Label}, {key}",
            $"Connection:    {connection}, checked: {(preferences.IsVerified ? "yes" : "no")}",
            $"Language:      {(preferences.Language.Id.Length == 0 ? "automatic" : preferences.Language.Id)}, {(preferences.Verbatim ? "verbatim" : "smart")}, {preferences.Vocabulary.Count} words",
        });
    }

    private static string WindowsName
    {
        get
        {
            // Windows 11 still calls itself 10 here. The build tells.
            var version = Environment.OSVersion.Version;
            object? revision = null;
            try
            {
                revision = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "UBR", null);
            }
            catch (Exception error) when (error is IOException or System.Security.SecurityException) { }
            return $"Windows {(version.Build >= 22_000 ? 11 : version.Major)} ({version.Build}.{revision ?? 0}), "
                + $"{RuntimeInformation.OSArchitecture}, app {RuntimeInformation.ProcessArchitecture}";
        }
    }

    /// Once everything runs, or it would say that nobody is listening.
    public static void Startup()
    {
        foreach (var line in Snapshot().Split(new[] { "\r\n" }, StringSplitOptions.None)) Write(line);
    }

    /// Before quitting: the last lines are the interesting ones.
    public static void Flush() => queue.Flush();
}
