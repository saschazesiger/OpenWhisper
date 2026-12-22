using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Net.WebSockets;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace OpenWhisper;

// One WebSocket to Gemini, direct or through LiteLLM. One session carries one
// dictation.
//
// Audio may be handed over before the connection stands. It is kept and sent
// the moment Gemini is ready, so nobody has to wait for the network before
// speaking.

internal enum LiveEventKind { Ready, Interim, Final, Complete, Closed }

/// Text belongs to Interim and Final, Error to Closed.
internal readonly record struct LiveEvent(LiveEventKind Kind, string Text = "", LiveError? Error = null);

internal sealed class LiveSession
{
    public const double ConnectTimeout = 8;

    private const int LargestMessage = 4 * 1_024 * 1_024;
    /// 200 ms of sound.
    private const int LargestPiece = GeminiLive.BytesPerSecond / 5;

    private readonly Target target;
    private readonly string setup;
    private readonly SerialQueue queue;
    private readonly Action<LiveEvent> onEvent;
    private readonly ClientWebSocket socket = new();

    // All of this is only touched on `queue`.
    private bool isConnected;
    private bool isReady;
    private bool isClosed;
    private bool isSending;
    /// Until Gemini is ready to listen.
    private readonly List<Message> waiting = new();
    /// A socket takes one message at a time.
    private readonly Queue<Message> outgoing = new();
    private Task sending = Task.CompletedTask;
    private Task receiving = Task.CompletedTask;

    /// Sound stays sound until its turn comes. As text it takes up more than
    /// twice the room, and ten minutes are sent again after a failure.
    private readonly record struct Message(string? Text, ArraySegment<byte> Sound);

    static LiveSession()
    {
#if !NET
        ServicePointManager.SecurityProtocol = SecurityProtocolType.SystemDefault;
        ServicePointManager.DefaultConnectionLimit = 64;
        ServicePointManager.Expect100Continue = false;
        // Collects small pieces before it sends them, which is what a live
        // text does not need.
        ServicePointManager.UseNagleAlgorithm = false;
        NoRedirects.Install();
        // A proxy in a company often wants to know who is asking. Browsers
        // answer it with the account of Windows, .NET only when told to.
        if (WebRequest.DefaultWebProxy is { } proxy) proxy.Credentials = CredentialCache.DefaultNetworkCredentials;
#endif
    }

    /// Call everything on `queue`. `onEvent` arrives there too.
    public LiveSession(Target target, string setup, SerialQueue queue, Action<LiveEvent> onEvent)
    {
        this.target = target;
        this.setup = setup;
        this.queue = queue;
        this.onEvent = onEvent;
    }

    public void Open()
    {
        if (!target.IsKeyUsable)
        {
            queue.Post(() => Fail(target is Target.Google
                ? target.Failure("INVALID_ARGUMENT", "This is not a key.") : target.Refusal(401)));
            return;
        }
        var (name, value) = target.Header;
        socket.Options.SetRequestHeader(name, value);
        socket.Options.KeepAliveInterval = TimeSpan.FromSeconds(20);
#if NET
        socket.Options.CollectHttpResponseDetails = true;
#endif
        Transmit(new Message(setup, default));
        // Finding the way there can block: names, proxies, certificates.
        Task.Run(Connect);
        queue.After(ConnectTimeout, () =>
        {
            if (isReady) return;
            // Through to the server, but no answer from Google behind it.
            Fail(isConnected
                ? LiveError.Rejected(LiveError.GoogleAway, FormattableString.Invariant($"No answer within {ConnectTimeout} s."))
                : LiveError.Timeout);
        });
    }

    /// 200 ms per message when catching up, whatever the caller has when
    /// live. The bytes must not change afterwards.
    public void Send(ArraySegment<byte> sound)
    {
        for (var start = 0; start < sound.Count; start += LargestPiece)
        {
            Post(new Message(null, new ArraySegment<byte>(
                sound.Array!, sound.Offset + start, Math.Min(LargestPiece, sound.Count - start))));
        }
    }

    public void EndOfSpeech() => Post(new Message(GeminiLive.ActivityEnd, default));

    public void Close()
    {
        if (!isClosed) End(WebSocketCloseStatus.NormalClosure);
    }

    // ------------------------------------------------------------ sending

    private void Post(Message message)
    {
        if (isClosed) return;
        if (isReady) Transmit(message); else waiting.Add(message);
    }

    private void Transmit(Message message)
    {
        outgoing.Enqueue(message);
        SendNext();
    }

    private void SendNext()
    {
        if (!isConnected || isSending || isClosed || outgoing.Count == 0) return;
        isSending = true;
        var message = outgoing.Dequeue();
        sending = Task.Run(async () =>
        {
            Exception? failure = null;
            try
            {
                var bytes = Encoding.UTF8.GetBytes(message.Text ?? GeminiLive.Audio(message.Sound));
                await socket.SendAsync(new ArraySegment<byte>(bytes), WebSocketMessageType.Text, true, CancellationToken.None)
                    .ConfigureAwait(false);
            }
            catch (Exception error) { failure = error; }
            queue.Post(() =>
            {
                isSending = false;
                if (failure is null) { SendNext(); return; }
                // Give the reader a moment: when the server closed with a
                // reason, that reason is better than "could not send".
                isSending = true;
                queue.After(0.25, () => Fail(Describe(failure)));
            });
        });
    }

    // ------------------------------------------------------------ connection

    private async Task Connect()
    {
        try
        {
#if NET
            await socket.ConnectAsync(target.Url, NoRedirects, CancellationToken.None).ConfigureAwait(false);
#else
            await socket.ConnectAsync(target.Url, CancellationToken.None).ConfigureAwait(false);
#endif
        }
        catch (Exception error)
        {
            queue.Post(() => Fail(StatusIn(error) is { } status ? target.Refusal(status) : Describe(error)));
            return;
        }
        queue.Post(() =>
        {
            isConnected = true;
            if (isClosed) { socket.Dispose(); return; }
            receiving = Task.Run(Receive);
            SendNext();
        });
    }

    private async Task Receive()
    {
        var buffer = new byte[16 * 1_024];
        // Google sends its text in binary frames, so the kind of frame says
        // nothing.
        var message = new MemoryStream();
        try
        {
            while (true)
            {
                var part = await socket.ReceiveAsync(new ArraySegment<byte>(buffer), CancellationToken.None).ConfigureAwait(false);
                if (part.MessageType == WebSocketMessageType.Close) break;
                message.Write(buffer, 0, part.Count);
                if (message.Length > LargestMessage) throw new InvalidDataException("The answer is too long.");
                if (!part.EndOfMessage) continue;
                var text = Encoding.UTF8.GetString(message.GetBuffer(), 0, (int)message.Length);
                message.SetLength(0);
                queue.Post(() => Handle(text));
            }
            queue.Post(() => Fail(Describe(null)));
        }
        catch (Exception error) { queue.Post(() => Fail(Describe(error))); }
    }

    private void Handle(string json)
    {
        if (isClosed) return;
        foreach (var item in GeminiLive.Events(json))
        {
            if (isClosed) return;
            switch (item.Kind)
            {
                case GeminiEventKind.SetupComplete:
                    if (isReady) continue;
                    isReady = true;
                    Transmit(new Message(GeminiLive.ActivityStart, default));
                    waiting.ForEach(Transmit);
                    waiting.Clear();
                    onEvent(new LiveEvent(LiveEventKind.Ready));
                    break;
                case GeminiEventKind.Interim: onEvent(new LiveEvent(LiveEventKind.Interim, item.Text)); break;
                case GeminiEventKind.Final: onEvent(new LiveEvent(LiveEventKind.Final, item.Text)); break;
                case GeminiEventKind.Complete: onEvent(new LiveEvent(LiveEventKind.Complete)); break;
                // Only a warning. The close that follows is what counts.
                case GeminiEventKind.GoAway: break;
                case GeminiEventKind.Failure: Fail(target.Failure(item.Text, item.Message)); break;
            }
        }
    }

    private void Fail(LiveError error)
    {
        if (isClosed) return;
        End(WebSocketCloseStatus.EndpointUnavailable);
        onEvent(new LiveEvent(LiveEventKind.Closed, Error: error));
    }

    /// Says goodbye in the background and lets go of everything.
    private void End(WebSocketCloseStatus status)
    {
        isClosed = true;
        waiting.Clear();
        outgoing.Clear();
        var (wasConnected, lastSend, reader) = (isConnected, sending, receiving);
        Task.Run(async () =>
        {
            try
            {
                if (!wasConnected) return;
                // The farewell is a message too, and only one may be under way.
                await Task.WhenAny(lastSend, Task.Delay(1_000)).ConfigureAwait(false);
                if (socket.State is WebSocketState.Open or WebSocketState.CloseReceived)
                {
                    await Task.WhenAny(socket.CloseOutputAsync(status, null, CancellationToken.None), Task.Delay(1_000)).ConfigureAwait(false);
                    await Task.WhenAny(reader, Task.Delay(1_000)).ConfigureAwait(false);
                }
            }
            catch (Exception) { /* It is over anyway. */ }
            finally { socket.Dispose(); }
        });
    }

    // ------------------------------------------------------------ what went wrong

    private LiveError Describe(Exception? error)
    {
        var reason = socket.CloseStatusDescription ?? "";
        if (socket.CloseStatus is { } code && target.Closing((int)code, reason) is { } refusal) return refusal;
        var text = target.Redacted(reason.Length > 0 ? reason : error is null ? "The connection was closed." : error.GetBaseException().Message);
        return isReady ? LiveError.Dropped(text) : LiveError.Unreachable(text);
    }

    /// The HTTP status with which the server refused to open a WebSocket.
    private int? StatusIn(Exception error)
    {
#if NET
        var status = (int)socket.HttpStatusCode;
        return status >= 300 ? status : null;
#else
        for (Exception? cause = error; cause is not null; cause = cause.InnerException)
        {
            if (cause is WebException { Response: HttpWebResponse answer }) return (int)answer.StatusCode;
            // A redirect or an ordinary page is not an error to .NET, only
            // the wrong answer. The number is then nowhere but in the text.
            if (cause is not WebSocketException) continue;
            foreach (Match number in Regex.Matches(cause.Message, @"\b[2-5]\d\d\b"))
                if (int.Parse(number.Value) is >= 300 and var status) return status;
        }
        return null;
#endif
    }

    // A redirect would take the key along to an address nobody has entered, or
    // carry it unencrypted. A `ClientWebSocket` left to itself follows them.

#if NET
    private static readonly System.Net.Http.HttpMessageInvoker NoRedirects =
        new(new System.Net.Http.SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false });
#else
    /// .NET Framework has no switch for it, but it asks `WebRequest` for its
    /// connection, and there the switch can be set on the way.
    private sealed class NoRedirects : IWebRequestCreate
    {
        public static void Install()
        {
            // Registers "ws:" and "wss:". Ours are longer, so they win.
            System.Runtime.CompilerServices.RuntimeHelpers.RunClassConstructor(typeof(ClientWebSocket).TypeHandle);
            WebRequest.RegisterPrefix("ws://", new NoRedirects());
            WebRequest.RegisterPrefix("wss://", new NoRedirects());
        }

        public WebRequest Create(Uri address)
        {
            // Looks at the scheme only, and so finds the original.
            var request = WebRequest.CreateDefault(address);
            if (request is HttpWebRequest http) http.AllowAutoRedirect = false;
            return request;
        }
    }
#endif
}
