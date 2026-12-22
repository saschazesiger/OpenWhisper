using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// The card above the bar. It shows what is being said while it is being
/// said. When something went wrong, it says what.
internal sealed class CardView : Grid
{
    public const double CardWidth = 480;
    private const double side = 20;
    private const double top = 15;
    private const double bottom = 17;
    private const double noteHeight = 24;

    /// The bar draws itself in the window above this one and leaves its
    /// shadow here, where it cannot catch a click.
    public Slab PillShadow { get; } = Twin(double.PositiveInfinity, 16, 4, 0.28);

    /// Whether the card, not only a shadow, can be seen.
    public bool IsShown { get; private set; }
    /// Not shown any more, but not gone yet either.
    public bool IsFading { get; private set; }

    private readonly Dictation dictation = Dictation.Shared;
    private readonly Preferences preferences = Preferences.Shared;
    private readonly Slab shadow = Twin(14, 28, 8, 0.32);
    private readonly Slab slab = new() { Radius = 14 };
    private readonly Grid card = new() { Width = CardWidth, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Opacity = 0 };
    private readonly Grid inside = new() { Margin = new Thickness(side, top, side, bottom), ClipToBounds = true };
    private readonly LiveWords words = new() { VerticalAlignment = VerticalAlignment.Top };
    private readonly TextBlock note = Make.Text("", 12, Tone.FloatMuted);
    private readonly TranslateTransform rise = new();
    private StackPanel? failure;
    private IDisposable? counting;

    public CardView()
    {
        IsHitTestVisible = false;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Ideal);
        TextOptions.SetTextRenderingMode(this, TextRenderingMode.Grayscale);
        PillShadow.HorizontalAlignment = HorizontalAlignment.Center;
        PillShadow.VerticalAlignment = VerticalAlignment.Bottom;
        note.VerticalAlignment = VerticalAlignment.Bottom;
        note.Opacity = 0;
        inside.Children.Add(words);
        inside.Children.Add(note);
        card.RenderTransform = rise;
        card.Children.Add(shadow);
        card.Children.Add(slab);
        card.Children.Add(inside);
        Children.Add(PillShadow);
        Children.Add(card);
        words.HeightChanged += Resize;
    }

    private static Slab Twin(double radius, double blur, double depth, double opacity) =>
        new() { Radius = radius, Edge = null, Effect = Controls.Shadow(blur, depth, opacity) };

    /// The space between the bar and the card.
    public double Lift { set => card.Margin = new Thickness(0, 0, 0, value); }

    private bool WantsCard => dictation.Phase switch
    {
        { Kind: PhaseKind.Failed, Failure: { } what } => !what.IsHint,
        { Kind: PhaseKind.Done, Receipt: { } receipt } => preferences.ShowCard || !receipt.Inserted,
        { IsBusy: true } => preferences.ShowCard,
        _ => false,
    };

    public void Update()
    {
        var phase = dictation.Phase;
        if (WantsCard)
        {
            ShowFailure(phase.Failure);
            words.IsWaiting = phase.Kind == PhaseKind.Finishing;
        }
        ShowNote();
        var wasShown = IsShown;
        IsShown = WantsCard;
        if (IsShown && !wasShown)
        {
            IsFading = false;
            Resize();
            Motion.Fade(card, 1, 150);
            rise.BeginAnimation(TranslateTransform.YProperty, null);
            rise.Y = 0;
            if (!Theme.IsCalm)
                rise.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(10, 0, TimeSpan.FromMilliseconds(200)) { EasingFunction = Motion.Ease });
        }
        else if (!IsShown && wasShown)
        {
            IsFading = true;
            Motion.Fade(card, 0, 120, () =>
            {
                if (IsShown) return;
                IsFading = false;
                Vanished?.Invoke();
            });
        }

        counting?.Dispose();
        counting = phase.IsListening && IsShown ? Ui.Every(0.5, ShowNote) : null;
    }

    /// The card has faded out, the window may go.
    public event Action? Vanished;

    // ------------------------------------------------------------ parts

    /// The one line below the text, and only when it matters.
    private void ShowNote()
    {
        var text = "";
        if (dictation.Phase.IsListening)
        {
            var left = GeminiLive.LongestTake - (DateTime.UtcNow - dictation.StartedAt).TotalSeconds;
            if (left < 31) text = Tr($"{(int)Math.Max(0, left)} s left", $"noch {(int)Math.Max(0, left)} s");
            else if (dictation.Link == Link.Interrupted) text = Tr("No connection. Recording continues.", "Keine Verbindung. Die Aufnahme läuft weiter.");
        }
        var wasShown = note.Opacity > 0 && note.Text.Length > 0;
        if (text == note.Text) return;
        if (text.Length > 0) note.Text = text;
        if (text.Length > 0 == wasShown) return;
        Motion.Fade(note, text.Length > 0 ? 1 : 0, 150);
        if (text.Length == 0) note.Text = "";
        Resize();
    }

    private void ShowFailure(Failure? what)
    {
        var old = failure;
        failure = null;
        if (what is not null)
        {
            var text = new FailureText(what);
            var title = Make.Text(text.Title, 15, Tone.FloatText, isStrong: true);
            var detail = Make.Text(text.Detail, 14, Tone.FloatText);
            detail.LineHeight = 21;
            detail.Opacity = 0.8;
            failure = new StackPanel { Width = CardWidth - 2 * side, VerticalAlignment = VerticalAlignment.Top };
            failure.Children.Add(title);
            if (text.Detail.Length > 0) failure.Children.Add(detail.At(0, 3));
            inside.Children.Add(failure);
            Motion.Appear(failure);
            AutomationProperties.SetName(this, text.Whole);
        }
        if (old is not null) inside.Children.Remove(old);
        words.Visibility = what is null ? Visibility.Visible : Visibility.Collapsed;
        Resize();
    }

    private void Resize()
    {
        double height;
        if (failure is not null)
        {
            failure.Measure(new Size(CardWidth - 2 * side, double.PositiveInfinity));
            height = Math.Ceiling(failure.DesiredSize.Height);
        }
        else
        {
            height = words.VisibleHeight + (note.Text.Length > 0 ? noteHeight : 0);
        }
        height += top + bottom;
        if (IsShown && IsVisible && !Theme.IsCalm)
        {
            card.BeginAnimation(HeightProperty, Motion.To(height, 200), HandoffBehavior.SnapshotAndReplace);
        }
        else
        {
            card.BeginAnimation(HeightProperty, null);
            card.Height = height;
        }
    }
}

// ---------------------------------------------------------------- Words

/// Every word is placed by CardLayout and glides when its place changes.
/// Only the lines that can be seen exist.
internal sealed class LiveWords : Canvas
{
    private const double lineHeight = 25;
    private const double mostVisible = 5 * lineHeight;
    private static readonly CardLayout.Metrics metrics = new(CardView.CardWidth - 40, lineHeight, WordRuler.Space, 9);

    private sealed class Shown
    {
        public TextBlock Block = null!;
        public TranslateTransform Place = new();
        public double X, Y, Opacity;
        public string Text = "";
    }

    public event Action? HeightChanged;
    public double VisibleHeight { get; private set; } = lineHeight;

    private readonly LiveText live = Dictation.Shared.Live;
    private readonly Dictionary<int, Shown> shown = new();
    private readonly Canvas paper = new();
    private readonly TranslateTransform scroll = new();
    private readonly TextBlock placeholder;
    private bool isWaiting;

    public LiveWords()
    {
        Width = metrics.Width;
        Height = lineHeight;
        ClipToBounds = true;
        paper.RenderTransform = scroll;
        placeholder = WordRuler.Block("");
        placeholder.Opacity = 0.45;
        Children.Add(paper);
        Children.Add(placeholder);
        live.Changed += Arrange;
        Arrange();
    }

    /// The key is up, the text is on its way.
    public bool IsWaiting
    {
        set { isWaiting = value; Arrange(); }
    }

    private void Arrange()
    {
        placeholder.Text = isWaiting ? Tr("One moment …", "Einen Moment …") : Tr("Go ahead", "Sprich einfach los");
        placeholder.Visibility = live.Words.Count == 0 ? Visibility.Visible : Visibility.Collapsed;

        var layout = CardLayout.Make(live.Words, metrics, WordRuler.Width);
        var visible = Math.Min(mostVisible, Math.Max(lineHeight, layout.Height));
        var to = layout.Scroll(visible);
        var moves = IsVisible && !Theme.IsCalm;
        Glide(scroll, TranslateTransform.YProperty, -to, moves);

        var present = new HashSet<int>();
        foreach (var item in layout.Shown(visible, lineHeight))
        {
            present.Add(item.Id);
            // The newest words may still change, and look a little like it.
            var opacity = !live.IsFinal && item.Age < 3 ? 0.62 : 1;
            if (!shown.TryGetValue(item.Id, out var word)) word = Add(item, moves);
            if (word.Text != item.Text)
            {
                word.Text = word.Block.Text = item.Text;
            }
            word.Block.MaxWidth = metrics.Width;
            if (word.X != item.X) { word.X = item.X; Glide(word.Place, TranslateTransform.XProperty, item.X, moves); }
            if (word.Y != item.Y) { word.Y = item.Y; Glide(word.Place, TranslateTransform.YProperty, item.Y, moves); }
            if (word.Opacity == opacity) continue;
            word.Opacity = opacity;
            if (moves) Motion.Fade(word.Block, opacity, 160);
            else { word.Block.BeginAnimation(OpacityProperty, null); word.Block.Opacity = opacity; }
        }
        foreach (var gone in shown.Where(pair => !present.Contains(pair.Key)).ToArray())
        {
            shown.Remove(gone.Key);
            var block = gone.Value.Block;
            if (moves && live.Words.Count > 0) Motion.Fade(block, 0, 100, () => paper.Children.Remove(block));
            else paper.Children.Remove(block);
        }

        if (VisibleHeight == visible) return;
        VisibleHeight = Height = visible;
        HeightChanged?.Invoke();
    }

    private Shown Add(CardLayout.Item item, bool moves)
    {
        var word = new Shown { Block = WordRuler.Block(item.Text), Text = item.Text, X = item.X, Y = item.Y };
        word.Place.X = item.X;
        word.Place.Y = item.Y;
        word.Block.RenderTransform = word.Place;
        word.Block.Opacity = 0;
        if (moves) word.Place.BeginAnimation(TranslateTransform.YProperty, Slide(item.Y + 4, item.Y));
        shown[item.Id] = word;
        paper.Children.Add(word.Block);
        return word;
    }

    private static DoubleAnimation Slide(double from, double to) =>
        new(from, to, TimeSpan.FromMilliseconds(180)) { EasingFunction = Motion.Ease };

    private static void Glide(TranslateTransform transform, DependencyProperty property, double to, bool moves)
    {
        if (moves) { transform.BeginAnimation(property, Motion.To(to, 200), HandoffBehavior.SnapshotAndReplace); return; }
        transform.BeginAnimation(property, null);
        transform.SetValue(property, to);
    }
}

/// The width of a word in the typeface of the card. Remembered, because the
/// same words are asked for again and again.
internal static class WordRuler
{
    private const double size = 17;
    private static readonly Typeface face = new(Theme.TextFont, FontStyles.Normal, FontWeights.Normal, FontStretches.Normal);
    private static readonly Dictionary<string, double> known = new();

    public static readonly double Space = Measure("a a") - Measure("aa");

    public static double Width(string word)
    {
        if (known.TryGetValue(word, out var width)) return width;
        if (known.Count > 5_000) known.Clear();
        return known[word] = Measure(word) + 0.5;
    }

    private static double Measure(string text) => new FormattedText(text, CultureInfo.InvariantCulture, FlowDirection.LeftToRight,
        face, size, Brushes.White, null, TextFormattingMode.Ideal, 1).WidthIncludingTrailingWhitespace;

    /// One word, drawn exactly as it is measured.
    public static TextBlock Block(string word)
    {
        var block = Make.Text(word, size, Tone.FloatText);
        block.FontFamily = Theme.TextFont;
        block.TextWrapping = TextWrapping.NoWrap;
        block.TextTrimming = TextTrimming.CharacterEllipsis;
        return block;
    }
}
