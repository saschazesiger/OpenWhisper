using System;
using System.Collections.Generic;

namespace OpenWhisper;

// How loud it is, and the pure arithmetic behind the moving bars.

/// Written by the audio thread, read by whoever draws. Nothing is published:
/// the waveform asks when it needs a value, so sound costs no redraws of
/// anything else.
internal sealed class Meter
{
    private readonly object gate = new();
    private double current;
    private double loudest;
    private bool isSilent = true;

    /// 16 bit mono, little endian, as it comes from the microphone.
    public void Note(byte[] pcm)
    {
        var sum = 0.0;
        var any = false;
        var count = pcm.Length / 2;
        for (var index = 0; index < count; index++)
        {
            var sample = (short)(pcm[index * 2] | (pcm[index * 2 + 1] << 8));
            if (sample != 0) any = true;
            var value = sample / 32_768.0;
            sum += value * value;
        }
        if (count > 0) Note(Loudness(Math.Sqrt(sum / count)), any);
    }

    public void Note(short[] samples)
    {
        var sum = 0.0;
        var any = false;
        foreach (var sample in samples)
        {
            if (sample != 0) any = true;
            var value = sample / 32_768.0;
            sum += value * value;
        }
        if (samples.Length > 0) Note(Loudness(Math.Sqrt(sum / samples.Length)), any);
    }

    private void Note(double level, bool isSound)
    {
        lock (gate)
        {
            current = level;
            loudest = Math.Max(loudest, level);
            if (isSound) isSilent = false;
        }
    }

    public void Reset()
    {
        lock (gate) { current = 0; loudest = 0; isSilent = true; }
    }

    public double Level { get { lock (gate) return current; } }
    public double Peak { get { lock (gate) return loudest; } }
    /// Not a single sample other than zero: the microphone is muted by
    /// hardware or by the system, not just quiet.
    public bool IsDead { get { lock (gate) return isSilent; } }

    /// From RMS to 0…1 the way ears work. A whisper into a laptop arrives
    /// around −48 dB, normal speech around −32, shouting hardly above −10.
    public static double Loudness(double rms)
    {
        if (!(rms > 0)) return 0;
        var decibels = 20 * Math.Log10(rms);
        return Math.Max(0, Math.Min(1, (decibels + 56) / 40));
    }
}

/// The bars. Each one follows the voice with its own inertia, so the row
/// moves like something alive and not like a meter.
internal sealed class WaveMotion
{
    private readonly double[] heights;
    private double? last;
    private double energy;

    public WaveMotion(int count)
    {
        Count = count;
        heights = new double[count];
    }

    public int Count { get; }
    /// 0…1, one for every bar. The same list all the time.
    public IReadOnlyList<double> Heights => heights;

    /// `level` 0…1, `time` in seconds.
    public void Step(double level, double time)
    {
        var delta = Math.Min(0.05, Math.Max(0.001, time - (last ?? time - 0.016)));
        last = time;
        // Quick to rise, slow to fall.
        energy += (level - energy) * (1 - Math.Exp(-delta * (level > energy ? 26 : 7)));
        var middle = (Count - 1) / 2.0;
        for (var index = 0; index < Count; index++)
        {
            var distance = Math.Abs(index - middle) / Math.Max(1, middle);
            var envelope = Math.Exp(-distance * distance * 1.7);
            var ripple = 0.6 + 0.4 * Math.Sin(time * (7.3 + index % 3 * 1.9) + index * 1.7)
                * Math.Cos(time * 3.1 - index * 0.9);
            var target = Math.Max(0.02, energy * envelope * ripple * 1.55);
            heights[index] += (Math.Min(1, target) - heights[index]) * (1 - Math.Exp(-delta * 22));
        }
    }

    /// The bars while Gemini is thinking: one calm wave running through.
    public static double[] Thinking(int count, double time)
    {
        var bars = new double[count];
        for (var index = 0; index < count; index++)
        {
            var phase = time * 1.35 - (double)index / count * 1.1;
            var position = phase - Math.Floor(phase);
            bars[index] = 0.1 + 0.5 * Math.Exp(-Math.Pow((position - 0.5) * 5.2, 2));
        }
        return bars;
    }
}
