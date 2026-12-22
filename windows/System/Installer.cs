using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// The download is the app and its own installer. Started from anywhere, it
/// puts itself where programs of one user belong, tells Windows about it, and
/// goes on from there. Never asks for administrator rights.
internal static class Installer
{
    private const string name = "OpenWhisper";
    private const string uninstall = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\" + name;
    private const string homepage = "https://github.com/saschazesiger/OpenWhisper";

    private static readonly string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
    private static readonly string folder = Path.Combine(local, "Programs", name);
    private static readonly string shortcut =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), name + ".lnk");

    public static readonly string Target = Path.Combine(folder, name + ".exe");

    private static string Fresh => Target + ".new";
    private static string Old => Target + ".old";

    /// This process runs from the place where it belongs.
    public static bool IsInstalled =>
        string.Equals(Path.GetFullPath(Runtime.ExePath), Path.GetFullPath(Target), StringComparison.OrdinalIgnoreCase);

    // ------------------------------------------------------------ installing

    /// True: the installed copy was started, exit now.
    public static bool InstallIfNeeded()
    {
        if (Runtime.IsTest) return false;
        if (IsInstalled)
        {
            // What an update could not delete while the old one was running.
            Win32.DeleteFileW(Fresh);
            // Windows, or a virus scanner, may hold on to it a while longer.
            Task.Run(async () =>
            {
                for (var attempt = 0; attempt < 30 && !Win32.DeleteFileW(Old) && File.Exists(Old); attempt++) await Task.Delay(500);
            });
            if (InstalledVersion() != Runtime.Version) Register();
            return false;
        }
        try
        {
            if (!File.Exists(Target) || VersionOf(Target) <= VersionOf(Runtime.ExePath)) Replace();
            else Log.Write("a newer version is installed already, starting that one");
            Launch();
            return true;
        }
        catch (Exception error) when (IsExpected(error))
        {
            // A full disk, or a company that forbids programs in this place.
            // It works from here as well.
            Log.Write($"could not be installed: {error.GetType().Name} 0x{error.HResult:X8}");
            Win32.DeleteFileW(Fresh);
            return false;
        }
    }

    private static void Replace()
    {
        Directory.CreateDirectory(folder);
        // Copied first, exchanged then: a full disk must not cost the version
        // that is already there.
        File.Copy(Runtime.ExePath, Fresh, true);
        // The mark of a download. Whoever started this has answered the
        // question that comes with it, once is enough.
        Win32.DeleteFileW(Fresh + ":Zone.Identifier");
        SingleInstance.AskToQuit();
        // Windows lets go of a program a moment after it has ended.
        var isDone = false;
        for (var attempt = 0; attempt < 20 && !(isDone = Move(Fresh, Target)); attempt++) Thread.Sleep(50);
        if (!isDone)
        {
            // Still held by somebody, a virus scanner perhaps. A program that
            // is running can be renamed, though.
            Win32.DeleteFileW(Old);
            Move(Target, Old);
            if (!Move(Fresh, Target))
            {
                var code = Marshal.GetLastWin32Error();
                Move(Old, Target);
                throw new Win32Exception(code);
            }
            Win32.DeleteFileW(Old);
        }
        Register();
        Log.Write($"installed version {Runtime.Version}");
    }

    private static bool Move(string from, string to) =>
        Win32.MoveFileExW(from, to, Win32.MOVEFILE_REPLACE_EXISTING | Win32.MOVEFILE_WRITE_THROUGH);

    private static void Launch()
    {
        Log.Flush();
        Win32.AllowSetForegroundWindow(uint.MaxValue);
        // Somebody chose "Run as administrator". The app itself does not want
        // that, and the shell starts programs the way its user has them.
        var start = FrontApp.HasFullToken
            ? new ProcessStartInfo(
                // The whole path: a search would begin in the folder of the download.
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), $"\"{Target}\"")
            : new ProcessStartInfo(Target);
        start.UseShellExecute = false;
        start.WorkingDirectory = folder;
        Process.Start(start)?.Dispose();
    }

    /// The Start menu, and the list of installed apps.
    private static void Register()
    {
        try
        {
            ShellLink.Create(shortcut, Target, folder, Tr("Dictate into any app", "In jede App diktieren"));
            using var key = Registry.CurrentUser.CreateSubKey(uninstall);
            key.SetValue("DisplayName", name);
            key.SetValue("DisplayVersion", Runtime.Version);
            key.SetValue("DisplayIcon", Target);
            key.SetValue("Publisher", "Sascha Zesiger");
            key.SetValue("InstallLocation", folder);
            key.SetValue("InstallDate", DateTime.Now.ToString("yyyyMMdd", CultureInfo.InvariantCulture));
            key.SetValue("URLInfoAbout", homepage);
            key.SetValue("UninstallString", $"\"{Target}\" --uninstall");
            key.SetValue("QuietUninstallString", $"\"{Target}\" --uninstall --quiet");
            key.SetValue("EstimatedSize", (int)(new FileInfo(Target).Length / 1_024), RegistryValueKind.DWord);
            key.SetValue("NoModify", 1, RegistryValueKind.DWord);
            key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
        }
        // Without them it still runs.
        catch (Exception error) when (IsExpected(error)) { Log.Write($"no entry in the Start menu: {error.GetType().Name}"); }
    }

    private static string? InstalledVersion()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(uninstall);
            return key?.GetValue("DisplayVersion") as string;
        }
        catch (Exception error) when (IsExpected(error)) { return null; }
    }

    private static Version VersionOf(string file)
    {
        var info = FileVersionInfo.GetVersionInfo(file);
        return new Version(info.FileMajorPart, info.FileMinorPart, info.FileBuildPart, info.FilePrivatePart);
    }

    private static bool IsExpected(Exception error) => error is IOException or UnauthorizedAccessException or SecurityException
        or Win32Exception or COMException or InvalidCastException or InvalidOperationException;

    // ------------------------------------------------------------ arguments

    /// True: everything asked for is done, exit now.
    public static bool HandleArguments(string[] arguments)
    {
        Runtime.Read(arguments);
        if (Array.IndexOf(arguments, "--uninstall") < 0) return false;
        Uninstall(isQuiet: Array.IndexOf(arguments, "--quiet") >= 0);
        return true;
    }

    private static void Uninstall(bool isQuiet)
    {
        var alsoData = false;
        if (!isQuiet)
        {
            var answer = Win32.MessageBoxW(IntPtr.Zero, Tr(
                "OpenWhisper will be removed.\n\nDelete the history, the settings and the stored key as well?",
                "OpenWhisper wird entfernt.\n\nAuch den Verlauf, die Einstellungen und den gespeicherten Schlüssel löschen?"),
                name, Win32.MB_YESNOCANCEL | Win32.MB_ICONQUESTION | Win32.MB_DEFBUTTON2 | Win32.MB_SETFOREGROUND);
            if (answer is not (Win32.IDYES or Win32.IDNO)) return;
            alsoData = answer == Win32.IDYES;
        }

        SingleInstance.AskToQuit();
        // Windows deletes no folder that somebody is working in.
        Directory.SetCurrentDirectory(Path.GetPathRoot(local));
        Autostart.Set(false);
        Win32.DeleteFileW(shortcut);
        try { Registry.CurrentUser.DeleteSubKeyTree(uninstall, false); }
        catch (Exception error) when (IsExpected(error)) { }
        RemoveProgram();

        if (alsoData)
        {
            Credentials.Write(Credentials.Gemini, "");
            Credentials.Write(Credentials.LiteLLM, "");
            // Its last line would create the folder again.
            Log.Flush();
            try { Directory.Delete(AppFolder.Path, true); }
            catch (Exception error) when (IsExpected(error)) { }
        }
        if (!isQuiet)
            Win32.MessageBoxW(IntPtr.Zero, Tr("OpenWhisper has been removed.", "OpenWhisper wurde entfernt."),
                              name, Win32.MB_OK | Win32.MB_ICONINFORMATION | Win32.MB_SETFOREGROUND);
    }

    private static void RemoveProgram()
    {
        Win32.DeleteFileW(Fresh);
        Win32.DeleteFileW(Old);
        if (!Win32.DeleteFileW(Target) && File.Exists(Target))
        {
            // A program cannot delete itself while it runs, but it can be
            // moved. Windows clears the folder for temporary files on its own.
            var aside = Path.Combine(local, "Temp");
            try { Directory.CreateDirectory(aside); }
            catch (Exception error) when (IsExpected(error)) { }
            Move(Target, Path.Combine(aside, $"{name}-{Guid.NewGuid():N}.tmp"));
        }
        // Only when it is empty. Somebody may have put something there.
        try { Directory.Delete(folder); }
        catch (Exception error) when (IsExpected(error)) { }
    }
}
