using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;

namespace OpenWhisper;

/// Start-up. The app has no window of its own until asked; what it does have
/// is an icon next to the clock, a bar, and an ear for one key.
internal static class App
{
    private static Application? application;
    private static TrayIcon? tray;
    private static Stage? stage;
    private static bool isLeaving;

    [STAThread]
    private static int Main(string[] arguments)
    {
        AppDomain.CurrentDomain.UnhandledException += (_, crash) =>
        {
            Report("crashed", crash.ExceptionObject as Exception);
            // What was said is worth more than a tidy end.
            if (crash.IsTerminating) Farewell.Save();
        };
        TaskScheduler.UnobservedTaskException += (_, lost) => { Report("a task failed", lost.Exception.GetBaseException()); lost.SetObserved(); };

        if (Installer.HandleArguments(arguments)) return 0;
        if (Installer.InstallIfNeeded()) return 0;
        // Two copies would both hear the key and both insert the text.
        if (!SingleInstance.Claim(Open, Quit)) return 0;

        // .NET starts with as many threads as there are processors and adds
        // more only after half a second. An app in front that does not answer
        // must not hold up the voice for that long.
        ThreadPool.SetMinThreads(16, 16);

        application = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        application.DispatcherUnhandledException += (_, crash) =>
        {
            // One broken screen must not take the dictation with it.
            Report("a window failed", crash.Exception);
            crash.Handled = true;
        };
        application.SessionEnding += (_, _) => Farewell.Save();
        Ui.Attach(application.Dispatcher);
        Theme.Install(application);
        application.Startup += (_, _) => Begin();
        return application.Run();
    }

    private static void Begin()
    {
        Log.Write("---- launched");
        AppMenu.Quit = Quit;
        tray = new TrayIcon(Open);
        stage = new Stage();
        Dictation.Shared.Attach();
        Log.Startup();
        History.Shared.Attach();

        // Tests bring their own keys and need no introduction.
        if (Runtime.IsTest) return;
        // Started with Windows: nobody asked for a window.
        if (Runtime.IsBackgroundStart && Preferences.Shared.SetupDone) return;
        Open();
    }

    /// Somebody clicked the icon, or started the app again although it runs.
    private static void Open()
    {
        if (Preferences.Shared.SetupDone || Runtime.IsTest) MainWindow.Open(); else MainWindow.StartSetup();
    }

    private static void Quit()
    {
        if (isLeaving || application is null) return;
        isLeaving = true;
        // First the hook: from now on nobody answers it in time, and every
        // key of the computer would wait for that.
        HotkeyMonitor.Stop();
        MainWindow.Current?.Close();
        Farewell.Save();
        tray?.Dispose();
        stage?.Close();
        application.Shutdown();
    }

    /// Where it happened, but not what it said: messages can contain what
    /// somebody dictated.
    private static void Report(string what, Exception? error) =>
        Log.Write($"{what}: {error?.GetType().Name ?? "?"} {error?.StackTrace}");
}
