using System;
using System.IO;
using System.Text;
using System.Threading;

namespace OpenWhisper;

internal enum FileState
{
    /// There is no such file.
    Missing,
    Read,
    /// It made no sense and has another name now.
    PutAside,
    /// Another program holds it, or it may not be touched. What is in it is
    /// not known, so nothing may be written over it.
    Held,
}

/// Reads a file only this app writes. Backups, virus scanners and Excel look
/// at it all the same, and sometimes let nobody else in meanwhile.
internal static class OwnFile
{
    /// `understand` throws FormatException for what it does not understand.
    /// Asks up to `attempts` times, a fifth of a second apart.
    public static FileState Load<T>(string path, string aside, Func<string, T> understand, out T? found, int attempts = 1) where T : class
    {
        found = null;
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                if (!File.Exists(path)) return FileState.Missing;
                found = understand(Text(path));
                return FileState.Read;
            }
            catch (FormatException)
            {
                // Unreadable is not the same as worthless. Put aside, it is
                // not overwritten, and somebody may want to look at it.
                try
                {
                    File.Delete(aside);
                    File.Move(path, aside);
                    return FileState.PutAside;
                }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return FileState.Held; }
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                if (attempt >= attempts) return FileState.Held;
                Thread.Sleep(200);
            }
        }
    }

    /// Also while somebody else is writing in it or wants to delete it.
    private static string Text(string path)
    {
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var reader = new StreamReader(file, Encoding.UTF8);
        return reader.ReadToEnd();
    }
}
