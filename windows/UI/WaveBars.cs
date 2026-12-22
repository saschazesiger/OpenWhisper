using System;
using System.Windows;
using System.Windows.Media;

namespace OpenWhisper;

internal enum WaveSource { Still, Voice, Waiting }

/// The bars that show the voice, and that go on as one calm wave while the
/// text is on its way. They draw with every frame, but only while they can be
/// seen: before and after, nothing in here runs.
internal sealed class WaveBars : FrameworkElement
{
    private const int count = 17;
    private const double barWidth = 2.6;
    private const double gap = 2.8;
    public const double FullWidth = count * (barWidth + gap) - gap;
    /// The waiting wave is shorter, because nobody has to look at it.
    public const double WaitingWidth = 56;

    /// Loudness for the screenshots. Null: the microphone.
    public static double? FixedLevel { get; set; }

    private readonly WaveMotion motion = new(count);
    private WaveSource source;
    private double waiting;
    private double? last;
    private bool isRunning;

    public WaveBars()
    {
        Width = FullWidth;
        Height = 22;
        IsHitTestVisible = false;
        IsVisibleChanged += (_, _) => Adjust();
        Unloaded += (_, _) => Run(false);
        Loaded += (_, _) => Adjust();
    }

    public WaveSource Source
    {
        get => source;
        set
        {
            if (source == value) return;
            // A new sentence starts from silence, not from the end of the last one.
            if (source == WaveSource.Still) waiting = value == WaveSource.Waiting ? 1 : 0;
            source = value;
            Adjust();
        }
    }

    private void Adjust() => Run(source != WaveSource.Still && IsVisible);

    private void Run(bool on)
    {
        if (isRunning == on) return;
        isRunning = on;
        last = null;
        if (on) CompositionTarget.Rendering += Frame; else CompositionTarget.Rendering -= Frame;
    }

    private TimeSpan drawn;

    private void Frame(object? sender, EventArgs e)
    {
        // WPF may ask several times for the same frame.
        if (e is RenderingEventArgs { RenderingTime: var time })
        {
            if (time == drawn) return;
            drawn = time;
        }
        Step(Clock.Now);
        InvalidateVisual();
    }

    private void Step(double now)
    {
        var delta = Math.Min(0.05, now - (last ?? now));
        last = now;
        motion.Step(source == WaveSource.Voice ? FixedLevel ?? Recorder.Meter.Level : 0, now);
        waiting += ((source == WaveSource.Waiting ? 1 : 0) - waiting) * (1 - Math.Exp(-delta * 9));
        // Standing still once the bars have settled is enough.
        if (Theme.IsCalm && source == WaveSource.Waiting && waiting > 0.995) Run(false);
    }

    /// Runs ahead without a screen, for the screenshots.
    public void Settle(double seconds)
    {
        for (var time = 0.0; time < seconds; time += 1.0 / 60) { last ??= time; Step(time); }
        InvalidateVisual();
    }

    protected override void OnRender(DrawingContext context)
    {
        var calm = WaveMotion.Thinking(count, Theme.IsCalm ? 0.8 : last ?? 0);
        var brush = Theme.Brush(Tone.FloatText);
        var width = FullWidth + (WaitingWidth - FullWidth) * waiting;
        var step = (width - barWidth) / (count - 1);
        var left = (ActualWidth - width) / 2;
        // Thinner as well, or the row would close up.
        var bar = barWidth - 0.6 * waiting;
        for (var index = 0; index < count; index++)
        {
            var value = motion.Heights[index] * (1 - waiting) + calm[index] * waiting;
            var height = Math.Max(bar, value * ActualHeight);
            context.DrawRoundedRectangle(brush, null,
                new Rect(left + index * step, (ActualHeight - height) / 2, bar, height), bar / 2, bar / 2);
        }
    }
}
