using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Threading;

namespace OpenWhisper;

/// Two copies would both hear the key and both insert the text. So there is
/// one per user, and the others only knock.
internal static class SingleInstance
{
    // Local: every signed-in user has their own. A copy started by a test
    // has other names and never meets the normal one.
    private static readonly string name = @"Local\OpenWhisper" + (Runtime.IsTest ? $".test.{Hash(AppFolder.Path):x8}" : "");

    /// Whoever holds it is the one that runs. Windows gives it back when the
    /// process ends, however that happens.
    private static readonly Mutex running = new(false, name + ".running");
    private static readonly EventWaitHandle open = new(false, EventResetMode.AutoReset, name + ".open");
    private static readonly EventWaitHandle quit = new(false, EventResetMode.AutoReset, name + ".quit");
    /// The answer: yes, I am alive and showing my window.
    private static readonly EventWaitHandle heard = new(false, EventResetMode.AutoReset, name + ".heard");

    static SingleInstance()
    {
        // A copy that was started as administrator keeps everybody else out,
        // even the same person starting it the ordinary way. That start would
        // end with an error of .NET instead of a window.
        try
        {
            using var identity = WindowsIdentity.GetCurrent();
            if (identity.User is not { } me) return;
            var mutex = new MutexSecurity();
            mutex.AddAccessRule(new MutexAccessRule(me, MutexRights.FullControl, AccessControlType.Allow));
            running.SetAccessControl(mutex);
            var signal = new EventWaitHandleSecurity();
            signal.AddAccessRule(new EventWaitHandleAccessRule(me, EventWaitHandleRights.FullControl, AccessControlType.Allow));
            foreach (var handle in new[] { open, quit, heard }) handle.SetAccessControl(signal);
        }
        catch (Exception error) when (error is UnauthorizedAccessException or SystemException)
        {
            Log.Write($"the other copies keep their rights: {error.GetType().Name}");
        }
    }

    /// False: another copy is running and has been asked to show its window,
    /// so this one can go. Both callbacks arrive on the UI thread.
    ///
    /// Call it on the thread that lives as long as the process.
    public static bool Claim(Action onOpenRequested, Action onQuitRequested)
    {
        if (!Take(0))
        {
            // Windows starts it after signing in. If it runs already, fine.
            if (Runtime.IsBackgroundStart) return false;
            // We were just clicked, so the right to come to the front is ours
            // to give away.
            Win32.AllowSetForegroundWindow(uint.MaxValue);
            heard.Reset();
            open.Set();
            var answer = Wait(new WaitHandle[] { heard, running }, 8);
            if (answer == 0) return false;
            if (answer < 0)
            {
                EndOthers();
                if (!Take(5)) return false;
            }
            // Otherwise the other one was just leaving, and the place is ours.
        }
        open.Reset();
        quit.Reset();

        new Thread(() =>
        {
            var both = new WaitHandle[] { open, quit };
            while (true)
            {
                var isOpen = WaitHandle.WaitAny(both) == 0;
                // Asked while still starting up. The answer comes from the UI
                // thread, so that it proves that this one is alive.
                while (!Ui.IsReady) Thread.Sleep(30);
                Ui.Post(() =>
                {
                    if (isOpen) heard.Set();
                    (isOpen ? onOpenRequested : onQuitRequested)();
                });
            }
        }) { Name = "single instance", IsBackground = true }.Start();
        return true;
    }

    /// For the installer: the running copy saves its work and goes. Returns
    /// once it is gone.
    public static void AskToQuit()
    {
        if (!Take(0))
        {
            quit.Set();
            if (!Take(8))
            {
                EndOthers();
                if (!Take(5)) return;
            }
        }
        // The next copy must not hear a request that was meant for this one.
        quit.Reset();
        running.ReleaseMutex();
    }

    private static bool Take(double seconds) => Wait(new WaitHandle[] { running }, seconds) == 0;

    /// The index of the first one that is free, or -1.
    private static int Wait(WaitHandle[] handles, double seconds)
    {
        try
        {
            var index = WaitHandle.WaitAny(handles, TimeSpan.FromSeconds(seconds));
            return index == WaitHandle.WaitTimeout ? -1 : index;
        }
        // Its owner ended without giving it back. It is ours all the same.
        catch (AbandonedMutexException) { return Array.IndexOf(handles, running); }
    }

    /// A copy that hangs. It has had its chance to save.
    private static void EndOthers()
    {
        using var me = Process.GetCurrentProcess();
        foreach (var other in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(Installer.Target)))
        {
            using (other)
            {
                try
                {
                    if (other.Id == me.Id || other.SessionId != me.SessionId) continue;
                    other.Kill();
                    other.WaitForExit(3_000);
                }
                catch (Exception error) when (error is Win32Exception or InvalidOperationException) { }
            }
        }
        Log.Write("a copy that did not answer was ended");
    }

    /// The one of .NET may differ from process to process.
    private static uint Hash(string text)
    {
        var hash = 2_166_136_261;
        foreach (var character in text.ToLowerInvariant()) hash = unchecked((hash ^ character) * 16_777_619);
        return hash;
    }
}
