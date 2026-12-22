using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using static OpenWhisper.Strings;

namespace OpenWhisper;

// The few pieces all screens are made of.

/// Lines on a small grid. Drawn here, so they are equally sharp at every
/// scale and need no icon font.
internal static class Icons
{
    public static readonly Geometry Down = Of("M0,0 L4.5,4.5 L9,0");
    public static readonly Geometry Right = Of("M0,0 L4.5,4.5 L0,9");
    public static readonly Geometry Left = Of("M4.5,0 L0,4.5 L4.5,9");
    public static readonly Geometry Tick = Of("M0,4.6 L3.6,8 L10.4,0");
    public static readonly Geometry Cross = Of("M0,0 L8,8 M8,0 L0,8");

    private static Geometry Of(string path)
    {
        var geometry = Geometry.Parse(path);
        geometry.Freeze();
        return geometry;
    }

    public static Path Draw(Geometry shape, string tone, double thickness = 1.5)
    {
        var path = new Path
        {
            Data = shape,
            StrokeThickness = thickness,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            StrokeLineJoin = PenLineJoin.Round,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
        };
        path.SetResourceReference(Shape.StrokeProperty, tone);
        return path;
    }
}

internal static class Make
{
    public static TextBlock Text(string text, double size = 14, string tone = Tone.Text, bool isStrong = false)
    {
        var block = new TextBlock { Text = text, FontSize = size, TextWrapping = TextWrapping.Wrap };
        if (isStrong) block.FontWeight = FontWeights.SemiBold;
        block.SetResourceReference(TextBlock.ForegroundProperty, tone);
        return block;
    }

    /// Small and grey: what explains something, but need not be read.
    public static TextBlock Small(string text)
    {
        var block = Text(text, 12, Tone.Muted);
        block.LineHeight = 17;
        return block;
    }

    /// The one title of a screen.
    public static TextBlock Title(string text)
    {
        var block = Text(text, 28, isStrong: true);
        block.FontFamily = Theme.TitleFont;
        block.LineHeight = 36;
        TextOptions.SetTextFormattingMode(block, TextFormattingMode.Ideal);
        return block;
    }

    /// The sentence below it.
    public static TextBlock Lead(string text)
    {
        var block = Text(text, 15, Tone.Muted);
        block.LineHeight = 22;
        block.Margin = new Thickness(0, 8, 0, 0);
        return block;
    }

    public static Button Button(string text, Action action, string style = Controls.Secondary)
    {
        var button = new Button { Content = text };
        button.SetResourceReference(FrameworkElement.StyleProperty, style);
        button.Click += (_, _) => action();
        return button;
    }

    public static Button Link(string text, Action action, double size = 12)
    {
        var button = Button(text, action, Controls.Link);
        button.FontSize = size;
        return button;
    }

    /// A button that says for a moment what it did, instead of what it does.
    public static void SayBriefly(Button button, string text)
    {
        if (button.Tag is not null) return;
        button.Tag = button.Content;
        button.MinWidth = button.ActualWidth;
        button.Content = text;
        Ui.After(1.4, () => { button.Content = button.Tag; button.Tag = null; });
    }

    public static Border Cap(string key, double size = 13)
    {
        var text = Text(key, size, isStrong: true);
        text.TextWrapping = TextWrapping.NoWrap;
        // Not the one of the sentence around it.
        text.LineHeight = double.NaN;
        var cap = new Border
        {
            Child = text,
            CornerRadius = new CornerRadius(4),
            BorderThickness = new Thickness(1, 1, 1, 2),
            Padding = new Thickness(7, 1, 7, 2),
            VerticalAlignment = VerticalAlignment.Center,
        };
        cap.SetResourceReference(Border.BackgroundProperty, Tone.Surface);
        cap.SetResourceReference(Border.BorderBrushProperty, Tone.Edge);
        return cap;
    }

    /// "Hold [Right Ctrl], speak, let go." The one instruction this app has.
    public static FrameworkElement Instruction(string key, double size, string tone)
    {
        var line = Text("", size, tone);
        line.LineHeight = Math.Round(size * 1.75);
        line.Inlines.Clear();
        line.Inlines.Add(new Run(Tr("Hold ", "Halte ")));
        line.Inlines.Add(new InlineUIContainer(Cap(key, size - 1)) { BaselineAlignment = BaselineAlignment.Center });
        line.Inlines.Add(new Run(Tr(", speak, let go.", ", sprich, lass los.")));
        AutomationProperties.SetName(line, Tr($"Hold {key}, speak, let go.", $"Halte {key}, sprich, lass los."));
        return line;
    }

    public static Border Hairline() => Toned(new Border { Height = 1, SnapsToDevicePixels = true }, Tone.Line);

    private static Border Toned(Border border, string tone)
    {
        border.SetResourceReference(Border.BackgroundProperty, tone);
        return border;
    }

    /// Rows that belong together, with a line between them.
    public static Border Group(params UIElement[] rows)
    {
        var stack = new StackPanel();
        for (var index = 0; index < rows.Length; index++)
        {
            if (index > 0) stack.Children.Add(Hairline());
            stack.Children.Add(rows[index]);
        }
        var group = new Border { Child = stack, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1) };
        group.SetResourceReference(Border.BackgroundProperty, Tone.Surface);
        group.SetResourceReference(Border.BorderBrushProperty, Tone.Line);
        return group;
    }

    /// Name on the left, control on the right, an explanation below the name.
    public static Row Row(string title, string? help, FrameworkElement control) => new(title, help, control);

    public static Row Toggle(string title, string? help, Func<bool> get, Action<bool> set)
    {
        var isOn = get();
        var toggle = new Switch { IsChecked = isOn };
        AutomationProperties.SetName(toggle, title);
        // Not by its click: a screen reader switches without one.
        void Follow(object sender, RoutedEventArgs e)
        {
            if (toggle.IsChecked == isOn) return;
            isOn = !isOn;
            set(isOn);
        }
        toggle.Checked += Follow;
        toggle.Unchecked += Follow;
        var row = new Row(title, help, toggle) { Refresh = () => toggle.IsChecked = isOn = get() };
        // The words are part of the switch.
        row.Words.MouseLeftButtonUp += (_, _) => toggle.IsChecked = toggle.IsChecked != true;
        return row;
    }
}

internal sealed class Row : Grid
{
    public StackPanel Words { get; }
    /// Reads the setting again.
    public Action? Refresh { get; init; }

    private readonly TextBlock help;

    public Row(string title, string? text, FrameworkElement control)
    {
        MinHeight = 52;
        Margin = new Thickness(16, 0, 16, 0);
        ColumnDefinitions.Add(new ColumnDefinition());
        ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Words = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 9, 24, 10), Background = Brushes.Transparent };
        Words.Children.Add(Make.Text(title));
        help = Make.Small("");
        Words.Children.Add(help);
        Help = text;
        control.VerticalAlignment = VerticalAlignment.Center;
        SetColumn(control, 1);
        Children.Add(Words);
        Children.Add(control);
    }

    public string? Help
    {
        get => help.Text;
        set
        {
            help.Text = value ?? "";
            help.Visibility = string.IsNullOrEmpty(value) ? Visibility.Collapsed : Visibility.Visible;
        }
    }
}

/// On or off. The knob slides, but only when somebody is looking.
internal sealed class Switch : CheckBox
{
    public const string KnobName = "PART_Knob";
    private const double way = 20;
    private TranslateTransform? shift;

    public override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        if (GetTemplateChild(KnobName) is not UIElement knob) return;
        knob.RenderTransform = shift = new TranslateTransform(IsChecked == true ? way : 0, 0);
    }

    protected override void OnChecked(RoutedEventArgs e) { base.OnChecked(e); Slide(way); }
    protected override void OnUnchecked(RoutedEventArgs e) { base.OnUnchecked(e); Slide(0); }

    private void Slide(double to)
    {
        if (shift is null) return;
        if (IsVisible && !Theme.IsCalm) shift.BeginAnimation(TranslateTransform.XProperty, Motion.To(to, 150));
        else { shift.BeginAnimation(TranslateTransform.XProperty, null); shift.X = to; }
    }
}

/// A text or password box with a grey example in it.
internal sealed class Field : Grid
{
    public TextBox? Box { get; }
    public PasswordBox? Secret { get; }

    /// Typed or pasted by a person, not set by the app. The number of
    /// characters that arrived at once tells typing from pasting.
    public event Action<int>? Edited;
    public event Action? Submitted;

    private readonly TextBlock example;
    private int length;
    private bool isSetting;

    public Field(string name, string placeholder, bool isSecret = false)
    {
        Control input;
        if (isSecret)
        {
            input = Secret = new PasswordBox();
            Secret.PasswordChanged += (_, _) => Changed(Secret.Password.Length);
        }
        else
        {
            input = Box = new TextBox();
            Box.TextChanged += (_, _) => Changed(Box.Text.Length);
        }
        example = Make.Text(placeholder, 14, Tone.Muted);
        example.TextWrapping = TextWrapping.NoWrap;
        example.TextTrimming = TextTrimming.CharacterEllipsis;
        example.Margin = new Thickness(12, 0, 12, 1);
        example.VerticalAlignment = VerticalAlignment.Center;
        example.IsHitTestVisible = false;
        example.Opacity = 0.8;
        input.ContextMenu = EditMenu(isSecret);
        input.PreviewKeyDown += (_, key) =>
        {
            if (key.Key != Key.Enter || Submitted is null) return;
            key.Handled = true;
            Submitted();
        };
        AutomationProperties.SetName(input, name);
        Children.Add(input);
        Children.Add(example);
    }

    public Control Input => (Control?)Box ?? Secret!;

    public string Value
    {
        get => Box?.Text ?? Secret!.Password;
        set
        {
            if (value == Value) return;
            isSetting = true;
            if (Box is not null) Box.Text = value; else Secret!.Password = value;
            isSetting = false;
        }
    }

    private void Changed(int now)
    {
        var added = now - length;
        length = now;
        example.Visibility = now == 0 ? Visibility.Visible : Visibility.Collapsed;
        if (!isSetting) Edited?.Invoke(added);
    }

    /// The built-in menu speaks the language of .NET and knows no dark mode.
    public static ContextMenu EditMenu(bool isSecret = false)
    {
        var menu = new ContextMenu();
        void Add(string text, ICommand command) => menu.Items.Add(new MenuItem { Header = text, Command = command });
        if (!isSecret)
        {
            Add(Tr("Cut", "Ausschneiden"), ApplicationCommands.Cut);
            Add(Tr("Copy", "Kopieren"), ApplicationCommands.Copy);
        }
        Add(Tr("Paste", "Einfügen"), ApplicationCommands.Paste);
        Add(Tr("Select all", "Alles auswählen"), ApplicationCommands.SelectAll);
        return menu;
    }
}

/// Short and quiet. Everything that moves on the screens goes through here.
internal static class Motion
{
    public static readonly IEasingFunction Ease = Frozen(new CubicEase { EasingMode = EasingMode.EaseOut });

    private static IEasingFunction Frozen(EasingFunctionBase function) { function.Freeze(); return function; }

    public static DoubleAnimation To(double value, double milliseconds, double delay = 0) => new(value, TimeSpan.FromMilliseconds(milliseconds))
    {
        EasingFunction = Ease,
        BeginTime = TimeSpan.FromMilliseconds(delay),
    };

    public static void Fade(UIElement element, double to, double milliseconds = 150, Action? then = null, double delay = 0)
    {
        var animation = To(to, milliseconds, delay);
        if (then is not null) animation.Completed += (_, _) => then();
        element.BeginAnimation(UIElement.OpacityProperty, animation);
    }

    /// A screen that takes the place of another one.
    public static void Appear(UIElement element)
    {
        element.Opacity = 0;
        Fade(element, 1);
    }
}

internal static class TreeExtensions
{
    public static T At<T>(this T element, double left, double top, double right = 0, double bottom = 0) where T : FrameworkElement
    {
        element.Margin = new Thickness(left, top, right, bottom);
        return element;
    }

    /// Listens to the rest of the app only while somebody can see it. WPF may
    /// say "loaded" more than once.
    public static void WhileLoaded(this FrameworkElement element, Action begin, Action end)
    {
        var isOn = false;
        element.Loaded += (_, _) => { if (isOn) return; isOn = true; begin(); };
        element.Unloaded += (_, _) => { if (!isOn) return; isOn = false; end(); };
    }

    public static StackPanel Stack(this IEnumerable<UIElement> children, Orientation orientation = Orientation.Vertical)
    {
        var stack = new StackPanel { Orientation = orientation };
        foreach (var child in children) stack.Children.Add(child);
        return stack;
    }
}
