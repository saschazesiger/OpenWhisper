using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenWhisper;

internal static partial class CoreTests
{
    // ------------------------------------------------------------ servers that say no

    /// Answers every connection with the same bytes. Enough of a server to
    /// see how both generations of .NET report a refusal.
    private sealed class Stub : IDisposable
    {
        private readonly TcpListener listener = new(IPAddress.Loopback, 0);
        private readonly Func<string, byte[]> answer;
        private readonly List<string> requests = new();

        public Stub(Func<string, byte[]> answer)
        {
            this.answer = answer;
            listener.Start();
            Task.Run(Serve);
        }

        public Stub(string status, string headers = "") : this(_ => Encoding.ASCII.GetBytes(
            $"HTTP/1.1 {status}\r\n{headers}Content-Length: 0\r\nConnection: close\r\n\r\n")) { }

        public int Port => ((IPEndPoint)listener.LocalEndpoint).Port;
        public string[] Requests { get { lock (requests) return requests.ToArray(); } }

        /// Opens the WebSocket and closes it at once with this code and reason.
        public static Stub Closing(int code, string reason) => new(request =>
        {
            var key = request.Split('\n').First(line => line.StartsWith("Sec-WebSocket-Key:", StringComparison.OrdinalIgnoreCase)).Substring(18).Trim();
            using var sha = SHA1.Create();
            var accept = Convert.ToBase64String(sha.ComputeHash(Encoding.ASCII.GetBytes(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")));
            var hello = Encoding.ASCII.GetBytes($"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n");
            if (code == 0) return hello;
            var words = Encoding.UTF8.GetBytes(reason);
            return hello.Concat(new[] { (byte)0x88, (byte)(words.Length + 2), (byte)(code >> 8), (byte)code }).Concat(words).ToArray();
        });

        private async Task Serve()
        {
            try
            {
                while (true)
                {
                    using var client = await listener.AcceptTcpClientAsync();
                    var stream = client.GetStream();
                    var text = new StringBuilder();
                    var buffer = new byte[4_096];
                    while (!text.ToString().Contains("\r\n\r\n"))
                    {
                        var count = await stream.ReadAsync(buffer, 0, buffer.Length);
                        if (count == 0) break;
                        text.Append(Encoding.ASCII.GetString(buffer, 0, count));
                        if (buffer[0] == 0x16) break;      // somebody speaks TLS
                    }
                    lock (requests) requests.Add(text.ToString());
                    var bytes = buffer[0] == 0x16 ? Encoding.ASCII.GetBytes("HTTP/1.1 400 Bad Request\r\n\r\n") : answer(text.ToString());
                    await stream.WriteAsync(bytes, 0, bytes.Length);
                    // Everything has to arrive before the connection goes.
                    await Task.Delay(150);
                }
            }
            catch (Exception error) when (error is IOException or SocketException or ObjectDisposedException or InvalidOperationException) { }
        }

        public void Dispose() => listener.Stop();
    }

    /// One session until it closes.
    private static async Task<LiveError?> Closed(Target target)
    {
        var queue = new SerialQueue();
        var result = new TaskCompletionSource<LiveError?>(TaskCreationOptions.RunContinuationsAsynchronously);
        queue.Post(() => new LiveSession(target, GeminiLive.Setup(GeminiMode.Smart, Array.Empty<string>(), Array.Empty<string>()), queue, item =>
        {
            if (item.Kind == LiveEventKind.Closed) result.TrySetResult(item.Error);
        }).Open());
        return await Task.WhenAny(result.Task, Task.Delay(9_000)) == result.Task ? result.Task.Result : null;
    }

    private static async Task Refusals()
    {
        Section("Servers that say no");
        var before = Environment.GetEnvironmentVariable("OPENWHISPER_GEMINI_BASE");
        const string secret = "AIzaSecret";

        async Task Google(Stub stub, string code, string description, string? words = null)
        {
            Environment.SetEnvironmentVariable("OPENWHISPER_GEMINI_BASE", $"ws://127.0.0.1:{stub.Port}/");
            var error = await Closed(new Target.Google(secret));
            Check(error is { Kind: LiveErrorKind.Rejected } && error.Code == code && (words is null || error.Message == words), description, $"{error}: {error?.Message}");
            stub.Dispose();
        }

        try
        {
            using var strict = new Stub("403 Forbidden");
            await Google(strict, LiveError.RefusedByGoogle, "Google refuses the key", "Google answered HTTP 403.");
            var request = strict.Requests.FirstOrDefault() ?? "";
            Check(request.IndexOf("x-goog-api-key: " + secret, StringComparison.OrdinalIgnoreCase) > 0 && request.Split('\n')[0].Contains("BidiGenerateContent")
                && !request.Split('\n')[0].Contains(secret), "asked at the right place, with the key in the header");
            await Google(new Stub("429 Too Many Requests"), LiveError.Quota, "the quota is used up");
            await Google(new Stub("503 Service Unavailable"), LiveError.GoogleAway, "Google is away");
            await Google(Stub.Closing(1007, $"API key {secret} not valid."), LiveError.RefusedByGoogle, "refused after connecting, and the key not repeated", "API key *** not valid.");
            await Google(Stub.Closing(1011, "Quota exceeded"), LiveError.Quota, "the quota again, as a close");
            await Google(Stub.Closing(1011, ""), LiveError.GoogleAway, "Google breaks off");

            using var lost = Stub.Closing(0, "");
            Environment.SetEnvironmentVariable("OPENWHISPER_GEMINI_BASE", $"ws://127.0.0.1:{lost.Port}");
            Check((await Closed(new Target.Google(secret)))?.Kind == LiveErrorKind.Unreachable, "cut off without a word is a bad connection");
            Check((await Closed(new Target.Google("two\nlines")))?.Code == LiveError.RefusedByGoogle, "what cannot be a key never leaves");
        }
        finally { Environment.SetEnvironmentVariable("OPENWHISPER_GEMINI_BASE", before); }

        ServerAddress At(Stub stub) => ServerAddress.Parse($"http://127.0.0.1:{stub.Port}")!;
        using var elsewhere = new Stub("200 OK");
        using var moved = new Stub("302 Found", $"Location: http://127.0.0.1:{elsewhere.Port}/\r\n");
        using var closed = new Stub("401 Unauthorized");
        var unknown = await Closed(new Target.Server(At(closed), "sk-1"));
        Check(unknown == LiveError.Refused(401), "a server refuses the key", $"{unknown}: {unknown?.Message}");
        Check(closed.Requests.Length == 1 && closed.Requests[0].Contains("Authorization: Bearer sk-1"), "which it was given");
        var redirect = await Closed(new Target.Server(At(moved), "sk-1"));
        Check(redirect == LiveError.Refused(302), "a redirect is a refusal", $"{redirect}: {redirect?.Message}");
        var (problem, _, _) = await ConnectionCheck.Run(new Target.Server(At(moved), "sk-1"));
        Check(problem?.Kind == ProblemKind.Redirected && problem.Detail == $"http://127.0.0.1:{elsewhere.Port}/", "the check says where to", problem?.Detail ?? "");
        Check(elsewhere.Requests.Length == 0, "and nobody goes there");
        Check(moved.Requests.Count(text => text.Contains("sk-1")) == 1, "the check asks without the key first");

        (problem, _, _) = await ConnectionCheck.Run($"http://127.0.0.1:{elsewhere.Port}", "sk-1");
        Check(problem == new ConnectionProblem(ProblemKind.NotLiteLLM, Status: 200), "a web page is not LiteLLM", $"{problem}");
        (problem, _, _) = await ConnectionCheck.Run($"https://127.0.0.1:{elsewhere.Port}", "sk-1");
        Check(problem?.Kind == ProblemKind.NotEncrypted, "https to a port that speaks http", $"{problem}: {problem?.Detail}");
        using var proxy = new Stub("407 Proxy Authentication Required");
        (problem, _, _) = await ConnectionCheck.Run($"http://127.0.0.1:{proxy.Port}", "sk-1");
        Check(problem?.Kind == ProblemKind.NoAnswer, "a proxy that wants a sign-in is not the server", $"{problem}: {problem?.Detail}");
        int free;
        using (var gone = new Stub("200 OK")) free = gone.Port;
        (problem, _, _) = await ConnectionCheck.Run($"http://127.0.0.1:{free}", "sk-1");
        Check(problem?.Kind == ProblemKind.NoAnswer && problem.Detail?.Length > 0, "nobody there", $"{problem}: {problem?.Detail}");
        (problem, _, _) = await ConnectionCheck.Run("a b", "sk-1");
        Check(problem?.Kind == ProblemKind.BadAddress && problem.Step == ConnectionStep.Server, "no address at all");

        // Cancelled in the middle, asked again afterwards.
        var utterance = new Utterance(new Utterance.Settings(new Target.Server(ServerAddress.Parse($"http://127.0.0.1:{free}")!, "sk-1"),
            GeminiMode.Smart, Array.Empty<string>(), Array.Empty<string>()));
        utterance.Start();
        utterance.Append(new byte[32_000]);
        var finish = utterance.Finish();
        utterance.Cancel();
        try { await finish; Check(false, "a cancelled dictation has no text"); }
        catch (OperationCanceledException) { Check(true, "a cancelled dictation has no text"); }
        Check(utterance.Seconds == 1 && utterance.Pcm.Length == 32_000, "but still its recording");
    }

    // ------------------------------------------------------------ network

    private static async Task Network(Target target)
    {
        var scenario = Environment.GetEnvironmentVariable("MOCK_SCENARIO") is { Length: > 0 } name ? name : "normal";
        var isDirect = target is Target.Google;
        Section($"A dictation {(isDirect ? "straight to Google" : "through the server")} ({scenario})");

        // The check of the connection form. Not where the first connection is
        // the one that fails: the check would use it up.
        if (scenario is "normal" or "bad_key" or "refuse_key" or "not_installed")
        {
            var steps = new List<ConnectionStep>();
            var (problem, time, _) = await ConnectionCheck.Run(target, step => { lock (steps) steps.Add(step); });
            var reached = string.Join(" ", steps);
            switch (scenario, problem?.Kind)
            {
                case ("normal", null):
                    Check(reached == (isDirect ? "Live" : "Server Key Relay Gemini Live"), $"the check passes every step ({time} ms)", reached);
                    break;
                case ("bad_key", ProblemKind.KeyRefused):
                    Check(problem!.Detail?.Length > 0, "LiteLLM says why");
                    Check(reached == "Server", "the check names the LiteLLM key", reached);
                    break;
                case ("refuse_key", ProblemKind.GeminiKeyRefused): Check(true, "the check names the Gemini key"); break;
                case ("not_installed", ProblemKind.RelayMissing): Check(reached == "Server Key", "the check notices the missing extension", reached); break;
                default: Check(false, "the check", $"{problem}, {problem?.Detail}, reached {reached}"); break;
            }
        }

        var utterance = new Utterance(new Utterance.Settings(target, GeminiMode.Smart, new[] { "de-DE" }, new[] { "Zürich" }));
        var previews = new List<string>();
        var links = new List<Link>();
        LiveError? fatal = null;
        utterance.OnPreview = text => { lock (previews) previews.Add(text); };
        utterance.OnLink = link => { lock (links) links.Add(link); };
        utterance.OnFatal = error => fatal = error;
        utterance.Start();

        // Four seconds of "speech" in real time, 64 ms at a time.
        var clock = Stopwatch.StartNew();
        for (var index = 0; index < 62; index++)
        {
            var chunk = new byte[2_048];
            if (scenario != "silence") for (var at = 0; at < chunk.Length; at++) chunk[at] = (byte)((at * 7 + index) % 251);
            utterance.Append(chunk);
            var ahead = (index + 1) * 64 - (int)clock.ElapsedMilliseconds;
            if (ahead > 0) await Task.Delay(ahead);
        }
        clock.Restart();
        try
        {
            var outcome = await utterance.Finish();
            var wait = clock.ElapsedMilliseconds;
            Console.WriteLine($"        {wait} ms after release: {outcome.Text}");
            Console.WriteLine($"        previews: {previews.Count}, links: {string.Join(" ", links)}, doubt: {outcome.Doubt?.ToString() ?? "none"}");
            switch (scenario)
            {
                case "silence":
                    Check(outcome.Text.Length == 0, "silence stays silence");
                    break;
                case "empty_final" or "truncated_final":
                    Check(outcome.Doubt is not null, "the bad result was noticed");
                    Check(Words.Count(outcome.Text) >= 6, "and the full wording was fetched");
                    break;
                case "drop_midway" or "never_final":
                    Check(outcome.Doubt is null && Words.Count(outcome.Text) >= 5, "the text survives the failure");
                    Check(links.Contains(Link.Interrupted), "and the interruption was reported");
                    var counts = previews.Take(previews.Count - 1).Select(Words.Count).ToArray();
                    Check(counts.Zip(counts.Skip(1), (a, b) => b >= a * 0.65).All(fine => fine), "without the card jumping back");
                    break;
                case "refuse_key" or "bad_key" or "not_installed":
                    Check(false, "a refused key must not produce text");
                    break;
                default:
                    Check(outcome.Doubt is null && Words.Count(outcome.Text) >= 5, "text arrives");
                    Check(previews.Count >= 4, "and could be read while speaking");
                    Check(!outcome.Text.ToLowerInvariant().Contains("ähm"), "without fillers");
                    Check(wait < 1_000, "soon after release", $"{wait} ms");
                    break;
            }
        }
        catch (LiveException failure)
        {
            Console.WriteLine($"        error: {failure.Error}");
            if (target is Target.Server(var server, var key) && scenario is "not_installed" or "bad_key")
            {
                var reason = await ConnectionCheck.Reason(server, key);
                Check(reason?.Kind == (scenario == "bad_key" ? ProblemKind.KeyRefused : ProblemKind.RelayMissing), "the dictation can name the cause", $"{reason}");
            }
            Check(scenario is "refuse_key" or "bad_key" or "not_installed", "an error is right here");
            Check(fatal == failure.Error, "and was known while speaking", $"{fatal}");
            Check(Math.Abs(utterance.Seconds - 62 * 0.064) < 0.001, "the recording is still there");
            if (scenario == "refuse_key") Check(failure.Error.Code == LiveError.RefusedByGoogle && failure.Error.Message.Contains("API key not valid"), "in Google's words", failure.Error.Message);
        }
    }
}
