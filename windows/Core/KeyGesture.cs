namespace OpenWhisper;

// What the push-to-talk key means, separated from the keyboard itself.
//
//   hold, speak, let go           one dictation
//   tap twice                     hands-free, until the next tap
//   Escape                        throw it away
//   key + another key             it was a shortcut, not a dictation
//
// Time is passed in, so all of it can be tested without waiting.

internal enum GestureAction
{
    None,
    /// Open the microphone.
    Start,
    /// Keep going without the key.
    Lock,
    /// Done speaking, insert the text.
    Finish,
    /// Short tap. Wait `DoubleTap` seconds, then call `Expire`.
    Wait,
    /// A single tap, too short to be speech.
    TooShort,
    /// It was a shortcut. Close quietly.
    Discard,
    /// Cancelled on purpose.
    Cancel,
}

internal sealed class KeyGesture
{
    private enum State
    {
        Idle,
        Holding,
        Tapped,
        Locked,
        /// The key is still down after finishing.
        Ending,
    }

    /// Shorter than this is a tap, not a word.
    public const double Tap = 0.28;
    public const double DoubleTap = 0.32;
    /// After this long, another key no longer means "shortcut".
    public const double ShortcutWindow = 1.0;

    private State state = State.Idle;
    /// When the current state began. Only for Holding and Tapped.
    private double since;

    public bool IsActive => state is not (State.Idle or State.Ending);

    public GestureAction Down(double now)
    {
        switch (state)
        {
            case State.Idle:
                state = State.Holding;
                since = now;
                return GestureAction.Start;
            case State.Tapped:
                state = State.Locked;
                return GestureAction.Lock;
            case State.Locked:
                state = State.Ending;
                return GestureAction.Finish;
            default:
                return GestureAction.None;
        }
    }

    public GestureAction Up(double now)
    {
        switch (state)
        {
            case State.Holding when now - since < Tap:
                state = State.Tapped;
                since = now;
                return GestureAction.Wait;
            case State.Holding:
                state = State.Idle;
                return GestureAction.Finish;
            case State.Ending:
                state = State.Idle;
                return GestureAction.None;
            default:
                return GestureAction.None;
        }
    }

    /// No second tap came.
    public GestureAction Expire(double now)
    {
        if (state != State.Tapped || now - since < DoubleTap * 0.9) return GestureAction.None;
        state = State.Idle;
        return GestureAction.TooShort;
    }

    public GestureAction OtherKey(double now)
    {
        switch (state)
        {
            case State.Holding when now - since < ShortcutWindow:
                state = State.Ending;
                return GestureAction.Discard;
            case State.Tapped:
                state = State.Idle;
                return GestureAction.Discard;
            default:
                return GestureAction.None;
        }
    }

    public GestureAction Escape()
    {
        switch (state)
        {
            case State.Holding:
                state = State.Ending;
                return GestureAction.Cancel;
            case State.Tapped:
            case State.Locked:
                state = State.Idle;
                return GestureAction.Cancel;
            default:
                return GestureAction.None;
        }
    }

    /// Hands-free started with the mouse. The key can still end it.
    public void LockFromOutside() => state = State.Locked;

    /// The dictation ended for another reason: a click, the time limit, an
    /// error. `keyDown` keeps a held key from starting the next one.
    public void Reset(bool keyDown) => state = keyDown ? State.Ending : State.Idle;
}
