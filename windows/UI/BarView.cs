using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// A pill or a card: one filled shape with a thin edge, whose size can move.
internal sealed class Slab : FrameworkElement
{
    public static readonly DependencyProperty FillProperty = DependencyProperty.Register(nameof(Fill), typeof(Brush), typeof(Slab),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));
    public static readonly DependencyProperty EdgeProperty = DependencyProperty.Register(nameof(Edge), typeof(Brush), typeof(Slab),
        new FrameworkPropertyMetadata(null, FrameworkPropertyMetadataOptions.AffectsRender));

    public Brush? Fill { get => (Brush?)GetValue(FillProperty); set => SetValue(FillProperty, value); }
    public Brush? Edge { get => (Brush?)GetValue(EdgeProperty); set => SetValue(EdgeProperty, value); }
    public double Radius { get; init; } = double.PositiveInfinity;

    public Slab()
    {
        SetResourceReference(FillProperty, Tone.Float);
        SetResourceReference(EdgeProperty, Tone.FloatLine);
    }

    protected override void OnRender(DrawingContext context)
    {
        if (ActualWidth < 1 || ActualHeight < 1) return;
        var radius = Math.Min(Radius, ActualHeight / 2);
        context.DrawRoundedRectangle(Fill, null, new Rect(0, 0, ActualWidth, ActualHeight), radius, radius);
        if (Edge is null) return;
        // Half a line further in, so that it is drawn on whole pixels.
        context.DrawRoundedRectangle(null, new Pen(Edge, 1), new Rect(0.5, 0.5, ActualWidth - 1, ActualHeight - 1), radius - 0.5, radius - 0.5);
    }
}

/// The bar at the bottom of the screen. One shape that never disappears, only
/// changes: a thin line at rest, a hint under the pointer, the voice while
/// speaking, a tick at the end.
internal sealed class BarView : Grid
{
    /// What the bar looks like. Phases that look the same are the same here.
    private enum Kind { Hidden, Line, Hint, Voice, HandsFree, Waiting, Tick, Copied, Message, Actions }
    private sealed record Look(Kind Kind, string Text = "");

    /// The size the pill has right now. Its shadow lies in another window.
    public event Action? Moved;
    public event Action? Repaired;

    public Slab Pill { get; } = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Width = lineWidth, Height = lineHeight };
    /// Nothing to see and nothing to click.
    public bool IsHidden => look.Kind == Kind.Hidden;
    /// The line needs no shadow: it lies there all day.
    public bool IsLine => look.Kind is Kind.Hidden or Kind.Line;

    private const double lineWidth = 44;
    private const double lineHeight = 6;

    private readonly Dictation dictation = Dictation.Shared;
    private readonly Preferences preferences = Preferences.Shared;
    private readonly Grid content = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom };
    private readonly Grid voice = new() { Opacity = 0, IsHitTestVisible = false };
    private readonly WaveBars wave = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly Button cancel;
    private readonly Button stop;
    /// Invisible, and larger than the line: a target of six pixels would be a
    /// game of skill.
    private readonly Button start;
    private FrameworkElement? words;
    private Look look = new(Kind.Hidden);
    private bool isAwake;
    private IDisposable? sleeping;

    public BarView()
    {
        Background = null;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Ideal);
        TextOptions.SetTextRenderingMode(this, TextRenderingMode.Grayscale);
        cancel = Round(Icons.Cross, Controls.FloatSecondary, Tone.FloatText, Tr("Discard dictation", "Diktat verwerfen"), dictation.Cancel);
        cancel.HorizontalAlignment = HorizontalAlignment.Left;
        cancel.Margin = new Thickness(7, 0, 0, 0);
        stop = Round(Icons.Tick, Controls.FloatPrimary, Tone.FloatOnInk, Tr("Finish and insert", "Fertig, einfügen"), () => dictation.Toggle());
        stop.HorizontalAlignment = HorizontalAlignment.Right;
        stop.Margin = new Thickness(0, 0, 7, 0);
        voice.Children.Add(wave);
        voice.Children.Add(cancel);
        voice.Children.Add(stop);

        var target = new FrameworkElementFactory(typeof(Border));
        // Windows passes clicks through where a window is fully transparent.
        target.SetValue(Border.BackgroundProperty, Frozen(Color.FromArgb(1, 0, 0, 0)));
        start = new Button
        {
            Template = new ControlTemplate(typeof(Button)) { VisualTree = target },
            Focusable = false,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
        };
        AutomationProperties.SetName(start, Tr("Start dictation", "Diktat beginnen"));
        start.Click += (_, _) => dictation.Toggle();

        content.ClipToBounds = true;
        content.Children.Add(voice);
        Children.Add(Pill);
        Children.Add(content);
        Children.Add(start);
        Pill.SizeChanged += (_, _) =>
        {
            content.Width = Pill.ActualWidth;
            content.Height = Pill.ActualHeight;
            Moved?.Invoke();
        };
        MouseEnter += (_, _) => Hover(true);
        MouseLeave += (_, _) => Hover(false);
    }

    private static Brush Frozen(Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        return brush;
    }

    private static Button Round(Geometry icon, string style, string tone, string name, Action action)
    {
        var button = Make.Button("", action, style);
        button.Content = Icons.Draw(icon, tone);
        button.Width = 28;
        button.Height = 28;
        button.Padding = new Thickness(0);
        button.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetName(button, name);
        return button;
    }

    // ------------------------------------------------------------ pointer

    /// The screenshots have no pointer.
    public void Wake() { isAwake = true; Update(); }

    private void Hover(bool isInside)
    {
        dictation.HoldMessage(isInside);
        sleeping?.Dispose();
        if (isInside)
        {
            if (isAwake) return;
            isAwake = true;
            Update();
        }
        else if (isAwake)
        {
            // A moment of patience: the pointer often just slips off.
            sleeping = Ui.After(0.18, () => { isAwake = false; Update(); });
        }
    }

    // ------------------------------------------------------------ looks

    private Look Find()
    {
        var phase = dictation.Phase;
        switch (phase.Kind)
        {
            case PhaseKind.Listening: return new Look(phase.HandsFree ? Kind.HandsFree : Kind.Voice);
            case PhaseKind.Finishing: return new Look(Kind.Waiting);
            case PhaseKind.Done: return new Look(phase.Receipt?.Inserted == true ? Kind.Tick : Kind.Copied);
            case PhaseKind.Failed when phase.Failure is { } failure:
                var text = new FailureText(failure);
                return failure.IsHint ? new Look(Kind.Message, text.Title) : new Look(Kind.Actions, text.Button + failure.CanRetry);
            default:
                if (!preferences.ShowIdleBar) return new Look(Kind.Hidden);
                return isAwake ? new Look(Kind.Hint, $"{preferences.HasConnection}{preferences.HotkeyPaused}{preferences.Hotkey.Label}") : new Look(Kind.Line);
        }
    }

    public void Update()
    {
        Pill.Opacity = preferences.HotkeyPaused && look.Kind == Kind.Line ? 0.45 : 1;
        var next = Find();
        if (next == look) return;
        look = next;
        Pill.Opacity = preferences.HotkeyPaused && look.Kind == Kind.Line ? 0.45 : 1;

        // One view for all three, so the bars flow from one into the next.
        var isVoice = look.Kind is Kind.Voice or Kind.HandsFree or Kind.Waiting;
        wave.Source = look.Kind switch
        {
            Kind.Voice or Kind.HandsFree => WaveSource.Voice,
            Kind.Waiting => WaveSource.Waiting,
            _ => WaveSource.Still,
        };
        voice.IsHitTestVisible = look.Kind == Kind.HandsFree;
        Motion.Fade(voice, isVoice ? 1 : 0, 120);
        foreach (var button in new[] { cancel, stop })
        {
            var isShown = look.Kind == Kind.HandsFree;
            button.Visibility = isShown ? Visibility.Visible : Visibility.Hidden;
            button.BeginAnimation(OpacityProperty, null);
            button.Opacity = isShown ? 0 : 1;
            if (isShown) Motion.Fade(button, 1, 150, delay: 60);
        }

        var old = words;
        words = Words(look.Kind);
        if (old is not null)
        {
            old.IsHitTestVisible = false;
            Motion.Fade(old, 0, 90, () => content.Children.Remove(old));
        }
        var width = WidthOf(look.Kind);
        if (words is not null)
        {
            words.HorizontalAlignment = HorizontalAlignment.Center;
            words.VerticalAlignment = VerticalAlignment.Center;
            words.Opacity = 0;
            content.Children.Add(words);
            // The width it would like to have, not the one the line leaves it.
            words.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            width = Math.Max(width, Math.Ceiling(words.DesiredSize.Width) + 2 * Side(look.Kind));
            words.MinWidth = Math.Ceiling(words.DesiredSize.Width);
            Motion.Fade(words, 1, 140, delay: 50);
        }
        Resize(width, HeightOf(look.Kind));

        // Clickable as a whole while nothing happens. Later only its buttons are.
        start.Visibility = look.Kind is Kind.Line or Kind.Hint ? Visibility.Visible : Visibility.Collapsed;
        start.Width = width + (look.Kind == Kind.Line ? 32 : 12);
        start.Height = HeightOf(look.Kind) + (look.Kind == Kind.Line ? 16 : 10);
        Moved?.Invoke();
    }

    private FrameworkElement? Words(Kind kind)
    {
        switch (kind)
        {
            case Kind.Hint:
                if (!preferences.HasConnection) return Phrase(Tr("Click to set up", "Klicken zum Einrichten"));
                if (preferences.HotkeyPaused) return Phrase(Tr("Key paused. Click to speak", "Taste pausiert. Klicken und sprechen"));
                return new UIElement[]
                {
                    Phrase(Tr("Hold", "Halte")), Cap(preferences.Hotkey.Label).At(7, 0, 7), Phrase(Tr("or click here", "oder klick hier")),
                }.Stack(Orientation.Horizontal);
            case Kind.Tick:
                return DrawnTick();
            case Kind.Copied:
                var tick = DrawnTick();
                tick.Margin = new Thickness(0, 0, 9, 0);
                return new UIElement[]
                {
                    tick, Phrase(Tr("Copied. Paste with", "Kopiert. Einfügen mit")), Cap(Tr("Ctrl + V", "Strg + V")).At(7, 0),
                }.Stack(Orientation.Horizontal);
            case Kind.Message:
                return Phrase(look.Text);
            case Kind.Actions:
                var failure = dictation.Phase.Failure!;
                var row = new StackPanel { Orientation = Orientation.Horizontal };
                if (failure.CanRetry) row.Children.Add(Make.Button(Tr("Try again", "Nochmal senden"), dictation.Retry, Controls.FloatPrimary).At(0, 0, 7));
                row.Children.Add(Make.Button(new FailureText(failure).Button, () => Repaired?.Invoke(),
                    failure.CanRetry ? Controls.FloatSecondary : Controls.FloatPrimary).At(0, 0, 7));
                row.Children.Add(Round(Icons.Cross, Controls.FloatSecondary, Tone.FloatText, Tr("Close", "Schliessen"), dictation.Dismiss));
                return row;
            default:
                return null;
        }
    }

    private static TextBlock Phrase(string text)
    {
        var phrase = Make.Text(text, 13, Tone.FloatText);
        phrase.TextWrapping = TextWrapping.NoWrap;
        phrase.VerticalAlignment = VerticalAlignment.Center;
        phrase.Padding = new Thickness(0, 0, 0, 1);
        return phrase;
    }

    private static Border Cap(string key)
    {
        var text = Phrase(key);
        text.FontWeight = FontWeights.SemiBold;
        text.FontSize = 12;
        var cap = new Border { Child = text, CornerRadius = new CornerRadius(4), Padding = new Thickness(6, 1, 6, 1), VerticalAlignment = VerticalAlignment.Center };
        cap.SetResourceReference(Border.BackgroundProperty, Tone.FloatFill);
        return cap;
    }

    /// A tick that draws itself, once.
    private static Path DrawnTick()
    {
        var tick = Icons.Draw(Icons.Tick, Tone.FloatGood, 2);
        if (Theme.IsCalm) return tick;
        // Dashes are measured in line widths. One dash is as long as the whole
        // tick, and it is pushed into view.
        const double length = 9;
        tick.StrokeDashArray = new DoubleCollection { length, length * 2 };
        tick.StrokeDashCap = PenLineCap.Round;
        tick.StrokeDashOffset = length;
        tick.BeginAnimation(Shape.StrokeDashOffsetProperty, Motion.To(0, 180, 60));
        return tick;
    }

    // ------------------------------------------------------------ measures

    private static double HeightOf(Kind kind) => kind switch
    {
        Kind.Hidden or Kind.Line => lineHeight,
        Kind.HandsFree or Kind.Actions => 42,
        _ => 36,
    };

    private static double WidthOf(Kind kind) => kind switch
    {
        Kind.Hidden or Kind.Line => lineWidth,
        Kind.Voice => WaveBars.FullWidth + 40,
        Kind.HandsFree => WaveBars.FullWidth + 2 * (28 + 13 + 7),
        Kind.Waiting => WaveBars.WaitingWidth + 36,
        _ => 36,
    };

    private static double Side(Kind kind) => kind switch { Kind.Actions => 7, Kind.Tick => 12, _ => 16 };

    private void Resize(double width, double height)
    {
        if (!IsVisible || Theme.IsCalm)
        {
            Pill.BeginAnimation(WidthProperty, null);
            Pill.BeginAnimation(HeightProperty, null);
            Pill.Width = width;
            Pill.Height = height;
            return;
        }
        Pill.BeginAnimation(WidthProperty, Motion.To(width, 200), HandoffBehavior.SnapshotAndReplace);
        Pill.BeginAnimation(HeightProperty, Motion.To(height, 200), HandoffBehavior.SnapshotAndReplace);
    }
}
