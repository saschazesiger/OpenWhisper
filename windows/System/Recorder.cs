using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

namespace OpenWhisper;

// The microphone, as a stream of small pieces.
//
// Everything runs on its own thread. Opening a microphone can take a tenth of
// a second and with some headsets a full one, and during that time neither
// the keyboard nor the animation may stand still.

internal enum RecorderErrorKind { NoMicrophone, NotAllowed, Failed }

internal sealed record RecorderError(RecorderErrorKind Kind, string Detail = "");

/// Id is the one of Windows, Name what the sound settings show.
internal sealed record Microphone(string Id, string Name);

internal static class Recorder
{
    public static readonly Meter Meter = new();

    /// One was plugged in or taken away. On the UI thread.
    public static event Action? MicrophonesChanged;

    /// 60 ms. Small enough to feel live, large enough to be cheap.
    private const int pieceSize = GeminiLive.SampleRate * 2 * 60 / 1_000;

    private static readonly object gate = new();
    private static readonly List<(double Due, Action Action)> work = new();
    private static readonly AutoResetEvent wake = new(false);
    /// Windows sets it whenever there is something to fetch.
    private static readonly AutoResetEvent sound = new(false);
    private static Thread? thread;

    // Everything below belongs to that thread.
    private static MicrophoneStream? stream;
    private static string wanted = "";
    private static bool isRunning;
    /// Counts dictations, so the end of one cannot close the next.
    private static int run;
    private static Action<byte[]>? onAudio;
    private static Action<RecorderError>? onFailure;
    private static readonly MemoryStream pending = new();
    private static bool hasSound;
    private static double asked;
    /// Failed attempts in a row since the last sound.
    private static int restarts;
    private static IMMDeviceEnumerator? watched;
    private static readonly DeviceWatcher watcher = new();

    // ------------------------------------------------------------ devices

    public static IReadOnlyList<Microphone> Microphones()
    {
        if (Demo.IsOn) return new[] { new Microphone("demo", Strings.Tr("Microphone Array", "Mikrofonarray")) };
        var found = new List<Microphone>();
        IMMDeviceEnumerator? devices = null;
        try
        {
            devices = (IMMDeviceEnumerator)new MMDeviceEnumerator();
            foreach (var device in MicrophoneStream.All(devices))
            {
                if (device.GetId(out var id) >= 0) found.Add(new Microphone(id, MicrophoneStream.Text(device, Wasapi.FriendlyName) ?? "?"));
                Marshal.ReleaseComObject(device);
            }
        }
        catch (Exception error) when (error is COMException or InvalidCastException)
        {
            Log.Write($"the microphones could not be listed: 0x{error.HResult:X8}");
        }
        finally { if (devices is not null) Marshal.ReleaseComObject(devices); }
        return found;
    }

    // ------------------------------------------------------------ control

    /// Both callbacks arrive on the recorder's thread.
    public static void Start(string microphone, Action<byte[]> onAudio, Action<RecorderError> onFailure)
    {
        var now = Clock.Now;
        Post(() =>
        {
            // The last dictation may still be waiting for its final syllable.
            Flush();
            var goesOn = isRunning && stream is not null && wanted == microphone;
            run++;
            Recorder.onAudio = onAudio;
            Recorder.onFailure = onFailure;
            Meter.Reset();
            asked = now;
            wanted = microphone;
            hasSound = false;
            restarts = 0;
            isRunning = true;
            if (goesOn) return;
            Close();
            Open();
        });
    }

    /// Stops after the last syllable. People let go of the key while they are
    /// still finishing the word, and the microphone delivers late, so the end
    /// is given a moment: short when it is quiet, longer when not.
    public static void Stop(Action then) => Post(() =>
    {
        if (!isRunning) { then(); return; }
        Linger(run, Clock.Now + 0.22, Clock.Now + 0.09, then);
    });

    private static void Linger(int run, double end, double start, Action then) => After(0.03, () =>
    {
        if (!isRunning || Recorder.run != run) { then(); return; }
        if (Clock.Now < end && (Clock.Now < start || Meter.Level >= 0.22)) { Linger(run, end, start, then); return; }
        Flush();
        End();
        // The text first. Closing the microphone can take a while.
        then();
        Close();
    });

    public static void Cancel() => Post(() =>
    {
        pending.SetLength(0);
        End();
        Close();
    });

    /// A little work in advance, so the first dictation opens as quickly as
    /// the others. Does not touch the microphone.
    public static void Prepare(string microphone) => Post(() =>
    {
        if (isRunning) return;
        try
        {
            using var trial = MicrophoneStream.Find(Devices(), microphone);
        }
        catch (Exception error) when (error is COMException or InvalidCastException)
        {
            Log.Write($"no microphone to prepare: 0x{error.HResult:X8}");
        }
    });

    // ------------------------------------------------------------ on the thread

    private static void Flush()
    {
        if (pending.Length > 0) onAudio?.Invoke(pending.ToArray());
        pending.SetLength(0);
    }

    private static IMMDeviceEnumerator Devices()
    {
        if (watched is not null) return watched;
        watched = (IMMDeviceEnumerator)new MMDeviceEnumerator();
        watched.RegisterEndpointNotificationCallback(watcher);
        return watched;
    }

    private static void Forget()
    {
        if (watched is null) return;
        watched.UnregisterEndpointNotificationCallback(watcher);
        Marshal.ReleaseComObject(watched);
        watched = null;
    }

    private static void Open()
    {
        // The list of microphones is from the start of the app. If the audio
        // service has started again since, it leads nowhere.
        var isOld = watched is not null;
        while (true)
        {
            try
            {
                var fresh = MicrophoneStream.Find(Devices(), wanted);
                try { fresh.Start(sound); }
                catch { fresh.Dispose(); throw; }
                stream = fresh;
                Log.Write($"microphone: {fresh.Place}");
                return;
            }
            catch (Exception error) when (error is COMException or InvalidCastException)
            {
                Forget();
                if (isOld) { isOld = false; continue; }
                Lost(error.HResult, atStart: !hasSound && restarts == 0);
                return;
            }
        }
    }

    /// Unplugged in the middle of a sentence, or its settings were changed.
    /// Goes on with the next best microphone. Windows needs a moment until it
    /// knows which one that is.
    private static void Lost(int code, bool atStart)
    {
        Close();
        if (!isRunning) return;
        restarts++;
        if (atStart && code != Wasapi.DeviceInvalidated || restarts > 6)
        {
            var report = onFailure;
            Flush();
            End();
            report?.Invoke(Explain(code));
            return;
        }
        Log.Write($"the microphone is gone (0x{code:X8}), looking for another one");
        var mine = run;
        After(0.15, () => { if (isRunning && run == mine && stream is null) Open(); });
    }

    private static RecorderError Explain(int code) => code switch
    {
        Wasapi.AccessDenied => new(RecorderErrorKind.NotAllowed),
        Wasapi.NotFound => new(RecorderErrorKind.NoMicrophone),
        Wasapi.DeviceInUse => new(RecorderErrorKind.Failed, Strings.Tr("Another app keeps it for itself.", "Eine andere App hält es für sich allein.")),
        Wasapi.ServiceNotRunning => new(RecorderErrorKind.Failed, Strings.Tr("The audio service of Windows is not running.", "Der Audiodienst von Windows läuft nicht.")),
        _ => new(RecorderErrorKind.Failed, $"0x{code:X8}"),
    };

    private static void End()
    {
        isRunning = false;
        onAudio = null;
        onFailure = null;
    }

    private static void Close()
    {
        stream?.Dispose();
        stream = null;
    }

    private static void Listen()
    {
        if (stream is null || !isRunning) return;
        try { stream.Read(Take); }
        catch (COMException error) { Lost(error.HResult, atStart: false); }
    }

    private static void Take(byte[] bytes)
    {
        restarts = 0;
        if (!hasSound)
        {
            hasSound = true;
            Log.Write($"microphone open after {(Clock.Now - asked) * 1_000:0} ms");
        }
        Meter.Note(bytes);
        pending.Write(bytes, 0, bytes.Length);
        if (pending.Length >= pieceSize) Flush();
    }

    // ------------------------------------------------------------ the thread

    private static void Post(Action action) => After(0, action);

    private static void After(double seconds, Action action)
    {
        lock (gate)
        {
            work.Add((Clock.Now + seconds, action));
            if (thread is null)
            {
                thread = new Thread(Run) { Name = "microphone", IsBackground = true, Priority = ThreadPriority.AboveNormal };
                thread.SetApartmentState(ApartmentState.MTA);
                thread.Start();
            }
        }
        wake.Set();
    }

    private static void Run()
    {
        var both = new WaitHandle[] { wake, sound };
        while (true)
        {
            if (Next(out var wait) is { } action)
            {
                try { action(); }
                catch (Exception error) when (error is COMException or InvalidCastException or InvalidComObjectException)
                {
                    Log.Write($"microphone: {error.GetType().Name} 0x{error.HResult:X8}");
                }
                continue;
            }
            // A device that is gone does not call any more. Looking four
            // times a second notices that.
            if (stream is null) wake.WaitOne(wait);
            else WaitHandle.WaitAny(both, wait < 0 ? 250 : Math.Min(wait, 250));
            Listen();
        }
    }

    /// The first thing that is due, or how long to wait for it. -1: nothing
    /// is planned.
    private static Action? Next(out int wait)
    {
        wait = Timeout.Infinite;
        lock (gate)
        {
            if (work.Count == 0) return null;
            var first = 0;
            for (var index = 1; index < work.Count; index++)
                if (work[index].Due < work[first].Due) first = index;
            var (due, action) = work[first];
            var left = due - Clock.Now;
            if (left > 0) { wait = (int)Math.Ceiling(left * 1_000); return null; }
            work.RemoveAt(first);
            return action;
        }
    }

    /// Windows calls this from a thread of its own, and nothing there may ask
    /// for devices again.
    private sealed class DeviceWatcher : IMMNotificationClient
    {
        private static int isTelling;

        private static int Tell()
        {
            // One headset makes half a dozen of these.
            if (Interlocked.Exchange(ref isTelling, 1) == 1) return 0;
            After(0.3, () =>
            {
                Interlocked.Exchange(ref isTelling, 0);
                Ui.Post(() => MicrophonesChanged?.Invoke());
            });
            return 0;
        }

        public int OnDeviceStateChanged(string id, uint state)
        {
            if (state != Wasapi.DeviceStateActive)
                Post(() => { if (stream?.Id == id) Lost(Wasapi.DeviceInvalidated, atStart: false); });
            return Tell();
        }

        public int OnDeviceAdded(string id) => Tell();
        public int OnDeviceRemoved(string id) => Tell();
        public int OnDefaultDeviceChanged(EDataFlow flow, ERole role, string? id) => 0;
        public int OnPropertyValueChanged(string id, PropertyKey key) => 0;
    }
}

/// One open microphone. Used on the recorder's thread only. Whatever goes
/// wrong is a COMException with the code of Windows.
internal sealed class MicrophoneStream : IDisposable
{
    public string Id { get; }
    /// For the log: "built in", "Bluetooth" or "external".
    public string Place { get; }

    private readonly IMMDevice device;
    private IAudioClient? client;
    private IAudioCaptureClient? capture;

    private MicrophoneStream(IMMDevice device)
    {
        this.device = device;
        Check(device.GetId(out var id));
        Id = id;
        Place = IsBluetooth(device) ? "Bluetooth" : IsBuiltIn(device) ? "built in" : "external";
    }

    // ------------------------------------------------------------ choosing

    /// The chosen microphone, or a sensible one.
    ///
    /// The system's choice is right, except for Bluetooth headphones: opening
    /// their microphone takes a second and turns the music into a telephone
    /// call. The computer's own microphone is faster and usually hears
    /// better, as long as the lid is open.
    public static MicrophoneStream Find(IMMDeviceEnumerator devices, string wanted)
    {
        if (wanted.Length > 0 && devices.GetDevice(wanted, out var chosen) >= 0)
        {
            if (chosen.GetState(out var state) >= 0 && state == Wasapi.DeviceStateActive) return new MicrophoneStream(chosen);
            Marshal.ReleaseComObject(chosen);
        }
        if (devices.GetDefaultAudioEndpoint(EDataFlow.Capture, ERole.Console, out var standard) < 0) standard = null!;
        if (standard is not null && (!IsBluetooth(standard) || SystemWindow.IsLidClosed)) return new MicrophoneStream(standard);

        foreach (var device in All(devices))
        {
            if (standard is null || IsBuiltIn(device)) return new MicrophoneStream(device);
            Marshal.ReleaseComObject(device);
        }
        return standard is not null ? new MicrophoneStream(standard) : throw new COMException("no microphone", Wasapi.NotFound);
    }

    /// Whoever takes one of them releases it.
    public static IEnumerable<IMMDevice> All(IMMDeviceEnumerator devices)
    {
        if (devices.EnumAudioEndpoints(EDataFlow.Capture, Wasapi.DeviceStateActive, out var list) < 0) yield break;
        try
        {
            Check(list.GetCount(out var count));
            for (uint index = 0; index < count; index++)
                if (list.Item(index, out var device) >= 0) yield return device;
        }
        finally { Marshal.ReleaseComObject(list); }
    }

    private static bool IsBluetooth(IMMDevice device) =>
        Text(device, Wasapi.Bus)?.StartsWith("BTH", StringComparison.OrdinalIgnoreCase) == true;

    private static bool IsBuiltIn(IMMDevice device)
    {
        var bus = Text(device, Wasapi.Bus)?.ToUpperInvariant();
        return bus is "HDAUDIO" or "INTELAUDIO" or "SOUNDWIRE" or "PCI" or "ACPI"
            && Value(device, Wasapi.FormFactor).Number == Wasapi.FormMicrophone;
    }

    public static string? Text(IMMDevice device, PropertyKey key) => Value(device, key).Text;

    private static (string? Text, uint? Number) Value(IMMDevice device, PropertyKey key)
    {
        if (device.OpenPropertyStore(Wasapi.ReadOnly, out var properties) < 0) return default;
        try
        {
            if (properties.GetValue(ref key, out var value) < 0) return default;
            var result = (value.AsText, value.AsNumber);
            Wasapi.PropVariantClear(ref value);
            return result;
        }
        finally { Marshal.ReleaseComObject(properties); }
    }

    // ------------------------------------------------------------ listening

    public void Start(AutoResetEvent sound)
    {
        var clientId = Wasapi.AudioClientId;
        Check(device.Activate(ref clientId, Wasapi.InProcess, IntPtr.Zero, out var opened));
        client = (IAudioClient)opened;
        var format = WaveFormat.Speech;
        // 200 ms, in units of 100 ns. Room for the moments in which another
        // program has all the attention; it does not delay anything.
        Check(client.Initialize(Wasapi.Shared, Wasapi.EventCallback | Wasapi.AutoConvertPcm | Wasapi.SrcDefaultQuality,
                                2_000_000, 0, ref format, IntPtr.Zero));
        Check(client.SetEventHandle(sound.SafeWaitHandle.DangerousGetHandle()));
        var captureId = Wasapi.AudioCaptureClientId;
        Check(client.GetService(ref captureId, out var service));
        capture = (IAudioCaptureClient)service;
        Check(client.Start());
    }

    public void Read(Action<byte[]> take)
    {
        if (capture is null) return;
        while (true)
        {
            Check(capture.GetNextPacketSize(out var waiting));
            if (waiting == 0) return;
            Check(capture.GetBuffer(out var data, out var frames, out var flags, out _, out _));
            if (frames == 0) return;
            var bytes = new byte[frames * 2];
            // Marked as silent, the buffer may hold anything.
            if ((flags & Wasapi.BufferIsSilent) == 0 && data != IntPtr.Zero) Marshal.Copy(data, bytes, 0, bytes.Length);
            Check(capture.ReleaseBuffer(frames));
            take(bytes);
        }
    }

    public void Dispose()
    {
        client?.Stop();
        if (capture is not null) Marshal.ReleaseComObject(capture);
        if (client is not null) Marshal.ReleaseComObject(client);
        Marshal.ReleaseComObject(device);
        capture = null;
        client = null;
    }

    private static void Check(int result)
    {
        if (result < 0) throw new COMException($"0x{result:X8}", result);
    }
}
