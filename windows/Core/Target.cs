using System;
using System.Linq;

namespace OpenWhisper;

/// Where a dictation goes: straight to Google with the user's own key, or to a
/// LiteLLM server that keeps that key to itself. The messages are the same
/// either way. What differs is the address, the header and how a refusal
/// looks, and all of that is here.
internal abstract record Target
{
    private Target() { }

    internal sealed record Google(string Key) : Target;

    /// The key is one of LiteLLM.
    internal sealed record Server(ServerAddress Address, string Key) : Target;

    private const string GoogleBase = "wss://generativelanguage.googleapis.com";
    private const string GooglePath = "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent";
    /// Where the relay answers on the server. See litellm/openwhisper_live.py.
    private const string ServerPath = "/gemini/openwhisper/live?model=" + GeminiLive.Model;

    /// The address of the WebSocket.
    public Uri Url
    {
        get
        {
            if (this is Server server) return server.Address.WebSocketUrl(ServerPath);
            // The tests put a stand-in here.
            var other = Environment.GetEnvironmentVariable("OPENWHISPER_GEMINI_BASE");
            return new Uri((string.IsNullOrEmpty(other) ? GoogleBase : other!.TrimEnd('/')) + GooglePath);
        }
    }

    /// The header that carries the key. Never the address: addresses end up in
    /// the logs of proxies.
    public (string Name, string Value) Header =>
        this is Google ? ("x-goog-api-key", Secret) : ("Authorization", "Bearer " + Secret);

    /// False if the key holds something no key ever does, such as a line break
    /// or an umlaut. A header cannot carry that.
    public bool IsKeyUsable => IsUsable(Secret);

    public static bool IsUsable(string key) => key.Length > 0 && key.All(c => c is > ' ' and < '\u007F');

    private string Secret => this switch
    {
        Google google => google.Key,
        Server server => server.Key,
        _ => "",
    };

    /// Records print what is in them. This one holds a key and an address,
    /// and neither may ever reach a log.
    public sealed override string ToString() => this is Google ? "Google" : "Server";

    // ------------------------------------------------------------ refusals

    // For Google the same mapping as in litellm/openwhisper_live.py, so that
    // the rest of the app does not care which way a dictation went.

    /// The connection was answered with an HTTP status instead of a WebSocket.
    public LiveError Refusal(int status)
    {
        // From a proxy on the way, which wants a name and a password. Nobody
        // behind it has seen the key.
        if (status == 407) return LiveError.Unreachable("The proxy wants a sign-in (HTTP 407).");
        if (this is not Google) return LiveError.Refused(status);
        var code = status == 429 ? LiveError.Quota
            : status is >= 400 and < 500 ? LiveError.RefusedByGoogle : LiveError.GoogleAway;
        return LiveError.Rejected(code, FormattableString.Invariant($"Google answered HTTP {status}."));
    }

    /// The connection was closed with this code. Null when that says nothing
    /// about the reason: a normal end, or no close frame at all.
    public LiveError? Closing(int code, string reason)
    {
        var isRefusal = code is 1003 or 1007 or 1008;
        if (this is not Google)
        {
            if (!isRefusal) return null;
            return LiveError.Rejected(LiveError.RefusedByGoogle,
                reason.Length == 0 ? FormattableString.Invariant($"Close code {code}") : reason);
        }
        if (code is <= 1001 or 1005 or 1006 or 1015) return null;
        return LiveError.Rejected(
            IsAboutQuota(reason) ? LiveError.Quota : isRefusal ? LiveError.RefusedByGoogle : LiveError.GoogleAway,
            reason.Length == 0 ? FormattableString.Invariant($"Google closed the session with code {code}.") : Redacted(reason));
    }

    /// An error that arrived as a message. The relay already uses this app's
    /// codes, Google has its own.
    public LiveError Failure(string code, string message)
    {
        if (this is not Google) return LiveError.Rejected(code, message);
        var isAway = code.StartsWith("5", StringComparison.Ordinal)
            || code is "UNAVAILABLE" or "INTERNAL" or "DEADLINE_EXCEEDED" or "UNKNOWN";
        return LiveError.Rejected(
            code == "429" || IsAboutQuota(code) || IsAboutQuota(message) ? LiveError.Quota
                : isAway ? LiveError.GoogleAway : LiveError.RefusedByGoogle,
            Redacted(message));
    }

    /// Google quotes the key in some refusals.
    public string Redacted(string text) => Secret.Length == 0 ? text : text.Replace(Secret, "***");

    private static bool IsAboutQuota(string text) =>
        text.IndexOf("quota", StringComparison.OrdinalIgnoreCase) >= 0
        || text.IndexOf("resource_exhausted", StringComparison.OrdinalIgnoreCase) >= 0;
}
