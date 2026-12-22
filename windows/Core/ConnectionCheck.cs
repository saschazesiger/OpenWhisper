using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Runtime.CompilerServices;
using System.Security.Authentication;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenWhisper;

// Tests the whole way from this computer to Gemini.
//
// With a key from Google that is one step: open a session and see. With a
// LiteLLM server in between, "it does not work" has five different causes
// with five different cures. The check walks along the way and stops at the
// first step that fails, so the form can say what to do about exactly that one.

internal enum ConnectionStep { Server, Key, Relay, Gemini, Live }

internal enum ProblemKind
{
    BadAddress,
    /// No answer. Detail is what the system said.
    NoAnswer,
    HostNotFound,
    Certificate,
    /// The address says https, the port speaks http.
    NotEncrypted,
    /// The server sends us elsewhere, and not just from http to https. Detail
    /// is where to.
    Redirected,
    /// Something answers, but it is not LiteLLM. With Status.
    NotLiteLLM,
    /// Wrong, expired, over budget, or not allowed to use the model. Detail is
    /// what LiteLLM said.
    KeyRefused,
    RelayMissing,
    RelayOutdated,
    GeminiKeyMissing,
    /// Detail is what Google said.
    GeminiKeyRefused,
    GeminiUnreachable,
    GeminiQuota,
    /// Plain requests pass, the WebSocket does not: a reverse proxy. With
    /// Status, if there was one.
    NoWebSocket,
    LiveFailed,
    /// With Status.
    ServerError,
}

internal sealed record ConnectionProblem(ProblemKind Kind, string? Detail = null, int? Status = null)
{
    public ConnectionStep Step => Kind switch
    {
        ProblemKind.KeyRefused => ConnectionStep.Key,
        ProblemKind.RelayMissing or ProblemKind.RelayOutdated => ConnectionStep.Relay,
        ProblemKind.GeminiKeyMissing or ProblemKind.GeminiKeyRefused
            or ProblemKind.GeminiUnreachable or ProblemKind.GeminiQuota => ConnectionStep.Gemini,
        ProblemKind.NoWebSocket or ProblemKind.LiveFailed => ConnectionStep.Live,
        _ => ConnectionStep.Server,
    };

    /// Says something about the network right now and nothing about the
    /// connection: it works again as soon as the other side is back.
    public bool IsPassing => Kind is ProblemKind.NoAnswer or ProblemKind.HostNotFound
        or ProblemKind.GeminiUnreachable or ProblemKind.ServerError;

    /// Without Detail, which may name the server.
    public override string ToString() => Kind + (Status is { } status ? FormattableString.Invariant($" {status}") : "");
}

internal static class ConnectionCheck
{
    private const string HealthPath = "/gemini/openwhisper/health";
    private const string LivePath = "/gemini/openwhisper/live";
    /// The version of litellm/openwhisper_live.py this app needs.
    private const int RelayVersion = 1;

    /// The settings of the network belong to the whole app, and they only hold
    /// for servers that have not been spoken to yet.
    static ConnectionCheck() => RuntimeHelpers.RunClassConstructor(typeof(LiveSession).TypeHandle);

    /// `reached` is called on the way, on any thread, once for every step
    /// that is fine. To Google there is only the last one.
    public static async Task<(ConnectionProblem? Problem, int Milliseconds, ServerAddress? Server)> Run(
        Target target, Action<ConnectionStep>? reached = null)
    {
        var server = (target as Target.Server)?.Address;
        try
        {
            if (target is Target.Server(var typed, var key))
            {
                // A server that insists on https is asked that way from then on.
                server = await FindLiteLLM(typed).ConfigureAwait(false);
                reached?.Invoke(ConnectionStep.Server);
                await CheckRelay(server, key, reached).ConfigureAwait(false);
                target = new Target.Server(server, key);
            }
            var time = await CheckLive(target).ConfigureAwait(false);
            if (server is not null) reached?.Invoke(ConnectionStep.Gemini);
            reached?.Invoke(ConnectionStep.Live);
            return (null, time, server);
        }
        catch (ProblemException error) { return (error.Problem, 0, server); }
        catch (Exception error)
        {
            return (new ConnectionProblem(ProblemKind.LiveFailed, target.Redacted(error.GetBaseException().Message)), 0, server);
        }
    }

    /// The same for a server, as its address was typed.
    public static Task<(ConnectionProblem? Problem, int Milliseconds, ServerAddress? Server)> Run(
        string address, string key, Action<ConnectionStep>? reached = null) =>
        ServerAddress.Parse(address) is { } server
            ? Run(new Target.Server(server, key), reached)
            : Task.FromResult<(ConnectionProblem?, int, ServerAddress?)>((new ConnectionProblem(ProblemKind.BadAddress), 0, null));

    /// A dictation was refused. Why? Null: right now nothing is wrong.
    public static async Task<ConnectionProblem?> Reason(ServerAddress server, string key)
    {
        try
        {
            await CheckRelay(await FindLiteLLM(server).ConfigureAwait(false), key, null).ConfigureAwait(false);
            return null;
        }
        catch (ProblemException error) { return error.Problem; }
    }

    private sealed class ProblemException : Exception
    {
        public ProblemException(ProblemKind kind, string? detail = null, int? status = null)
            : this(new ConnectionProblem(kind, detail, status)) { }
        public ProblemException(ConnectionProblem problem) => Problem = problem;

        public ConnectionProblem Problem { get; }
    }

    // ------------------------------------------------------------ over HTTP

    /// Asks without the key, so a wrong address never gets to see it.
    private static async Task<ServerAddress> FindLiteLLM(ServerAddress server)
    {
        const string path = "/health/liveliness";
        var (status, body, location) = await Get(server.Url(path), null).ConfigureAwait(false);
        if (status is >= 300 and < 400)
        {
            if (!server.IsEncrypted && Uri.TryCreate(server.Url(path), location ?? "", out var target)
                && target.Scheme == "https" && ServerAddress.Parse(target.AbsoluteUri) is { } secure
                && string.Equals(secure.Host, server.Host, StringComparison.OrdinalIgnoreCase)
                && secure.Text.EndsWith(path, StringComparison.Ordinal)
                && ServerAddress.Parse(secure.Text.Substring(0, secure.Text.Length - path.Length)) is { } clean)
                return await FindLiteLLM(clean).ConfigureAwait(false);
            throw new ProblemException(ProblemKind.Redirected, Shortened(location ?? "?", 200));
        }
        if (status >= 500) throw new ProblemException(ProblemKind.ServerError, status: status);
        // Many a web page answers 200 to everything. LiteLLM says a sentence.
        if (status != 200 || Shortened(body, 200).IndexOf("alive", StringComparison.OrdinalIgnoreCase) < 0)
            throw new ProblemException(ProblemKind.NotLiteLLM, status: status);
        return server;
    }

    private static async Task CheckRelay(ServerAddress server, string key, Action<ConnectionStep>? reached)
    {
        if (!Target.IsUsable(key)) throw new ProblemException(ProblemKind.KeyRefused, "");
        var (status, body, _) = await Get(server.Url(HealthPath), key).ConfigureAwait(false);
        var answer = Map(body);

        if (status == 200 && Value(answer, "service") is "openwhisper-live")
        {
            reached?.Invoke(ConnectionStep.Key);
            if (Value(answer, "version") is not >= (double)RelayVersion) throw new ProblemException(ProblemKind.RelayOutdated);
            reached?.Invoke(ConnectionStep.Relay);
            if (Value(answer, "gemini_key") is not true) throw new ProblemException(ProblemKind.GeminiKeyMissing);
            return;
        }

        // Without the extension LiteLLM's own /gemini route answers, and that
        // refuses every key. So ask the extension something that needs no
        // key: if it is there, the refusal was about the key.
        var (installed, _, _) = await Get(server.Url(LivePath), null).ConfigureAwait(false);
        if (installed == 426)
        {
            // The database with the keys is down. The key may be fine.
            if (status >= 500) throw new ProblemException(ProblemKind.ServerError, status: status);
            throw new ProblemException(ProblemKind.KeyRefused, MessageIn(answer));
        }
        // It is not there. Say so only if the key itself is fine, because the
        // key comes first.
        var (models, said, _) = await Get(server.Url("/v1/models"), key).ConfigureAwait(false);
        var refusal = Map(said);
        if (models is 400 or 401 or 403 && !IsAboutRoute(refusal)) throw new ProblemException(ProblemKind.KeyRefused, MessageIn(refusal));
        // Without its database LiteLLM can not say anything about the key.
        if (models >= 500) throw new ProblemException(ProblemKind.ServerError, status: models);
        reached?.Invoke(ConnectionStep.Key);
        throw new ProblemException(ProblemKind.RelayMissing);
    }

    /// A key made for dictation only may not list the models. LiteLLM then
    /// complains about the address and not about the key.
    private static bool IsAboutRoute(Dictionary<string, object?>? answer)
    {
        var text = MessageIn(answer).ToLowerInvariant();
        return text.Contains("route") && text.Contains("allowed");
    }

    /// LiteLLM's own words, such as "Budget has been exceeded".
    private static string MessageIn(Dictionary<string, object?>? answer)
    {
        var text = Value(Value(answer, "error") as Dictionary<string, object?>, "message") as string
            ?? Value(answer, "detail") as string ?? "";
        return Shortened(text.Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "", 240);
    }

    private static object? Value(Dictionary<string, object?>? map, string key) =>
        map is not null && map.TryGetValue(key, out var value) ? value : null;

    private static Dictionary<string, object?>? Map(string json)
    {
        try { return Json.Parse(json) as Dictionary<string, object?>; }
        catch (FormatException) { return null; }
    }

    private static string Shortened(string text, int length) => Characters.Prefix(text, length);

    /// A redirect would take the key along to an address nobody has entered,
    /// or carry it unencrypted. So none is followed; the check reports them.
    private static readonly HttpClient Network = new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
    {
        Timeout = TimeSpan.FromSeconds(10),
        MaxResponseContentBufferSize = 4 * 1_024 * 1_024,
    };

    private static async Task<(int Status, string Body, string? Location)> Get(Uri url, string? key)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, url);
        request.Headers.TryAddWithoutValidation("Cache-Control", "no-cache");
        if (key is not null) request.Headers.TryAddWithoutValidation("Authorization", "Bearer " + key);
        try
        {
            using var response = await Network.SendAsync(request).ConfigureAwait(false);
            // Not from the server, but from a proxy in front of it.
            if ((int)response.StatusCode == 407) throw new ProblemException(ProblemKind.NoAnswer, "HTTP 407");
            var body = await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
            var location = response.Headers.TryGetValues("Location", out var all) ? all.FirstOrDefault() : null;
            return ((int)response.StatusCode, Encoding.UTF8.GetString(body), location);
        }
        catch (Exception error) when (error is not ProblemException) { throw new ProblemException(Describe(error)); }
    }

    /// Both generations of .NET wrap the cause several times over, each in
    /// its own way, so this looks at all of them.
    private static ConnectionProblem Describe(Exception error)
    {
        for (Exception? cause = error; cause is not null; cause = cause.InnerException)
        {
            switch (cause)
            {
                case SocketException { SocketErrorCode: SocketError.HostNotFound or SocketError.NoData or SocketError.TryAgain }:
                case WebException { Status: WebExceptionStatus.NameResolutionFailure }:
                    return new ConnectionProblem(ProblemKind.HostNotFound);
                case WebException { Status: WebExceptionStatus.TrustFailure }:
                    return new ConnectionProblem(ProblemKind.Certificate);
                case WebException { Status: WebExceptionStatus.SecureChannelFailure }:
                // The port did not answer in TLS. A connection that broke off
                // instead has a SocketException inside.
                case WebException { Status: WebExceptionStatus.SendFailure, InnerException: IOException { InnerException: null } }:
                    return new ConnectionProblem(ProblemKind.NotEncrypted);
#if NET
                case AuthenticationException when !cause.Message.Contains("certificate", StringComparison.OrdinalIgnoreCase):
                    return new ConnectionProblem(ProblemKind.NotEncrypted);
#endif
                case AuthenticationException:
                    return new ConnectionProblem(ProblemKind.Certificate);
                case OperationCanceledException:
                    return new ConnectionProblem(ProblemKind.NoAnswer, "");
            }
        }
        return new ConnectionProblem(ProblemKind.NoAnswer, error.GetBaseException().Message);
    }

    // ------------------------------------------------------------ live

    /// Opens a real session and waits until Gemini is ready to listen.
    /// Returns how long that took, in milliseconds.
    private static async Task<int> CheckLive(Target target)
    {
        // Gemini checks its key only after it has accepted the connection, so
        // a refusal may follow a moment later.
        const double grace = 0.35;
        var queue = new SerialQueue();
        var watch = Stopwatch.StartNew();
        var result = new TaskCompletionSource<LiveError?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var ready = 0L;
        LiveSession? session = null;
        queue.Post(() =>
        {
            session = new LiveSession(target, GeminiLive.Setup(GeminiMode.Smart, Array.Empty<string>(), Array.Empty<string>()), queue, item =>
            {
                if (item.Kind == LiveEventKind.Closed) result.TrySetResult(item.Error);
                if (item.Kind != LiveEventKind.Ready) return;
                ready = watch.ElapsedMilliseconds;
                queue.After(grace, () => result.TrySetResult(null));
            });
            session.Open();
        });
        var failure = await result.Task.ConfigureAwait(false);
        queue.Post(() => session?.Close());
        if (failure is not null) throw new ProblemException(ProblemFrom(failure, target));
        return (int)Math.Max(1, Interlocked.Read(ref ready));
    }

    private static ConnectionProblem ProblemFrom(LiveError error, Target target)
    {
        switch (error.Kind)
        {
            // The key was fine a moment ago, so this is about the model.
            case LiveErrorKind.Refused when error.Status is 401 or 403:
                return new ConnectionProblem(ProblemKind.KeyRefused, "");
            case LiveErrorKind.Refused:
                return new ConnectionProblem(ProblemKind.NoWebSocket, Status: error.Status);
            case LiveErrorKind.Rejected:
                return error.Code switch
                {
                    "gemini_key_missing" => new ConnectionProblem(ProblemKind.GeminiKeyMissing),
                    LiveError.Quota => new ConnectionProblem(ProblemKind.GeminiQuota),
                    LiveError.GoogleAway => new ConnectionProblem(ProblemKind.GeminiUnreachable, error.Message),
                    LiveError.RefusedByGoogle => new ConnectionProblem(ProblemKind.GeminiKeyRefused, error.Message),
                    _ => new ConnectionProblem(ProblemKind.LiveFailed, error.Message),
                };
            case LiveErrorKind.Dropped:
                return new ConnectionProblem(ProblemKind.LiveFailed, error.Message);
            default:
                // To Google nothing came before this, so it is the network.
                return target is Target.Google
                    ? new ConnectionProblem(ProblemKind.NoAnswer, error.Message)
                    : new ConnectionProblem(ProblemKind.NoWebSocket);
        }
    }
}
