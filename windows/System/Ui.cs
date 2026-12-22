using System;
using System.Windows.Threading;

namespace OpenWhisper;

/// The thread that owns the windows. Everything that several parts of the
/// app look at is changed there and nowhere else.
internal static class Ui
{
    private static Dispatcher? dispatcher;

    public static void Attach(Dispatcher main) => dispatcher = main;

    public static bool IsReady => dispatcher is not null;
    public static bool IsHere => dispatcher is null || dispatcher.CheckAccess();

    /// As soon as the windows have a moment. Always later, never at once.
    public static void Post(Action action)
    {
        var main = dispatcher;
        if (main is null || main.HasShutdownStarted) return;
        main.BeginInvoke(DispatcherPriority.Normal, action);
    }

    /// Call it on the UI thread. Dispose what comes back and it never happens.
    public static IDisposable After(double seconds, Action action)
    {
        var timer = Timer(seconds);
        timer.Tick += (_, _) => { timer.Stop(); action(); };
        timer.Start();
        return new Running(timer);
    }

    public static IDisposable Every(double seconds, Action action)
    {
        var timer = Timer(seconds);
        timer.Tick += (_, _) => action();
        timer.Start();
        return new Running(timer);
    }

    private static DispatcherTimer Timer(double seconds) =>
        new(DispatcherPriority.Normal, dispatcher ?? Dispatcher.CurrentDispatcher)
        {
            Interval = TimeSpan.FromSeconds(Math.Max(0.001, seconds)),
        };

    private sealed class Running : IDisposable
    {
        private readonly DispatcherTimer timer;
        public Running(DispatcherTimer timer) => this.timer = timer;
        public void Dispose() => timer.Stop();
    }
}
