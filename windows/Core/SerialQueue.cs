using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenWhisper;

/// One thing after the other, on threads of the pool. What is only touched
/// from here needs no lock of its own.
internal sealed class SerialQueue
{
    private readonly object gate = new();       // for the list
    private readonly object turn = new();       // held while something runs
    private readonly Queue<Action> waiting = new();
    private bool isScheduled;

    public void Post(Action action)
    {
        lock (gate)
        {
            waiting.Enqueue(action);
            if (isScheduled) return;
            isScheduled = true;
        }
        ThreadPool.QueueUserWorkItem(_ => Work());
    }

    /// Dispose to call it off.
    public IDisposable After(double seconds, Action action)
    {
        var delay = new Delayed();
        Task.Delay(TimeSpan.FromSeconds(seconds), delay.Token).ContinueWith(
            _ => Post(() => { if (!delay.IsOff) action(); }),
            CancellationToken.None, TaskContinuationOptions.OnlyOnRanToCompletion, TaskScheduler.Default);
        return delay;
    }

    /// Waits until everything posted so far is done, then asks. Works on the
    /// caller's own thread, so a busy pool cannot hold up the window.
    public T Sync<T>(Func<T> question)
    {
        if (Monitor.IsEntered(turn)) return question();
        lock (turn)
        {
            while (Next() is { } action) action();
            return question();
        }
    }

    private void Work()
    {
        while (true)
        {
            // Taking and running belong together, or `Sync` could overtake.
            lock (turn)
            {
                if (Next() is not { } action) return;
                action();
            }
        }
    }

    private Action? Next()
    {
        lock (gate)
        {
            if (waiting.Count > 0) return waiting.Dequeue();
            isScheduled = false;
            return null;
        }
    }

    private sealed class Delayed : IDisposable
    {
        private readonly CancellationTokenSource source = new();
        private volatile bool isOff;

        public CancellationToken Token => source.Token;
        public bool IsOff => isOff;

        public void Dispose()
        {
            isOff = true;
            source.Cancel();
        }
    }
}
