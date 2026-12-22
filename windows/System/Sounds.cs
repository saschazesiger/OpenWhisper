using System;
using System.IO;
using System.Text;

namespace OpenWhisper;

/// Short, quiet, and different enough from each other to tell apart without
/// looking at the screen. Made here, so the exe carries no sound files.
internal static class Sounds
{
    public static void Start() => Play(start);
    public static void Stop() => Play(stop);
    public static void Failure() => Play(failure);

    /// On a queue of its own: opening the loudspeaker can take a second, and
    /// neither the bar nor the text may wait for a tick.
    private static readonly SerialQueue queue = new();

    private static readonly Lazy<byte[]> start = new(() => Wave((1_568, 0, 0.070, 0.16), (3_136, 0, 0.030, 0.05)));
    private static readonly Lazy<byte[]> stop = new(() => Wave((1_047, 0, 0.080, 0.14), (2_094, 0, 0.030, 0.04)));
    private static readonly Lazy<byte[]> failure = new(() => Wave((330, 0, 0.130, 0.20), (247, 0.14, 0.200, 0.20)));

    public static void Prepare() => queue.PostQuietly(() => { _ = start.Value; _ = stop.Value; _ = failure.Value; });

    private static void Play(Lazy<byte[]> sound)
    {
        if (!Preferences.Shared.PlaySounds || Demo.IsOn) return;
        // Waits until it has been played, so the memory stays where it is.
        queue.PostQuietly(() => Win32.PlaySoundW(sound.Value, IntPtr.Zero, Win32.SND_MEMORY | Win32.SND_NODEFAULT));
    }

    /// Struck tones that fade away: frequency, begin and length in seconds,
    /// loudness 0 to 1.
    private static byte[] Wave(params (double Pitch, double Begin, double Length, double Loudness)[] tones)
    {
        const int rate = 44_100;
        var end = 0.0;
        foreach (var tone in tones) end = Math.Max(end, tone.Begin + tone.Length);
        var samples = new short[(int)((end + 0.02) * rate)];
        for (var index = 0; index < samples.Length; index++)
        {
            var sum = 0.0;
            foreach (var tone in tones)
            {
                var time = (double)index / rate - tone.Begin;
                if (time < 0 || time > tone.Length) continue;
                // Two milliseconds to rise, or it clicks, and down to nothing
                // at the end.
                var envelope = Math.Min(1, time / 0.002) * Math.Exp(-time / tone.Length * 5) * (1 - time / tone.Length);
                sum += Math.Sin(2 * Math.PI * tone.Pitch * time) * envelope * tone.Loudness;
            }
            samples[index] = (short)(Math.Max(-1, Math.Min(1, sum)) * short.MaxValue);
        }

        using var memory = new MemoryStream();
        using var writer = new BinaryWriter(memory);
        var size = samples.Length * 2;
        writer.Write(Encoding.ASCII.GetBytes("RIFF"));
        writer.Write(36 + size);
        writer.Write(Encoding.ASCII.GetBytes("WAVEfmt "));
        writer.Write(16);
        writer.Write((short)1);
        writer.Write((short)1);
        writer.Write(rate);
        writer.Write(rate * 2);
        writer.Write((short)2);
        writer.Write((short)16);
        writer.Write(Encoding.ASCII.GetBytes("data"));
        writer.Write(size);
        foreach (var sample in samples) writer.Write(sample);
        writer.Flush();
        return memory.ToArray();
    }
}
