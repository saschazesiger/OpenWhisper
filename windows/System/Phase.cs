namespace OpenWhisper;

// What a dictation can be, and what can go wrong with it.

internal enum PhaseKind { Idle, Listening, Finishing, Done, Failed }

internal sealed record Phase(PhaseKind Kind)
{
    /// Listening goes on without the key.
    public bool HandsFree { get; init; }
    public Receipt? Receipt { get; init; }
    public Failure? Failure { get; init; }

    public bool IsListening => Kind == PhaseKind.Listening;
    public bool IsBusy => Kind is PhaseKind.Listening or PhaseKind.Finishing;

    public static readonly Phase Idle = new(PhaseKind.Idle);
    public static readonly Phase Finishing = new(PhaseKind.Finishing);
    public static Phase Listening(bool handsFree) => new(PhaseKind.Listening) { HandsFree = handsFree };
    public static Phase Done(Receipt receipt) => new(PhaseKind.Done) { Receipt = receipt };
    public static Phase Failed(Failure failure) => new(PhaseKind.Failed) { Failure = failure };
}

/// Inserted false: the text waits on the clipboard.
internal sealed record Receipt(int Words, string? App, bool Inserted);

internal enum FailureKind
{
    NotSetUp,
    MicrophoneNotAllowed,
    NoMicrophone,
    MicrophoneFailed,
    MicrophoneMuted,
    NothingHeard,
    TooShort,
    KeyRefused,
    RelayMissing,
    Offline,
    Gemini,
    /// LiteLLM answers, but Google does not. Or Google itself is down.
    GoogleAway,
    Quota,
    Server,
    /// There was speech, and no text came back.
    NoText,
    /// The app in front runs as administrator and takes no keys from this
    /// one. The text is on the clipboard.
    ElevatedWindow,
    /// Another app would not let go of the clipboard. Detail is the text that
    /// did not get there.
    ClipboardBusy,
}

internal sealed record Failure(FailureKind Kind, string? Detail = null, int? Status = null)
{
    /// Nothing went wrong. A few words on the bar are enough.
    public bool IsHint => Kind is FailureKind.NothingHeard or FailureKind.TooShort;

    /// Worth sending again without saying it again.
    public bool CanRetry => Kind is FailureKind.KeyRefused or FailureKind.RelayMissing or FailureKind.Offline
        or FailureKind.Gemini or FailureKind.GoogleAway or FailureKind.Quota or FailureKind.Server or FailureKind.NoText;

    /// Without the detail: what Google says may hold anything.
    public string ForLog => Status is { } status ? $"{Kind} {status}" : Kind.ToString();
}
