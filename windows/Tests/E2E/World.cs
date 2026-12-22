using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Media;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.ServiceProcess;
using System.Speech.AudioFormat;
using System.Speech.Synthesis;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace OpenWhisper.EndToEnd;

// Everything around the app: Google, LiteLLM, and somebody who speaks.

/// <summary>A program in the background whose output goes to a file.</summary>
internal sealed class Helper : IDisposable
{
    private static readonly List<Helper> All = new();
    private readonly Process process;
    private readonly StreamWriter log;

    public Helper(string file, string arguments, string logFile, params (string Name, string Value)[] environment)
    {
        var start = new ProcessStartInfo(file, arguments)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        // Without these Python writes in the code page of the machine, and
        // stops at the first sign that is missing there.
        start.EnvironmentVariables["PYTHONUTF8"] = "1";
        start.EnvironmentVariables["PYTHONUNBUFFERED"] = "1";
        start.EnvironmentVariables["PYTHONDONTWRITEBYTECODE"] = "1";
        foreach (var (name, value) in environment) start.EnvironmentVariables[name] = value;
        log = new StreamWriter(new FileStream(logFile, FileMode.Append, FileAccess.Write, FileShare.ReadWrite)) { AutoFlush = true };
        process = new Process { StartInfo = start };
        process.OutputDataReceived += (_, line) => Write(line.Data);
        process.ErrorDataReceived += (_, line) => Write(line.Data);
        process.Start();
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        lock (All) All.Add(this);
    }

    private void Write(string? line)
    {
        if (line == null) return;
        lock (log) { try { log.WriteLine(line); } catch (ObjectDisposedException) { } }
    }

    /// <summary>With its children: pip starts Python through a small exe.</summary>
    public void Dispose()
    {
        lock (All) All.Remove(this);
        try
        {
            if (!process.HasExited)
            {
                using var kill = Process.Start(new ProcessStartInfo("taskkill", $"/T /F /PID {process.Id}")
                {
                    UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true,
                });
                kill?.WaitForExit(5000);
                process.WaitForExit(5000);
            }
        }
        catch (InvalidOperationException) { }
        lock (log) log.Dispose();
    }

    public static void StopAll()
    {
        Helper[] all;
        lock (All) all = All.ToArray();
        foreach (var helper in all) helper.Dispose();
    }
}

internal static class Network
{
    public static bool IsOpen(int port)
    {
        try
        {
            using var client = new TcpClient();
            return client.ConnectAsync("127.0.0.1", port).Wait(1000) && client.Connected;
        }
        catch (AggregateException) { return false; }
    }

    public static async Task<bool> WaitFor(int port, double seconds)
    {
        var end = DateTime.UtcNow.AddSeconds(seconds);
        while (DateTime.UtcNow < end)
        {
            if (await Task.Run(() => IsOpen(port))) return true;
            await Task.Delay(200);
        }
        return false;
    }
}

/// <summary>
/// Somebody who talks without a pause, into the loudspeaker that is the other
/// end of the virtual microphone.
/// </summary>
internal static class Voice
{
    private static Process? player;
    private static string file = "";

    public static void Prepare(string folder)
    {
        file = Path.Combine(folder, "voice.wav");
        try
        {
            using var synthesizer = new SpeechSynthesizer();
            var german = synthesizer.GetInstalledVoices().FirstOrDefault(voice => voice.Enabled && voice.VoiceInfo.Culture.TwoLetterISOLanguageName == "de");
            if (german != null) synthesizer.SelectVoice(german.VoiceInfo.Name);
            Console.WriteLine($"        voice: {synthesizer.Voice?.Name}, {synthesizer.Voice?.Culture}");
            synthesizer.SetOutputToWaveFile(file, new SpeechAudioFormatInfo(16000, AudioBitsPerSample.Sixteen, AudioChannel.Mono));
            synthesizer.Speak(german != null
                ? "Ähm, also ich wollte, äh, kurz fragen, ob wir uns morgen um zehn Uhr treffen können. Und dann noch etwas anderes, nämlich wie wir das mit dem Budget machen wollen."
                : "I wanted to ask whether we could meet tomorrow at ten. And there is something else about the budget that I would like to talk about.");
        }
        catch (Exception error)
        {
            // A Windows without a voice. The app listens to loudness, and what
            // is said comes from the stand-in for Gemini.
            Console.WriteLine($"        no voice ({error.GetType().Name}), a hum instead");
            Hum();
        }
    }

    /// <summary>Syllables of a low tone, four a second.</summary>
    private static void Hum()
    {
        const int rate = 16000, seconds = 8;
        using var writer = new BinaryWriter(File.Create(file));
        writer.Write(Encoding.ASCII.GetBytes("RIFF"));
        writer.Write(36 + rate * seconds * 2);
        writer.Write(Encoding.ASCII.GetBytes("WAVEfmt "));
        writer.Write(16);
        writer.Write((short)1);
        writer.Write((short)1);
        writer.Write(rate);
        writer.Write(rate * 2);
        writer.Write((short)2);
        writer.Write((short)16);
        writer.Write(Encoding.ASCII.GetBytes("data"));
        writer.Write(rate * seconds * 2);
        for (var index = 0; index < rate * seconds; index++)
        {
            var time = index / (double)rate;
            var syllable = Math.Abs(Math.Sin(Math.PI * 4 * time));
            var tone = Math.Sin(2 * Math.PI * 160 * time) + 0.5 * Math.Sin(2 * Math.PI * 320 * time) + 0.25 * Math.Sin(2 * Math.PI * 960 * time);
            writer.Write((short)(tone * syllable * 9000));
        }
    }

    /// <summary>In a process of its own, so that a dead sound service cannot stop the test.</summary>
    public static async Task Speak()
    {
        if (player is { HasExited: false }) return;
        var self = Process.GetCurrentProcess().MainModule!.FileName!;
        player = Process.Start(new ProcessStartInfo(self, $"--play \"{file}\"") { UseShellExecute = false, CreateNoWindow = true });
        await Task.Delay(1200);
    }

    public static void Hush()
    {
        try { if (player is { HasExited: false }) { player.Kill(); player.WaitForExit(2000); } }
        catch (Exception error) when (error is InvalidOperationException or System.ComponentModel.Win32Exception) { }
        player = null;
    }

    public static void Play(string path)
    {
        using var sound = new SoundPlayer(path);
        sound.PlayLooping();
        Thread.Sleep(Timeout.Infinite);
    }

    /// <summary>
    /// How loud the default microphone is, 0 to 32767, recorded with the oldest
    /// interface of Windows. It tells a broken virtual microphone from a
    /// broken app.
    /// </summary>
    public static async Task<int> Loudness(string folder)
    {
        var recording = Path.Combine(folder, "microphone.wav");
        if (File.Exists(recording)) File.Delete(recording);
        foreach (var command in new[] { "open new type waveaudio alias ear", "set ear bitspersample 16 channels 1 samplespersec 16000 alignment 2 bytespersec 32000", "record ear" })
            if (mciSendString(command, null, 0, IntPtr.Zero) is var error && error != 0) Console.WriteLine($"        {command}: error {error}");
        await Task.Delay(2000);
        foreach (var command in new[] { "stop ear", $"save ear \"{recording}\"", "close ear" }) mciSendString(command, null, 0, IntPtr.Zero);
        if (!File.Exists(recording)) return 0;
        var data = File.ReadAllBytes(recording);
        var peak = 0;
        for (var index = 44; index + 1 < data.Length; index += 2) peak = Math.Max(peak, Math.Abs((int)BitConverter.ToInt16(data, index)));
        return peak;
    }

    [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
    private static extern int mciSendString(string command, StringBuilder? answer, int length, IntPtr callback);
}

internal static class SoundService
{
    /// <summary>Stops and starts Windows Audio, as a crash or a driver update does.</summary>
    public static Task<string> Restart() => Task.Run(() =>
    {
        try
        {
            using var service = new ServiceController("audiosrv");
            service.Stop();
            service.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(20));
            service.Start();
            service.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(20));
            return "";
        }
        catch (Exception error) when (error is InvalidOperationException or System.ServiceProcess.TimeoutException)
        {
            return error.Message;
        }
    });
}

internal static class Numbers
{
    public static string Text(double value, string format) => value.ToString(format, CultureInfo.InvariantCulture);
}
