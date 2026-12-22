using System;
using System.Diagnostics;
using System.Reflection;

namespace OpenWhisper;

/// How this copy was started.
internal static class Runtime
{
    public static string? Variable(string name)
    {
        var value = Environment.GetEnvironmentVariable(name);
        return string.IsNullOrEmpty(value) ? null : value;
    }

    /// Started by a test or for the screenshots. Such a copy installs
    /// nothing, stores no keys and leaves the normal one alone.
    public static readonly bool IsTest =
        Demo.IsOn || Variable("OPENWHISPER_DATA") is not null
        || Variable("OPENWHISPER_SERVER") is not null || Variable("OPENWHISPER_GOOGLE_KEY") is not null;

    /// Started by Windows after signing in, not by a person.
    public static bool IsBackgroundStart { get; private set; }
    public const string BackgroundArgument = "--background";

    public static void Read(string[] arguments) =>
        IsBackgroundStart = Array.IndexOf(arguments, BackgroundArgument) >= 0;

    public static readonly string Version = Short(Assembly.GetExecutingAssembly().GetName().Version);

    public static string Short(Version? version) =>
        version is null ? "0.0.0" : $"{version.Major}.{version.Minor}.{Math.Max(0, version.Build)}";

    public static readonly string ExePath = FindExe();

    private static string FindExe()
    {
        using var me = Process.GetCurrentProcess();
        return me.MainModule?.FileName ?? Assembly.GetExecutingAssembly().Location;
    }
}

/// Seconds since the computer started. Unlike the clock on the wall it never
/// jumps, so it is the one to measure with.
internal static class Clock
{
    public static double Now => (double)Stopwatch.GetTimestamp() / Stopwatch.Frequency;
}

internal static class Background
{
    /// For work nobody waits for. A full disk or a missing loudspeaker must
    /// not end the app, and there is nobody here who could be told.
    public static void PostQuietly(this SerialQueue queue, Action action) => queue.Post(() =>
    {
        try { action(); } catch (Exception) { }
    });

    /// Waits until everything posted so far is done.
    public static void Flush(this SerialQueue queue) => queue.Sync(() => true);
}
