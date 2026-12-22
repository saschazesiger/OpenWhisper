using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;

namespace OpenWhisper;

// One dictation, from the first sample to the finished text.
//
// The promise of this file: whatever was said is never lost. The complete
// recording stays in memory until a text exists, so every failure has the
// same cure. A fresh connection gets the whole recording again, much faster
// than it was spoken, and the user keeps talking meanwhile.

internal enum Link { Connecting, Live, Interrupted }

internal sealed class Utterance
{
    public sealed record Settings(Target Target, GeminiMode Mode, IReadOnlyList<string> Languages, IReadOnlyList<string> Vocabulary);

    /// Text is what gets inserted, empty if nobody spoke. Heard is word for
    /// word, as heard while speaking. Doubt is set when the cleaned text could
    /// not be trusted and the wording was kept instead.
    public sealed record Outcome(string Text, string Heard, Doubt? Doubt);

    /// Called on an internal queue. Set them before `Start`.
    public Action<string>? OnPreview { get; set; }
    public Action<Link>? OnLink { get; set; }
    /// A mistake that no retry can fix. The recording is still available.
    public Action<LiveError>? OnFatal { get; set; }

    private readonly Settings settings;
    private readonly SerialQueue queue = new();

    // All of this is only touched on `queue`.
    /// Only ever grows, so pieces of it can be lent out without a copy.
    private MemoryStream recording = new();
    private LiveSession? session;
    private int generation;
    private TurnText text;
    private GeminiMode mode;
    private int shownWords;
    private int failures;
    private Link link = Link.Connecting;
    private bool isOver;
    /// Set when no retry can help. The recording goes on regardless: a wrong
    /// key is no reason to lose what is being said right now.
    private LiveError? hopeless;

    private bool isFinishing;
    private bool isComplete;
    private long lastSign = Stopwatch.GetTimestamp();
    private long started = Stopwatch.GetTimestamp();
    private IDisposable? settling;
    private TaskCompletionSource<Outcome>? answer;
    /// The first, complete pass whose result was in doubt.
    private (Doubt Doubt, string Heard)? doubted;

    public Utterance(Settings settings)
    {
        this.settings = settings;
        mode = settings.Mode;
        text = new TurnText(settings.Mode);
    }

    // ------------------------------------------------------------ control

    public void Start() => queue.Post(Connect);

    /// 16 kHz, 16 bit, mono. The array must not change afterwards.
    public void Append(byte[] pcm) => queue.Post(() =>
    {
        if (isOver || isFinishing) return;
        recording.Write(pcm, 0, pcm.Length);
        session?.Send(new ArraySegment<byte>(pcm));
    });

    /// The key is up. Returns the text, or throws a LiveException once every
    /// attempt failed, or an OperationCanceledException after `Cancel`.
    public Task<Outcome> Finish()
    {
        var promise = new TaskCompletionSource<Outcome>(TaskCreationOptions.RunContinuationsAsynchronously);
        queue.Post(() =>
        {
            if (isOver || isFinishing)
            {
                promise.TrySetCanceled();
                return;
            }
            if (hopeless is not null)
            {
                End();
                promise.TrySetException(new LiveException(hopeless));
                return;
            }
            answer = promise;
            isFinishing = true;
            isComplete = false;
            failures = 0;
            started = Stopwatch.GetTimestamp();
            lastSign = started;
            // Without a session it is between two attempts. Do not wait out
            // the pause.
            if (session is not null) session.EndOfSpeech(); else Connect();
            Watch();
        });
        return promise.Task;
    }

    public void Cancel() => queue.Post(() =>
    {
        if (isOver) return;
        End();
        answer?.TrySetCanceled();
        answer = null;
    });

    /// 16 kHz, 16 bit, mono. Kept until the utterance is released.
    public byte[] Pcm => queue.Sync(() => recording.ToArray());

    /// Seconds recorded so far.
    public double Seconds => queue.Sync(() => Length);

    private double Length => (double)recording.Length / GeminiLive.BytesPerSecond;

    // ------------------------------------------------------------ connection

    private void Connect()
    {
        if (isOver) return;
        var current = ++generation;
        session?.Close();
        text = new TurnText(mode);
        isComplete = false;
        settling?.Dispose();
        lastSign = Stopwatch.GetTimestamp();

        session = new LiveSession(settings.Target, GeminiLive.Setup(mode, settings.Languages, settings.Vocabulary), queue, item =>
        {
            if (generation == current && !isOver) Handle(item);
        });
        session.Open();
        session.Send(new ArraySegment<byte>(recording.GetBuffer(), 0, (int)recording.Length));
        if (isFinishing) session.EndOfSpeech();
    }

    private void Handle(LiveEvent item)
    {
        lastSign = Stopwatch.GetTimestamp();
        switch (item.Kind)
        {
            case LiveEventKind.Ready:
                Set(Link.Live);
                break;
            case LiveEventKind.Interim:
                if (!isFinishing) failures = 0;
                text.ApplyInterim(item.Text);
                Show();
                break;
            case LiveEventKind.Final:
                text.ApplyFinal(item.Text);
                Show();
                Judge();
                break;
            case LiveEventKind.Complete:
                isComplete = true;
                Judge();
                break;
            case LiveEventKind.Closed:
                session = null;
                Recover(item.Error!);
                break;
        }
    }

    /// While a new connection catches up, the card keeps the text it had
    /// instead of starting again from the first word.
    private void Show()
    {
        var preview = text.Preview;
        var count = Words.Count(preview);
        if (isFinishing && !text.HasFinal && count < shownWords) return;
        if (!text.HasFinal && count < shownWords * 0.7) return;
        // A result that is about to be checked must not flash up first.
        if (text.HasFinal && isFinishing && mode == GeminiMode.Smart
            && Plausibility.Check(text.Heard, text.Finished) is not null) return;
        shownWords = count;
        OnPreview?.Invoke(preview);
    }

    private void Set(Link now)
    {
        if (link == now) return;
        link = now;
        OnLink?.Invoke(now);
    }

    private void Recover(LiveError error)
    {
        // A result that is complete does not need its connection any more.
        if (isFinishing && text.HasFinal && text.Finished.Length > 0)
        {
            Settle();
            return;
        }
        if (!error.IsWorthRetrying)
        {
            Conclude(error);
            return;
        }
        failures++;
        Set(Link.Interrupted);
        if (isFinishing && failures > 2)
        {
            Conclude(error);
            return;
        }
        var pause = isFinishing ? 0.2 * failures : Math.Min(3, 0.3 * Math.Pow(2, failures - 1));
        var current = generation;
        queue.After(pause, () =>
        {
            if (generation == current && session is null) Connect();
        });
    }

    /// No way forward with this attempt.
    private void Conclude(LiveError error)
    {
        if (doubted is { } first)
        {
            // The second pass was only a check. The first one heard it all.
            Deliver(new Outcome(Tidied(first.Heard), first.Heard, first.Doubt));
            return;
        }
        if (answer is { } promise)
        {
            End();
            answer = null;
            promise.TrySetException(new LiveException(error));
        }
        else
        {
            hopeless = error;
            generation++;
            session?.Close();
            session = null;
            OnFatal?.Invoke(error);
        }
    }

    // ------------------------------------------------------------ result

    /// Text and completion arrive in no guaranteed order. Both together mean
    /// done. One alone gets a short moment for the other to follow.
    private void Judge()
    {
        if (!isFinishing) return;
        settling?.Dispose();
        var hasText = text.HasFinal && text.Finished.Length > 0;
        if (hasText && isComplete) { Settle(); return; }
        if (!text.HasFinal && !isComplete) return;
        settling = queue.After(hasText ? 0.25 : 0.45, Settle);
    }

    private void Settle()
    {
        if (!isFinishing || isOver) return;
        settling?.Dispose();

        if (mode == GeminiMode.Smart)
        {
            if (Plausibility.Check(text.Heard, text.Finished) is not { } doubt)
            {
                Deliver(new Outcome(text.Finished, text.Heard, null));
                return;
            }
            // Something is missing. Ask again, this time for every word.
            doubted = (doubt, text.Heard);
            mode = GeminiMode.Verbatim;
            failures = 0;
            started = Stopwatch.GetTimestamp();
            Connect();
            return;
        }

        var heard = doubted?.Heard ?? text.Heard;
        var words = Tidied(text.Finished);
        // Even the word-for-word pass can fall short of what was heard live.
        // Smaller differences are for the better: this pass heard it all in
        // one piece.
        if (Plausibility.Check(heard, words) is not (null or Doubt.Obeyed)) words = Tidied(heard);
        // The user asked for every word, fillers included.
        if (settings.Mode == GeminiMode.Verbatim && text.Finished.Length > 0 && words == Tidied(text.Finished)) words = text.Finished;
        Deliver(new Outcome(words, heard, doubted?.Doubt));
    }

    private string Tidied(string words) => Tidy.FillersRemoved(words,
        english: settings.Languages.Count > 0 && settings.Languages[0].StartsWith("en", StringComparison.Ordinal));

    private void Deliver(Outcome outcome)
    {
        End();
        // Up to 19 MB. Without a text the caller may want to keep it.
        if (outcome.Text.Length > 0) recording = new MemoryStream();
        answer?.TrySetResult(outcome);
        answer = null;
    }

    private void End()
    {
        isOver = true;
        settling?.Dispose();
        generation++;
        session?.Close();
        session = null;
        OnPreview = null;
        OnLink = null;
        OnFatal = null;
    }

    /// After the key is up, silence from the server is a failure.
    private void Watch() => queue.After(0.25, () =>
    {
        if (!isFinishing || isOver) return;
        // A long recording that is sent again takes a while to be heard.
        var isAgain = failures > 0 || doubted is not null;
        var patience = link != Link.Live ? LiveSession.ConnectTimeout + 1 : 4 + Length * (isAgain ? 0.15 : 0.02);
        if (Since(started) > 25 + Length * 0.5)
        {
            session?.Close();
            session = null;
            Conclude(LiveError.Timeout);
            return;
        }
        if (Since(lastSign) > patience && session is not null)
        {
            session.Close();
            session = null;
            Recover(LiveError.Timeout);
        }
        Watch();
    });

    private static double Since(long moment) => (double)(Stopwatch.GetTimestamp() - moment) / Stopwatch.Frequency;
}
