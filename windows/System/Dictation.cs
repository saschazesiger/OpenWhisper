using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;

namespace OpenWhisper;

/// The whole flow in one place: key down, listen, key up, insert, remember.
/// Everything else either feeds this or displays it. UI thread only.
internal sealed class Dictation
{
    public static readonly Dictation Shared = new();

    /// The phase, the link, the last text or what is being sent again.
    public event Action? Changed;
    /// Just before the bar shows something new: time to move it to the screen
    /// people are looking at.
    public event Action? Appearing;

    public Phase Phase { get; private set; } = Phase.Idle;
    public Link Link { get; private set; } = Link.Connecting;
    public string LastText { get; private set; } = "";
    /// When the current dictation began, in UTC. The card counts from here.
    public DateTime StartedAt { get; private set; } = DateTime.UtcNow;
    public LiveText Live { get; } = new();

    /// One dictation on its way from the microphone to the text field.
    private sealed class Take
    {
        public readonly Utterance Utterance;
        public readonly DateTime Date = DateTime.UtcNow;
        public readonly double Began = Clock.Now;
        public double Length;
        public bool IsRevealed;
        public bool HandsFree;
        public double LastVoice = Clock.Now;
        /// Seconds in which somebody was audibly speaking.
        public double Voice;
        public bool IsCancelled;
        /// Sent again from a saved recording, which is still there.
        public bool IsFromDisk;
        /// Known, but not inserted yet.
        public string? Text;
        /// Begun with the button in the app's own window.
        public bool IsFromWindow;
        /// What was on the bar before. If this turns out to be a shortcut and
        /// not a dictation, it comes back.
        public Shown? Before;

        public Take(Utterance utterance, bool handsFree) { Utterance = utterance; HandsFree = handsFree; }
    }

    private sealed record Shown(Take? Take = null, Failure? Failure = null, UnsentTake? Saved = null);

    private static KeyListener Listener => HotkeyMonitor.Listener;

    /// The one being spoken, or the last one, until its result is shown.
    private Take? current;
    private IDisposable? clock;
    private IDisposable? rest;
    /// Texts are inserted in the order they were spoken, even when a second
    /// dictation starts before the first one has arrived.
    private Task line = Task.CompletedTask;
    private UnsentTake? failedTake;
    /// Every dictation without a text so far. Saved if the app has to quit.
    private readonly List<Take> open = new();
    /// Something went wrong with an earlier dictation while a new one was
    /// being spoken. It is told as soon as there is room for it.
    private (Failure Failure, UnsentTake? Saved)? missed;
    private bool isAtFullSpeed;
    /// Recordings that are being sent again from the history page.
    private readonly HashSet<string> resending = new();

    private Dictation() { if (Demo.IsOn) LastText = Demo.LastText; }

    public void Attach()
    {
        Listener.OnAction = Perform;
        if (Demo.IsOn) return;
        // The lid closes, the screen locks, the session ends: what was said
        // until then counts, and nobody is recorded who has left the desk.
        SystemWindow.Left += () =>
        {
            if (!Phase.IsListening) return;
            Listener.Reset();
            Finish();
        };
        _ = SystemWindow.Handle;
        HotkeyMonitor.Start();
        Sounds.Prepare();
        TextField.Prepare();
        Recorder.Prepare(Preferences.Shared.Microphone);
    }

    /// The app is about to quit. Nothing that was said goes with it.
    public void SaveOpenTakes()
    {
        foreach (var take in open.Where(take => !take.IsCancelled && !take.IsFromDisk))
        {
            // Finished, and only waiting for its turn.
            if (take.Text is { } text) History.Shared.Add(new Entry(take.Date, take.Length, text));
            else History.Shared.Keep(take.Utterance.Pcm);
        }
        open.Clear();
    }

    private void Perform(GestureAction action)
    {
        switch (action)
        {
            case GestureAction.Start:
                var modifier = Preferences.Shared.Hotkey.Modifier;
                Begin(handsFree: false, quietly: modifier?.IsBusyKey() == true || (modifier == ModifierKey.RightAlt && Listener.HasAltGr));
                break;
            case GestureAction.Lock: GoHandsFree(); break;
            case GestureAction.Finish: Finish(); break;
            case GestureAction.Wait: Ui.After(KeyGesture.DoubleTap, Listener.Expire); break;
            case GestureAction.TooShort:
                var wasVisible = current?.IsRevealed == true;
                Drop();
                if (wasVisible && Phase.Kind == PhaseKind.Idle) Fail(new Failure(FailureKind.TooShort));
                break;
            case GestureAction.Discard:
            case GestureAction.Cancel: Drop(); break;
        }
    }

    // ------------------------------------------------------------ start

    /// Click on the bar, or the menu.
    public void Toggle(bool fromWindow = false)
    {
        if (Phase.IsListening)
        {
            Listener.Reset();
            Finish();
        }
        else
        {
            Listener.LockFromOutside();
            Begin(handsFree: true, quietly: false);
            if (current is not null) current.IsFromWindow = fromWindow;
        }
    }

    /// Nothing was recorded, so the key means nothing any more either.
    private void Refuse(Failure failure)
    {
        Listener.Reset();
        Fail(failure);
    }

    private void Begin(bool handsFree, bool quietly)
    {
        // A key-up got lost. The sentence before is finished, not replaced.
        if (Phase.IsListening) Finish();
        var before = ShownNow();
        rest?.Dispose();
        var preferences = Preferences.Shared;
        if (NewUtterance() is not { } utterance)
        {
            Refuse(new Failure(FailureKind.NotSetUp));
            return;
        }
        if (MicrophoneAccess.IsBlocked)
        {
            Refuse(new Failure(FailureKind.MicrophoneNotAllowed));
            return;
        }

        var take = new Take(utterance, handsFree) { Before = before };
        current = take;
        open.Add(take);
        failedTake = null;
        Link = Link.Connecting;
        if (!isAtFullSpeed)
        {
            isAtFullSpeed = true;
            FullSpeed.Hold(true);
        }
        Live.Reset();

        var verbatim = preferences.Verbatim;
        var english = preferences.Language.Id.StartsWith("en", StringComparison.Ordinal);
        utterance.OnPreview = text =>
        {
            var shown = verbatim ? text : Tidy.Preview(text, english);
            Ui.Post(() =>
            {
                if (current == take && (Phase.Kind != PhaseKind.Idle || !take.IsRevealed)) Live.Show(shown);
            });
        };
        utterance.OnLink = link => Ui.Post(() => { if (current == take) Set(link); });
        utterance.OnFatal = error =>
        {
            Log.Write($"connection: {error.ForLog}");
            Ui.Post(() => { if (current == take) Set(Link.Interrupted); });
        };
        utterance.Start();
        Recorder.Start(preferences.Microphone, utterance.Append, error => Ui.Post(() => MicrophoneFailed(take, error)));

        if (quietly) Ui.After(0.2, () => { if (current == take) Reveal(take); });
        else Reveal(take);
    }

    private void MicrophoneFailed(Take take, RecorderError error)
    {
        var failure = error.Kind switch
        {
            RecorderErrorKind.NoMicrophone => new Failure(FailureKind.NoMicrophone),
            RecorderErrorKind.NotAllowed => new Failure(FailureKind.MicrophoneNotAllowed),
            _ => new Failure(FailureKind.MicrophoneFailed, error.Detail),
        };
        Log.Write($"microphone: {failure.ForLog} {(error.Detail.StartsWith("0x", StringComparison.Ordinal) ? error.Detail : "")}");
        // Once the key is up, the recording is complete anyway.
        if (current != take || !(Phase.IsListening || !take.IsRevealed)) return;
        Listener.Reset();
        if (take.Utterance.Seconds > 1)
        {
            // Unplugged in the middle of a sentence. What was said until then
            // becomes text, and after that the reason is shown.
            missed = (failure, null);
            Finish();
        }
        else
        {
            Abandon(take);
            // Otherwise the delayed reveal would show a bar without a microphone.
            take.IsRevealed = true;
            current = null;
            Fail(failure);
        }
    }

    private void Reveal(Take take)
    {
        if (take.IsRevealed) return;
        take.IsRevealed = true;
        Appearing?.Invoke();
        StartedAt = take.Date;
        Set(Phase.Listening(take.HandsFree));
        Sounds.Start();
        // After the windows have been laid out, so this is what the eye sees.
        Ui.Post(() => Log.Write($"bar shown after {(Clock.Now - take.Began) * 1_000:0} ms"));
        StopClock();
        clock = Ui.Every(0.5, () => WatchOver(take));
    }

    private void GoHandsFree()
    {
        if (current is not { } take) return;
        take.HandsFree = true;
        if (take.IsRevealed) Set(Phase.Listening(true)); else Reveal(take);
    }

    /// Ends what nobody ends: the ten-minute limit of Gemini, and a hands-free
    /// dictation somebody walked away from.
    private void WatchOver(Take take)
    {
        if (current != take || !Phase.IsListening) return;
        var now = Clock.Now;
        var level = Recorder.Meter.Level;
        if (level > 0.2) take.LastVoice = now;
        if (level > 0.38) take.Voice += 0.5;
        var tooLong = now - take.Began > GeminiLive.LongestTake;
        var forgotten = take.HandsFree && now - take.LastVoice > 120;
        // The key-up never came. Nobody is speaking on purpose any more.
        var orphaned = !take.HandsFree && !Listener.IsActive;
        if (!tooLong && !forgotten && !orphaned) return;
        Log.Write(tooLong ? "stopped at the time limit" : forgotten ? "stopped after two minutes of silence" : "stopped, the key was let go unnoticed");
        Listener.Reset();
        Finish();
    }

    // ------------------------------------------------------------ stop

    /// Nothing was meant, or it was cancelled. Leaves no trace.
    private void Drop()
    {
        if (current is not { } take || !(Phase.IsListening || !take.IsRevealed)) return;
        StopClock();
        Recorder.Cancel();
        Abandon(take);
        // The delayed reveal must not bring it back.
        take.IsRevealed = true;
        var before = take.Before;
        current = null;
        if (before?.Take is { } earlier && open.Contains(earlier))
        {
            Resume(earlier);
        }
        else if (before?.Failure is { IsHint: false } failure)
        {
            failedTake = before.Saved;
            Fail(failure, quietly: true);
        }
        else
        {
            GoOn();
        }
    }

    private void Abandon(Take take)
    {
        take.IsCancelled = true;
        take.Utterance.Cancel();
        open.Remove(take);
    }

    /// The bar shows an earlier dictation that is still on its way.
    private void Resume(Take take)
    {
        current = take;
        Live.Reset();
        Set(Phase.Finishing);
    }

    /// The cross on the bar.
    public void Cancel()
    {
        Listener.Reset();
        if (Phase.Kind == PhaseKind.Finishing && current is { } take)
        {
            current = null;
            Abandon(take);
            GoOn();
        }
        else
        {
            Drop();
        }
    }

    /// What the bar shows once the current dictation has nothing more to say.
    private void GoOn()
    {
        if (open.Count > 0)
        {
            Resume(open[open.Count - 1]);
        }
        else if (missed is { } earlier)
        {
            missed = null;
            current = null;
            failedTake = earlier.Saved;
            Fail(earlier.Failure);
        }
        else
        {
            current = null;
            Set(Phase.Idle);
            if (isAtFullSpeed) FullSpeed.Hold(false);
            isAtFullSpeed = false;
        }
    }

    private Shown? ShownNow() => Phase.Kind switch
    {
        PhaseKind.Finishing => new Shown(Take: current),
        PhaseKind.Failed => new Shown(Failure: Phase.Failure, Saved: failedTake),
        _ => null,
    };

    /// Another key was chosen, or the key was paused. What was said counts.
    public void KeyWasReconfigured()
    {
        if (!Phase.IsListening) return;
        Listener.Reset();
        Finish();
    }

    private void StopClock() { clock?.Dispose(); clock = null; }

    private void Finish()
    {
        if (current is not { } take || !(Phase.IsListening || !take.IsRevealed)) return;
        StopClock();
        take.Length = Clock.Now - take.Began;
        take.IsRevealed = true;
        take.Before = null;

        var letGo = Clock.Now;
        // Asked for right here, so that it can never stop the next recording.
        // The meter is read before the next dictation resets it.
        var closed = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        Recorder.Stop(() => closed.TrySetResult(Recorder.Meter.IsDead));
        // Away from the UI thread, which is about to draw: the last words must
        // not wait for an animation.
        var utterance = take.Utterance;
        var answer = Task.Run(async () =>
        {
            var isDead = await closed.Task.ConfigureAwait(false);
            var released = Clock.Now;
            var outcome = await utterance.Finish().ConfigureAwait(false);
            Log.Write($"{take.Length:0.0} s of speech, microphone closed {(released - letGo) * 1_000:0} ms after release, "
                + $"text {(Clock.Now - released) * 1_000:0} ms later, doubt: {outcome.Doubt?.ToString() ?? "none"}");
            return (outcome, isDead);
        });
        Set(Phase.Finishing);
        Sounds.Stop();
        line = Deliver(take, answer, line, saved: null);
    }

    // ------------------------------------------------------------ result

    /// Waits for the text, then for its turn. Never throws, or everything
    /// spoken later would wait for ever.
    private async Task Deliver(Take take, Task<(Utterance.Outcome Outcome, bool IsDead)> answer, Task previous, UnsentTake? saved)
    {
        await Task.Yield();
        Utterance.Outcome? outcome = null;
        Failure? failure = null;
        var isDead = false;
        try
        {
            (outcome, isDead) = await answer;
            if (outcome.Text.Length > 0) take.Text = outcome.Text;
        }
        catch (OperationCanceledException) { }
        catch (Exception error) { failure = await Diagnose(error); }

        await previous;
        try
        {
            if (outcome is not null) await Arrive(outcome, take, isDead, saved);
            else if (failure is not null) Keep(take, failure, saved);
            else Ended(take);
        }
        catch (Exception error)
        {
            // Something in Windows went wrong while inserting. The text is in
            // hand, so it goes where it can always be found.
            Log.Write($"inserting failed: {error.GetType().Name} 0x{error.HResult:X8}");
            if (outcome is { Text.Length: > 0 }) _ = Inserter.Copy(outcome.Text);
            Ended(take);
        }
    }

    /// The end of a take that will never have a result. The bar must not wait
    /// for one.
    private void Ended(Take take)
    {
        open.Remove(take);
        if (current != take) return;
        current = null;
        GoOn();
    }

    private async Task Arrive(Utterance.Outcome outcome, Take take, bool isDead, UnsentTake? saved)
    {
        // Cancelled while it was waiting for the one before.
        if (take.IsCancelled) return;
        var text = outcome.Text.Trim();
        if (text.Length == 0)
        {
            if (saved is not null || take.Voice >= 2)
            {
                // Somebody spoke. An empty answer is no reason to throw that away.
                Keep(take, new Failure(FailureKind.NoText), saved);
            }
            else
            {
                open.Remove(take);
                Report(new Failure(isDead ? FailureKind.MicrophoneMuted : FailureKind.NothingHeard), take, null);
            }
            return;
        }
        LastText = text;
        if (current == take) Live.Finish(text);

        var front = FrontApp.Current();
        var name = Task.Run(front.FindName);
        // In the app's own window there is no text to continue, except where
        // dictation is being tried out.
        var isAtHome = front.IsOurs && (take.IsFromWindow || !TextField.IsHere);
        InsertResult result;
        if (Preferences.Shared.AutoPaste && !isAtHome) result = await Inserter.Insert(text);
        else result = await Inserter.Copy(text) ? InsertResult.Copied : InsertResult.Failed;

        // It is only for the history. A slow disk may keep it.
        var app = await Task.WhenAny(name, Task.Delay(400)) == name && !name.IsFaulted ? await name : null;
        // Only now: if Windows shuts down in between, the text is still saved.
        open.Remove(take);
        History.Shared.Add(new Entry(take.Date, take.Length, text, Differs(outcome.Heard, text) ? outcome.Heard : null,
                                     result == InsertResult.Inserted ? app : null));
        // Not a moment sooner either: until here a recording that is sent
        // again is all there is of it on the disk. Without a history and on
        // no clipboard it still is.
        if (saved is not null && (result != InsertResult.Failed || Preferences.Shared.KeepHistory)) History.Shared.Discard(saved);
        if (result == InsertResult.Failed)
        {
            Report(new Failure(FailureKind.ClipboardBusy, text), take, null);
            return;
        }
        if (result == InsertResult.Elevated)
        {
            Report(new Failure(FailureKind.ElevatedWindow), take, null);
            return;
        }
        if (current != take) { Changed?.Invoke(); return; }
        Set(Phase.Done(new Receipt(Words.Count(text), app, result == InsertResult.Inserted)));
        RestAfter(result == InsertResult.Inserted ? 1.25 : 3.2);
    }

    private static bool Differs(string a, string b) => a.Length > 0 && !Words.Keys(a).SequenceEqual(Words.Keys(b));

    /// No text, but the recording is safe.
    private void Keep(Take take, Failure failure, UnsentTake? saved)
    {
        if (take.IsCancelled) return;
        Log.Write($"failed after {take.Length:0} s: {failure.ForLog}");
        Doubt(failure);
        var kept = saved ?? History.Shared.Keep(take.Utterance.Pcm);
        open.Remove(take);
        Report(failure, take, kept);
    }

    /// The connection was fine once, and is not any more. The form must not
    /// open with a tick then, but with another check.
    private static void Doubt(Failure failure)
    {
        if (failure.Kind is FailureKind.KeyRefused or FailureKind.RelayMissing or FailureKind.Gemini) Preferences.Shared.IsVerified = false;
    }

    /// Shows what went wrong, at once or as soon as nobody is speaking.
    private void Report(Failure failure, Take take, UnsentTake? saved)
    {
        if (current == take || !Phase.IsBusy)
        {
            if (current == take) current = null;
            failedTake = saved;
            Fail(failure);
        }
        else if (!failure.IsHint)
        {
            missed = (failure, saved);
        }
    }

    /// LiteLLM answers a WebSocket with 403 for a wrong key, for a missing
    /// extension and when its database is down. Only asking again tells.
    private static async Task<Failure> Diagnose(Exception error)
    {
        if (error is not LiveException { Error: { Kind: LiveErrorKind.Refused, Status: 401 or 403 } }
            || Preferences.Shared.Target is not Target.Server server) return FailureFrom(error);
        try
        {
            var reason = await ConnectionCheck.Reason(server.Address, server.Key);
            return reason?.Kind switch
            {
                ProblemKind.RelayMissing => new Failure(FailureKind.RelayMissing),
                ProblemKind.ServerError => new Failure(FailureKind.Server, Status: reason.Status),
                ProblemKind.NoAnswer or ProblemKind.HostNotFound => new Failure(FailureKind.Offline),
                _ => new Failure(FailureKind.KeyRefused),
            };
        }
        catch (Exception) { return FailureFrom(error); }
    }

    public static Failure FailureFrom(Exception exception)
    {
        if (exception is not LiveException { Error: var error }) return new Failure(FailureKind.Offline);
        return error.Kind switch
        {
            LiveErrorKind.Refused when error.Status is 401 or 403 => new Failure(FailureKind.KeyRefused),
            LiveErrorKind.Refused when error.Status == 404 => new Failure(FailureKind.RelayMissing),
            LiveErrorKind.Refused => new Failure(FailureKind.Server, Status: error.Status),
            LiveErrorKind.Rejected when error.Code == LiveError.Quota => new Failure(FailureKind.Quota),
            LiveErrorKind.Rejected when error.Code == LiveError.GoogleAway => new Failure(FailureKind.GoogleAway),
            LiveErrorKind.Rejected => new Failure(FailureKind.Gemini, error.Message),
            _ => new Failure(FailureKind.Offline),
        };
    }

    // ------------------------------------------------------------ again

    /// "Try again" on the bar.
    public void Retry()
    {
        if (Phase.IsBusy) return;
        if (failedTake is not { } saved || Load(saved) is not { } utterance) { Dismiss(); return; }
        rest?.Dispose();
        var take = new Take(utterance, handsFree: false) { Length = saved.Duration, IsRevealed = true, IsFromDisk = true };
        current = take;
        open.Add(take);
        failedTake = null;
        Link = Link.Connecting;
        Live.Reset();
        utterance.OnPreview = text =>
        {
            var shown = Tidy.Preview(text);
            Ui.Post(() => { if (current == take) Live.Show(shown); });
        };
        Set(Phase.Finishing);
        line = Deliver(take, Task.Run(async () => (await utterance.Finish().ConfigureAwait(false), false)), line, saved);
    }

    /// "Try again" on the history page. The text goes to the clipboard,
    /// because there is no cursor to put it at. Null: it worked.
    public async Task<Failure?> Resend(UnsentTake saved)
    {
        if (resending.Contains(saved.Id) || Load(saved) is not { } utterance) return new Failure(FailureKind.NotSetUp);
        resending.Add(saved.Id);
        Changed?.Invoke();
        try
        {
            var outcome = await utterance.Finish();
            if (outcome.Text.Length == 0) return new Failure(FailureKind.NoText);
            LastText = outcome.Text;
            // Without a history the recording is all there is, so it stays
            // until the text is somewhere.
            if (!await Inserter.Copy(outcome.Text) && !Preferences.Shared.KeepHistory) return new Failure(FailureKind.ClipboardBusy);
            History.Shared.Discard(saved);
            History.Shared.Add(new Entry(saved.Date, saved.Duration, outcome.Text,
                                         Differs(outcome.Heard, outcome.Text) ? outcome.Heard : null));
            return null;
        }
        catch (Exception error)
        {
            var failure = await Diagnose(error);
            Doubt(failure);
            return failure;
        }
        finally
        {
            resending.Remove(saved.Id);
            Changed?.Invoke();
        }
    }

    /// "Copy" on the bar: the text that did not get to the clipboard before.
    public async void Copy(string text)
    {
        var isCopied = await Inserter.Copy(text);
        // Somebody speaks again, or something else has to be told.
        if (Phase.Kind != PhaseKind.Idle) return;
        if (!isCopied) { Fail(new Failure(FailureKind.ClipboardBusy, text)); return; }
        Set(Phase.Done(new Receipt(Words.Count(text), null, Inserted: false)));
        RestAfter(3.2);
    }

    public bool IsResending(UnsentTake take) => resending.Contains(take.Id);

    /// A saved recording, ready to be sent. Null if the file is gone or there
    /// is nowhere to send it.
    private static Utterance? Load(UnsentTake saved)
    {
        try
        {
            var pcm = File.ReadAllBytes(saved.Path);
            if (NewUtterance() is not { } utterance) return null;
            utterance.Append(pcm);
            return utterance;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    private static Utterance? NewUtterance()
    {
        var preferences = Preferences.Shared;
        if (preferences.Target is not { } target) return null;
        return new Utterance(new Utterance.Settings(
            target, preferences.Verbatim ? GeminiMode.Verbatim : GeminiMode.Smart,
            preferences.Language.Id.Length == 0 ? Array.Empty<string>() : new[] { preferences.Language.Id },
            preferences.Vocabulary));
    }

    // ------------------------------------------------------------ endings

    private void Fail(Failure failure, bool quietly = false)
    {
        StopClock();
        Appearing?.Invoke();
        if (!failure.IsHint && !quietly) Sounds.Failure();
        Set(Phase.Failed(failure));
        rest?.Dispose();
        // Something with a button stays longer than something to read. Who has
        // it read aloud decides for themselves when it goes.
        if (!failure.IsHint && IsReadAloud) return;
        RestAfter(failure.IsHint ? 2.4 : 9);
    }

    private static bool IsReadAloud =>
        Win32.SystemParametersInfoW(Win32.SPI_GETSCREENREADER, 0, out var isOn, 0) && isOn;

    /// The bar goes back to sleep.
    public void Dismiss()
    {
        rest?.Dispose();
        if (Phase.IsBusy) return;
        current = null;
        GoOn();
    }

    private void RestAfter(double seconds)
    {
        rest?.Dispose();
        rest = Ui.After(seconds, Dismiss);
    }

    /// The pointer is on the message: somebody is reading it.
    public void HoldMessage(bool hold)
    {
        if (Phase.Kind != PhaseKind.Failed) return;
        if (hold) rest?.Dispose(); else RestAfter(4);
    }

    private void Set(Phase phase)
    {
        if (Phase == phase) return;
        Phase = phase;
        Changed?.Invoke();
    }

    private void Set(Link link)
    {
        if (Link == link) return;
        Link = link;
        Changed?.Invoke();
    }

    /// Freezes a moment for the screenshots.
    public void Pose(Phase phase, string text = "", string? final = null, Link link = Link.Live, double seconds = 7)
    {
        if (!Demo.IsOn) return;
        Live.Reset();
        if (text.Length > 0) Live.Show(text);
        if (final is not null) Live.Finish(final);
        StartedAt = DateTime.UtcNow.AddSeconds(-seconds);
        Link = link;
        Phase = phase;
        Changed?.Invoke();
    }
}
