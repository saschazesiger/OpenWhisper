using System;

namespace OpenWhisper;

internal enum LiveErrorKind
{
    /// LiteLLM refused the key, or does not know the route.
    Refused,
    /// The relay or Gemini said no, with a reason.
    Rejected,
    /// No connection: wrong address, server down, no network.
    Unreachable,
    /// Connected, then cut off.
    Dropped,
    /// Connected, but no answer.
    Timeout,
}

/// Status is set for Refused, Code for Rejected, Message where there is one.
internal sealed record LiveError(LiveErrorKind Kind, int Status = 0, string Code = "", string Message = "")
{
    /// Google's free quota is used up, for this minute or for today.
    public const string Quota = "gemini_quota";
    /// Google does not want this key, or not for this.
    public const string RefusedByGoogle = "gemini_refused";
    /// Google does not answer, or has a problem of its own.
    public const string GoogleAway = "gemini_unreachable";

    public static LiveError Refused(int status) => new(LiveErrorKind.Refused, Status: status);
    public static LiveError Rejected(string code, string message) => new(LiveErrorKind.Rejected, Code: code, Message: message);
    public static LiveError Unreachable(string message) => new(LiveErrorKind.Unreachable, Message: message);
    public static LiveError Dropped(string message) => new(LiveErrorKind.Dropped, Message: message);
    public static readonly LiveError Timeout = new(LiveErrorKind.Timeout);

    /// For the log. The system's own words name the server, and the server's
    /// words may hold anything, so neither is written down.
    public string ForLog => Kind switch
    {
        LiveErrorKind.Refused => FormattableString.Invariant($"refused, status {Status}"),
        LiveErrorKind.Rejected => "rejected, " + Code,
        LiveErrorKind.Unreachable => "unreachable",
        LiveErrorKind.Dropped => "dropped",
        _ => "no answer",
    };

    /// Trying again helps against bad networks, not against a wrong key.
    public bool IsWorthRetrying => Kind switch
    {
        LiveErrorKind.Refused => Status >= 500 || Status == 429,
        LiveErrorKind.Rejected => Code is GoogleAway or Quota,
        _ => true,
    };

    public override string ToString() => ForLog;
}

internal sealed class LiveException : Exception
{
    public LiveException(LiveError error) : base(error.ForLog) => Error = error;

    public LiveError Error { get; }
}
