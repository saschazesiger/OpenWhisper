using System;
using System.IO;
using System.Text;

namespace OpenWhisper;

/// %LOCALAPPDATA%\OpenWhisper. Local and not roaming: recordings have no
/// business on a file server.
internal static class AppFolder
{
    public static readonly string Path = Find();

    private static string Find()
    {
        var folder = Runtime.Variable("OPENWHISPER_DATA") ?? System.IO.Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OpenWhisper");
        try { Directory.CreateDirectory(folder); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        return folder;
    }

    public static string File(string name) => System.IO.Path.Combine(Path, name);
}

/// Writes in the background, one file after the other.
internal static class Disk
{
    private static readonly SerialQueue queue = new();
    private static readonly UTF8Encoding utf8 = new(false);

    /// The text is made in the background, too. `then` only happens when it
    /// has arrived on the disk.
    public static void Write(string path, Func<string> text, Action? then = null) => queue.PostQuietly(() =>
    {
        try
        {
            WriteWhole(path, utf8.GetBytes(text()));
            then?.Invoke();
        }
        catch (Exception error) { Log.Write($"{System.IO.Path.GetFileName(path)} could not be written: {error.GetType().Name}"); }
    });

    /// Everything or nothing: a crash or a full disk must not leave half a
    /// file where a whole one was.
    public static void WriteWhole(string path, byte[] content)
    {
        var fresh = path + ".new";
        using (var file = new FileStream(fresh, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            file.Write(content, 0, content.Length);
            file.Flush(true);
        }
        // Virus scanners like to look at a file the moment it is closed.
        for (var attempt = 0; ; attempt++)
        {
            if (Win32.MoveFileExW(fresh, path, Win32.MOVEFILE_REPLACE_EXISTING | Win32.MOVEFILE_WRITE_THROUGH)) return;
            var code = System.Runtime.InteropServices.Marshal.GetLastWin32Error();
            if (attempt == 5) throw new IOException($"error {code}");
            System.Threading.Thread.Sleep(40);
        }
    }

    public static void Flush() => queue.Flush();
}
