using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Data;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;

namespace OpenWhisper;

// What the controls look like. WPF's own templates are from the days of
// Windows 7 and know no dark mode, so each control that is used gets a small
// one here: a border, a hover state, and an outline for the keyboard.

internal static class Controls
{
    public const string Primary = "Button.Primary";
    public const string Secondary = "Button.Secondary";
    public const string Link = "Button.Link";
    public const string FloatPrimary = "Button.FloatPrimary";
    public const string FloatSecondary = "Button.FloatSecondary";

    private const double round = 6;

    public static void Install(ResourceDictionary to)
    {
        to[Primary] = FilledButton(Tone.Ink, Tone.OnInk);
        to[Secondary] = PlainButton();
        to[Link] = LinkButton();
        to[FloatPrimary] = FloatButton(Tone.FloatText, Tone.FloatOnInk, null);
        to[FloatSecondary] = FloatButton(Tone.FloatFill, Tone.FloatText, Tone.FloatHover);
        to[typeof(TextBox)] = Input(typeof(TextBox));
        to[typeof(PasswordBox)] = Input(typeof(PasswordBox));
        to[typeof(Switch)] = SwitchStyle();
        to[typeof(ComboBox)] = Combo();
        to[typeof(ComboBoxItem)] = ComboItem();
        to[typeof(TabControl)] = Tabs();
        to[typeof(TabItem)] = Tab();
        to[typeof(ScrollBar)] = Bar();
        to[typeof(ScrollViewer)] = Scroller();
        to[typeof(ContextMenu)] = Menu();
        to[typeof(MenuItem)] = MenuEntry();
        to[MenuItem.SeparatorStyleKey] = MenuLine();
        to[typeof(ToolTip)] = Tip();
    }

    // ------------------------------------------------------------ shorthand

    private static FrameworkElementFactory Part(Type type, string? name = null) =>
        name is null ? new FrameworkElementFactory(type) : new FrameworkElementFactory(type, name);

    private static FrameworkElementFactory Set(this FrameworkElementFactory part, DependencyProperty property, object value)
    {
        part.SetValue(property, value);
        return part;
    }

    private static FrameworkElementFactory Colour(this FrameworkElementFactory part, DependencyProperty property, string tone)
    {
        part.SetResourceReference(property, tone);
        return part;
    }

    /// Takes the value from the control the template belongs to.
    private static FrameworkElementFactory From(this FrameworkElementFactory part, DependencyProperty property, DependencyProperty source)
    {
        part.SetValue(property, new TemplateBindingExtension(source));
        return part;
    }

    private static FrameworkElementFactory Follow(this FrameworkElementFactory part, DependencyProperty property, string path,
                                                  BindingMode mode = BindingMode.TwoWay)
    {
        part.SetBinding(property, new Binding(path) { RelativeSource = RelativeSource.TemplatedParent, Mode = mode });
        return part;
    }

    private static FrameworkElementFactory With(this FrameworkElementFactory part, params FrameworkElementFactory[] children)
    {
        foreach (var child in children) part.AppendChild(child);
        return part;
    }

    private static Setter To(DependencyProperty property, object value, string? target = null) => new(property, value, target);
    private static Setter ToTone(DependencyProperty property, string tone, string? target = null) =>
        new(property, new DynamicResourceExtension(tone), target);

    private static Trigger When(DependencyProperty property, object value, params Setter[] setters)
    {
        var trigger = new Trigger { Property = property, Value = value };
        foreach (var setter in setters) trigger.Setters.Add(setter);
        return trigger;
    }

    private static ControlTemplate Template(Type type, FrameworkElementFactory tree, params TriggerBase[] triggers)
    {
        var template = new ControlTemplate(type) { VisualTree = tree };
        foreach (var trigger in triggers) template.Triggers.Add(trigger);
        return template;
    }

    private static Style Styled(Type type, params Setter[] setters)
    {
        var style = new Style(type);
        foreach (var setter in setters) style.Setters.Add(setter);
        return style;
    }

    /// The outline that only the keyboard brings out.
    public static Style Focus(double radius, double gap = 2, string tone = Tone.Text)
    {
        var outline = Part(typeof(Border))
            .Set(FrameworkElement.MarginProperty, new Thickness(-gap - 2))
            .Set(Border.CornerRadiusProperty, new CornerRadius(radius + gap + 1))
            .Set(Border.BorderThicknessProperty, new Thickness(2))
            .Set(UIElement.SnapsToDevicePixelsProperty, true)
            .Colour(Border.BorderBrushProperty, tone);
        return Styled(typeof(Control), To(Control.TemplateProperty, Template(typeof(Control), outline)));
    }

    private static FrameworkElementFactory Content() => Part(typeof(ContentPresenter))
        .From(ContentPresenter.ContentProperty, ContentControl.ContentProperty)
        .From(ContentPresenter.ContentTemplateProperty, ContentControl.ContentTemplateProperty)
        .From(FrameworkElement.HorizontalAlignmentProperty, Control.HorizontalContentAlignmentProperty)
        .From(FrameworkElement.VerticalAlignmentProperty, Control.VerticalContentAlignmentProperty)
        .From(FrameworkElement.MarginProperty, Control.PaddingProperty);

    // ------------------------------------------------------------ buttons

    private static Style Clickable(double height, Thickness padding, double radius) => Styled(typeof(Button),
        To(FrameworkElement.MinHeightProperty, height),
        To(Control.PaddingProperty, padding),
        To(Control.HorizontalContentAlignmentProperty, HorizontalAlignment.Center),
        To(Control.VerticalContentAlignmentProperty, VerticalAlignment.Center),
        To(FrameworkElement.FocusVisualStyleProperty, Focus(radius)));

    private static Style FilledButton(string fill, string text)
    {
        var tree = Part(typeof(Border), "body").Set(Border.CornerRadiusProperty, new CornerRadius(round))
            .Colour(Border.BackgroundProperty, fill).With(Content());
        var style = Clickable(36, new Thickness(20, 0, 20, 1), round);
        style.Setters.Add(ToTone(Control.ForegroundProperty, text));
        style.Setters.Add(To(Control.FontWeightProperty, FontWeights.SemiBold));
        style.Setters.Add(To(Control.TemplateProperty, Template(typeof(Button), tree,
            When(UIElement.IsMouseOverProperty, true, To(UIElement.OpacityProperty, 0.86, "body")),
            When(ButtonBase.IsPressedProperty, true, To(UIElement.OpacityProperty, 0.72, "body")),
            When(UIElement.IsEnabledProperty, false, To(UIElement.OpacityProperty, 0.32, "body")))));
        return style;
    }

    private static Style PlainButton()
    {
        // Two layers: the tint of the hover state lies on top of the surface.
        var tree = Part(typeof(Border), "body").Set(Border.CornerRadiusProperty, new CornerRadius(round))
            .Set(Border.BorderThicknessProperty, new Thickness(1))
            .Colour(Border.BackgroundProperty, Tone.Surface).Colour(Border.BorderBrushProperty, Tone.Edge)
            .With(Part(typeof(Border), "tint").Set(Border.CornerRadiusProperty, new CornerRadius(round - 1))
                .Set(Border.BackgroundProperty, Brushes.Transparent).With(Content()));
        var style = Clickable(32, new Thickness(14, 0, 14, 1), round);
        style.Setters.Add(ToTone(Control.ForegroundProperty, Tone.Text));
        style.Setters.Add(To(Control.TemplateProperty, Template(typeof(Button), tree,
            When(UIElement.IsMouseOverProperty, true, ToTone(Border.BackgroundProperty, Tone.Hover, "tint")),
            When(ButtonBase.IsPressedProperty, true, ToTone(Border.BackgroundProperty, Tone.Pressed, "tint")),
            When(UIElement.IsEnabledProperty, false, To(UIElement.OpacityProperty, 0.4, "body")))));
        return style;
    }

    private static Style LinkButton()
    {
        // The background catches clicks between the letters.
        var tree = Part(typeof(Border), "body").Set(Border.BackgroundProperty, Brushes.Transparent).With(Content());
        var style = Clickable(24, new Thickness(0), 3);
        style.Setters.Add(ToTone(Control.ForegroundProperty, Tone.Muted));
        style.Setters.Add(To(FrameworkElement.CursorProperty, Cursors.Hand));
        style.Setters.Add(To(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Left));
        style.Setters.Add(To(Control.TemplateProperty, Template(typeof(Button), tree,
            When(ButtonBase.IsPressedProperty, true, To(UIElement.OpacityProperty, 0.6, "body")),
            When(UIElement.IsEnabledProperty, false, To(UIElement.OpacityProperty, 0.4, "body")))));
        style.Triggers.Add(When(UIElement.IsMouseOverProperty, true, ToTone(Control.ForegroundProperty, Tone.Text)));
        return style;
    }

    /// The buttons on the bar. Without a frame, and never with the focus.
    private static Style FloatButton(string fill, string text, string? hover)
    {
        var tree = Part(typeof(Border), "body").Set(Border.CornerRadiusProperty, new CornerRadius(14))
            .Colour(Border.BackgroundProperty, fill).With(Content());
        var style = Clickable(28, new Thickness(13, 0, 13, 1), 14);
        style.Setters.Add(ToTone(Control.ForegroundProperty, text));
        style.Setters.Add(To(Control.FontSizeProperty, 13.0));
        style.Setters.Add(To(Control.FontWeightProperty, FontWeights.SemiBold));
        style.Setters.Add(To(UIElement.FocusableProperty, false));
        style.Setters.Add(To(Control.TemplateProperty, Template(typeof(Button), tree,
            When(UIElement.IsMouseOverProperty, true, hover is null
                ? To(UIElement.OpacityProperty, 0.86, "body") : ToTone(Border.BackgroundProperty, hover, "body")),
            When(ButtonBase.IsPressedProperty, true, To(UIElement.OpacityProperty, 0.7, "body")))));
        return style;
    }


    // ------------------------------------------------------------ typing

    private static Style Input(Type type)
    {
        var tree = Part(typeof(Grid))
            .With(Part(typeof(Border), "body").Set(Border.CornerRadiusProperty, new CornerRadius(round))
                    .Set(Border.BorderThicknessProperty, new Thickness(1))
                    .Colour(Border.BackgroundProperty, Tone.Surface).Colour(Border.BorderBrushProperty, Tone.Edge)
                    .With(Part(typeof(ScrollViewer), "PART_ContentHost").Set(UIElement.FocusableProperty, false)
                        // The padding is handed on by the text box itself.
                        .From(FrameworkElement.VerticalAlignmentProperty, Control.VerticalContentAlignmentProperty)
                        .Set(ScrollViewer.HorizontalScrollBarVisibilityProperty, ScrollBarVisibility.Hidden)
                        .Set(ScrollViewer.VerticalScrollBarVisibilityProperty, ScrollBarVisibility.Hidden)),
                // A line of its own, so that nothing moves when it gets thicker.
                Part(typeof(Border), "ring").Set(Border.CornerRadiusProperty, new CornerRadius(round))
                    .Set(Border.BorderThicknessProperty, new Thickness(2)).Set(UIElement.IsHitTestVisibleProperty, false)
                    .Set(UIElement.VisibilityProperty, Visibility.Collapsed).Colour(Border.BorderBrushProperty, Tone.Text));
        var isPassword = type == typeof(PasswordBox);
        var style = Styled(type,
            To(FrameworkElement.MinHeightProperty, 36.0),
            To(Control.PaddingProperty, new Thickness(9, 6, 9, 7)),
            To(Control.VerticalContentAlignmentProperty, VerticalAlignment.Center),
            ToTone(Control.ForegroundProperty, Tone.Text),
            ToTone(isPassword ? PasswordBox.CaretBrushProperty : TextBoxBase.CaretBrushProperty, Tone.Text),
            ToTone(isPassword ? PasswordBox.SelectionBrushProperty : TextBoxBase.SelectionBrushProperty, Tone.Text),
            To(isPassword ? PasswordBox.SelectionOpacityProperty : TextBoxBase.SelectionOpacityProperty, 0.2),
            To(FrameworkElement.FocusVisualStyleProperty, null!),
            To(Control.TemplateProperty, Template(type, tree,
                When(UIElement.IsMouseOverProperty, true, ToTone(Border.BorderBrushProperty, Tone.Muted, "body")),
                When(UIElement.IsKeyboardFocusedProperty, true, To(UIElement.VisibilityProperty, Visibility.Visible, "ring")),
                When(UIElement.IsEnabledProperty, false, To(UIElement.OpacityProperty, 0.4, "body")))));
        if (isPassword) style.Setters.Add(To(PasswordBox.PasswordCharProperty, '\u2022'));
        return style;
    }

    // ------------------------------------------------------------ switch

    private static Style SwitchStyle()
    {
        var tree = Part(typeof(Border)).Set(Border.BackgroundProperty, Brushes.Transparent)
            .With(Part(typeof(Border), "track").Set(FrameworkElement.WidthProperty, 40.0).Set(FrameworkElement.HeightProperty, 20.0)
                .Set(Border.CornerRadiusProperty, new CornerRadius(10)).Set(Border.BorderThicknessProperty, new Thickness(1))
                .Colour(Border.BorderBrushProperty, Tone.Muted).Set(Border.BackgroundProperty, Brushes.Transparent)
                .With(Part(typeof(Ellipse), Switch.KnobName).Set(FrameworkElement.WidthProperty, 12.0).Set(FrameworkElement.HeightProperty, 12.0)
                    .Set(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Left)
                    .Set(FrameworkElement.MarginProperty, new Thickness(3, 0, 0, 0)).Colour(Shape.FillProperty, Tone.Muted)));
        return Styled(typeof(Switch),
            To(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center),
            To(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Right),
            To(FrameworkElement.FocusVisualStyleProperty, Focus(10)),
            To(Control.TemplateProperty, Template(typeof(Switch), tree,
                When(UIElement.IsMouseOverProperty, true, ToTone(Border.BackgroundProperty, Tone.Hover, "track")),
                When(ToggleButton.IsCheckedProperty, true, ToTone(Border.BackgroundProperty, Tone.Ink, "track"),
                    ToTone(Border.BorderBrushProperty, Tone.Ink, "track"), ToTone(Shape.FillProperty, Tone.OnInk, Switch.KnobName)),
                When(UIElement.IsEnabledProperty, false, To(UIElement.OpacityProperty, 0.4, "track")))));
    }

    // ------------------------------------------------------------ choice

    private static FrameworkElementFactory Shadowed(FrameworkElementFactory content, Thickness room) =>
        // The shadow belongs to an empty twin. On the menu itself it would
        // turn every letter into a picture.
        Part(typeof(Grid)).Set(FrameworkElement.MarginProperty, room)
            .With(Part(typeof(Border)).Set(Border.CornerRadiusProperty, new CornerRadius(8)).Colour(Border.BackgroundProperty, Tone.Surface)
                    .Set(UIElement.EffectProperty, Shadow(16, 4, 0.22)),
                Part(typeof(Border)).Set(Border.CornerRadiusProperty, new CornerRadius(8)).Colour(Border.BackgroundProperty, Tone.Surface)
                    .Colour(Border.BorderBrushProperty, Tone.Edge).Set(Border.BorderThicknessProperty, new Thickness(1))
                    .Set(Border.PaddingProperty, new Thickness(4)).With(content));

    public static DropShadowEffect Shadow(double blur, double depth, double opacity)
    {
        var shadow = new DropShadowEffect { BlurRadius = blur, ShadowDepth = depth, Direction = 270, Opacity = opacity, Color = Colors.Black };
        shadow.Freeze();
        return shadow;
    }

    private static FrameworkElementFactory Mark(Geometry shape, string? name = null) => Part(typeof(Path), name)
        .Set(Path.DataProperty, shape).Set(Shape.StrokeThicknessProperty, 1.2)
        .Set(Shape.StrokeStartLineCapProperty, PenLineCap.Round).Set(Shape.StrokeEndLineCapProperty, PenLineCap.Round)
        .Set(Shape.StrokeLineJoinProperty, PenLineJoin.Round).Set(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center)
        .Set(UIElement.IsHitTestVisibleProperty, false).Colour(Shape.StrokeProperty, Tone.Muted);

    private static Style Combo()
    {
        var face = Template(typeof(ToggleButton),
            Part(typeof(Border), "body").Set(Border.CornerRadiusProperty, new CornerRadius(round)).Set(Border.BorderThicknessProperty, new Thickness(1))
                .Colour(Border.BackgroundProperty, Tone.Surface).Colour(Border.BorderBrushProperty, Tone.Edge)
                .With(Part(typeof(Border), "tint").Set(Border.CornerRadiusProperty, new CornerRadius(round - 1)).Set(Border.BackgroundProperty, Brushes.Transparent)
                    .With(Mark(Icons.Down).Set(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Right)
                        .Set(FrameworkElement.MarginProperty, new Thickness(0, 1, 11, 0)))),
            When(UIElement.IsMouseOverProperty, true, ToTone(Border.BackgroundProperty, Tone.Hover, "tint")),
            When(ButtonBase.IsPressedProperty, true, ToTone(Border.BackgroundProperty, Tone.Pressed, "tint")));
        var tree = Part(typeof(Grid))
            .With(Part(typeof(ToggleButton)).Set(Control.TemplateProperty, face).Set(UIElement.FocusableProperty, false)
                    .Set(ButtonBase.ClickModeProperty, ClickMode.Press)
                    .Follow(ToggleButton.IsCheckedProperty, nameof(ComboBox.IsDropDownOpen)),
                Part(typeof(ContentPresenter)).Set(UIElement.IsHitTestVisibleProperty, false)
                    .From(ContentPresenter.ContentProperty, ComboBox.SelectionBoxItemProperty)
                    .From(ContentPresenter.ContentTemplateProperty, ComboBox.SelectionBoxItemTemplateProperty)
                    .Set(FrameworkElement.MarginProperty, new Thickness(12, 0, 32, 1))
                    .Set(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center),
                Part(typeof(Popup), "PART_Popup").Set(Popup.AllowsTransparencyProperty, true).Set(Popup.PlacementProperty, PlacementMode.Bottom)
                    .Set(Popup.HorizontalOffsetProperty, -16.0).Set(Popup.VerticalOffsetProperty, -8.0)
                    .Set(Popup.PopupAnimationProperty, PopupAnimation.Fade).Set(UIElement.FocusableProperty, false)
                    .Follow(Popup.IsOpenProperty, nameof(ComboBox.IsDropDownOpen))
                    .With(Shadowed(Part(typeof(ScrollViewer)).From(FrameworkElement.MaxHeightProperty, ComboBox.MaxDropDownHeightProperty)
                                .Set(ScrollViewer.VerticalScrollBarVisibilityProperty, ScrollBarVisibility.Auto)
                            .With(Part(typeof(ItemsPresenter))), new Thickness(16, 12, 16, 24))
                        .From(FrameworkElement.MinWidthProperty, FrameworkElement.ActualWidthProperty)));
        return Styled(typeof(ComboBox),
            To(FrameworkElement.MinHeightProperty, 32.0),
            To(ComboBox.MaxDropDownHeightProperty, 320.0),
            ToTone(Control.ForegroundProperty, Tone.Text),
            To(FrameworkElement.FocusVisualStyleProperty, Focus(round)),
            To(ScrollViewer.HorizontalScrollBarVisibilityProperty, ScrollBarVisibility.Disabled),
            To(Control.TemplateProperty, Template(typeof(ComboBox), tree,
                When(UIElement.IsEnabledProperty, false, To(UIElement.OpacityProperty, 0.4)))));
    }

    private static Style ComboItem()
    {
        var tree = Part(typeof(Border), "body").Set(Border.CornerRadiusProperty, new CornerRadius(4)).Set(Border.BackgroundProperty, Brushes.Transparent)
            .With(Content());
        return Styled(typeof(ComboBoxItem),
            To(FrameworkElement.MinHeightProperty, 32.0),
            To(Control.PaddingProperty, new Thickness(11, 0, 20, 1)),
            To(Control.VerticalContentAlignmentProperty, VerticalAlignment.Center),
            To(Control.HorizontalContentAlignmentProperty, HorizontalAlignment.Left),
            To(FrameworkElement.FocusVisualStyleProperty, null!),
            To(Control.TemplateProperty, Template(typeof(ComboBoxItem), tree,
                When(ListBoxItem.IsSelectedProperty, true, To(TextElement.FontWeightProperty, FontWeights.SemiBold)),
                When(ComboBoxItem.IsHighlightedProperty, true, ToTone(Border.BackgroundProperty, Tone.Hover, "body")))));
    }

    // ------------------------------------------------------------ tabs

    private static Style Tabs()
    {
        var tree = Part(typeof(DockPanel)).Set(DockPanel.LastChildFillProperty, true)
            .With(Part(typeof(StackPanel), "HeaderPanel").Set(DockPanel.DockProperty, Dock.Top).Set(StackPanel.OrientationProperty, Orientation.Horizontal)
                    .Set(Panel.IsItemsHostProperty, true).Set(FrameworkElement.MarginProperty, new Thickness(32, 8, 32, 0))
                    .Set(KeyboardNavigation.TabIndexProperty, 1),
                Part(typeof(Border)).Set(DockPanel.DockProperty, Dock.Top).Set(FrameworkElement.HeightProperty, 1.0).Colour(Border.BackgroundProperty, Tone.Line),
                Part(typeof(ContentPresenter), "PART_SelectedContentHost")
                    .From(ContentPresenter.ContentProperty, TabControl.SelectedContentProperty)
                    .Set(KeyboardNavigation.TabIndexProperty, 2)
                    .Set(KeyboardNavigation.TabNavigationProperty, KeyboardNavigationMode.Local));
        return Styled(typeof(TabControl),
            To(KeyboardNavigation.TabNavigationProperty, KeyboardNavigationMode.Local),
            To(UIElement.FocusableProperty, false),
            To(Control.TemplateProperty, Template(typeof(TabControl), tree)));
    }

    private static Style Tab()
    {
        var tree = Part(typeof(Grid)).Set(Panel.BackgroundProperty, Brushes.Transparent).Set(FrameworkElement.HeightProperty, 44.0)
            .With(Part(typeof(ContentPresenter)).From(ContentPresenter.ContentProperty, HeaderedContentControl.HeaderProperty)
                    // Only here: a page inherits from its tab.
                    .Set(TextElement.FontWeightProperty, FontWeights.SemiBold)
                    .Set(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center),
                Part(typeof(Border), "line").Set(FrameworkElement.HeightProperty, 2.0).Set(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Bottom)
                    .Set(UIElement.VisibilityProperty, Visibility.Hidden).Colour(Border.BackgroundProperty, Tone.Text));
        return Styled(typeof(TabItem),
            To(FrameworkElement.MarginProperty, new Thickness(0, 0, 24, 0)),
            ToTone(Control.ForegroundProperty, Tone.Muted),
            To(FrameworkElement.FocusVisualStyleProperty, Focus(3, 0)),
            To(Control.TemplateProperty, Template(typeof(TabItem), tree,
                When(UIElement.IsMouseOverProperty, true, ToTone(TextElement.ForegroundProperty, Tone.Text)),
                When(TabItem.IsSelectedProperty, true, ToTone(TextElement.ForegroundProperty, Tone.Text),
                    To(UIElement.VisibilityProperty, Visibility.Visible, "line")))));
    }

    // ------------------------------------------------------------ scrolling

    private static Style Bar()
    {
        ControlTemplate Make(Orientation orientation) => Template(typeof(ScrollBar),
            Part(typeof(SlimTrack), "PART_Track").Set(Track.OrientationProperty, orientation)
                .Set(Track.IsDirectionReversedProperty, orientation == Orientation.Vertical)
                .From(Track.MinimumProperty, RangeBase.MinimumProperty).From(Track.MaximumProperty, RangeBase.MaximumProperty)
                .From(Track.ViewportSizeProperty, ScrollBar.ViewportSizeProperty)
                .Follow(Track.ValueProperty, nameof(ScrollBar.Value)));

        var style = Styled(typeof(ScrollBar), To(FrameworkElement.WidthProperty, 12.0), To(FrameworkElement.MinWidthProperty, 0.0),
            To(Control.BackgroundProperty, Brushes.Transparent), To(Control.TemplateProperty, Make(Orientation.Vertical)));
        style.Triggers.Add(When(ScrollBar.OrientationProperty, Orientation.Horizontal,
            To(FrameworkElement.WidthProperty, double.NaN), To(FrameworkElement.HeightProperty, 12.0), To(FrameworkElement.MinHeightProperty, 0.0),
            To(Control.TemplateProperty, Make(Orientation.Horizontal))));
        return style;
    }

    /// A track cannot be filled by a template made in code: its parts are not
    /// children but properties. So this one brings them along.
    internal sealed class SlimTrack : Track
    {
        public SlimTrack()
        {
            Thumb = new Thumb { Template = grip };
            DecreaseRepeatButton = Side();
            IncreaseRepeatButton = Side();
        }

        protected override void OnPropertyChanged(DependencyPropertyChangedEventArgs change)
        {
            base.OnPropertyChanged(change);
            if (change.Property == OrientationProperty || change.Property == IsDirectionReversedProperty) Label();
        }

        private void Label()
        {
            var isVertical = Orientation == Orientation.Vertical;
            if (DecreaseRepeatButton is { } back) back.Command = isVertical ? ScrollBar.PageUpCommand : ScrollBar.PageLeftCommand;
            if (IncreaseRepeatButton is { } on) on.Command = isVertical ? ScrollBar.PageDownCommand : ScrollBar.PageRightCommand;
        }

        private static RepeatButton Side() => new() { Template = nothing, Focusable = false, IsTabStop = false };

        private static readonly ControlTemplate nothing =
            Template(typeof(RepeatButton), Part(typeof(Border)).Set(Border.BackgroundProperty, Brushes.Transparent));

        private static readonly ControlTemplate grip = Template(typeof(Thumb),
            Part(typeof(Border)).Set(Border.BackgroundProperty, Brushes.Transparent)
                .With(Part(typeof(Border), "grip").Set(Border.CornerRadiusProperty, new CornerRadius(3)).Set(UIElement.OpacityProperty, 0.35)
                    .Set(FrameworkElement.MarginProperty, new Thickness(3)).Colour(Border.BackgroundProperty, Tone.Text)),
            When(UIElement.IsMouseOverProperty, true, To(UIElement.OpacityProperty, 0.6, "grip")),
            When(Thumb.IsDraggingProperty, true, To(UIElement.OpacityProperty, 0.7, "grip")));
    }

    /// The bar lies over the content instead of pushing it aside.
    private static Style Scroller()
    {
        var tree = Part(typeof(Grid)).From(Panel.BackgroundProperty, Control.BackgroundProperty)
            .With(Part(typeof(ScrollContentPresenter), "PART_ScrollContentPresenter")
                    .From(ContentPresenter.ContentProperty, ContentControl.ContentProperty)
                    .From(ContentPresenter.ContentTemplateProperty, ContentControl.ContentTemplateProperty)
                    .From(ScrollContentPresenter.CanContentScrollProperty, ScrollViewer.CanContentScrollProperty)
                    .From(FrameworkElement.MarginProperty, Control.PaddingProperty),
                Part(typeof(ScrollBar), "PART_VerticalScrollBar").Set(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Right)
                    .Set(ScrollBar.OrientationProperty, Orientation.Vertical).Set(RangeBase.MinimumProperty, 0.0)
                    .From(RangeBase.MaximumProperty, ScrollViewer.ScrollableHeightProperty)
                    .From(ScrollBar.ViewportSizeProperty, ScrollViewer.ViewportHeightProperty)
                    .From(UIElement.VisibilityProperty, ScrollViewer.ComputedVerticalScrollBarVisibilityProperty)
                    .Follow(RangeBase.ValueProperty, nameof(ScrollViewer.VerticalOffset), BindingMode.OneWay),
                Part(typeof(ScrollBar), "PART_HorizontalScrollBar").Set(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Bottom)
                    .Set(ScrollBar.OrientationProperty, Orientation.Horizontal).Set(RangeBase.MinimumProperty, 0.0)
                    .From(RangeBase.MaximumProperty, ScrollViewer.ScrollableWidthProperty)
                    .From(ScrollBar.ViewportSizeProperty, ScrollViewer.ViewportWidthProperty)
                    .From(UIElement.VisibilityProperty, ScrollViewer.ComputedHorizontalScrollBarVisibilityProperty)
                    .Follow(RangeBase.ValueProperty, nameof(ScrollViewer.HorizontalOffset), BindingMode.OneWay));
        return Styled(typeof(ScrollViewer), To(UIElement.FocusableProperty, false), To(Control.TemplateProperty, Template(typeof(ScrollViewer), tree)));
    }

    // ------------------------------------------------------------ menus

    private static Style Menu()
    {
        var tree = Shadowed(Part(typeof(ScrollViewer)).Set(ScrollViewer.VerticalScrollBarVisibilityProperty, ScrollBarVisibility.Auto)
            .With(Part(typeof(ItemsPresenter)).Set(KeyboardNavigation.DirectionalNavigationProperty,
                KeyboardNavigationMode.Cycle)), new Thickness(16, 12, 16, 24));
        return Styled(typeof(ContextMenu),
            To(ContextMenu.HasDropShadowProperty, false),
            To(FrameworkElement.OverridesDefaultStyleProperty, true),
            To(Grid.IsSharedSizeScopeProperty, true),
            To(FrameworkElement.UseLayoutRoundingProperty, true),
            To(FrameworkElement.MinWidthProperty, 232.0),
            To(Control.FontFamilyProperty, Theme.TextFont), To(Control.FontSizeProperty, 14.0), To(Control.FontWeightProperty, FontWeights.Normal),
            ToTone(Control.ForegroundProperty, Tone.Text),
            To(Control.TemplateProperty, Template(typeof(ContextMenu), tree)));
    }

    private static Style MenuEntry()
    {
        var tree = Part(typeof(Border), "body").Set(Border.CornerRadiusProperty, new CornerRadius(4)).Set(Border.BackgroundProperty, Brushes.Transparent)
            .Set(FrameworkElement.HeightProperty, 32.0)
            .With(Part(typeof(Grid))
                .With(Mark(Icons.Tick, "tick").Set(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Left)
                        .Set(FrameworkElement.MarginProperty, new Thickness(10, 0, 0, 0)).Set(UIElement.VisibilityProperty, Visibility.Hidden)
                        .Colour(Shape.StrokeProperty, Tone.Text).Set(Shape.StrokeThicknessProperty, 1.5),
                    Part(typeof(ContentPresenter)).From(ContentPresenter.ContentProperty, HeaderedItemsControl.HeaderProperty)
                        .Set(FrameworkElement.MarginProperty, new Thickness(32, 0, 32, 1)).Set(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center),
                    Mark(Icons.Right, "more").Set(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Right)
                        .Set(FrameworkElement.MarginProperty, new Thickness(0, 0, 12, 0)).Set(UIElement.VisibilityProperty, Visibility.Collapsed),
                    Part(typeof(Popup), "PART_Popup").Set(Popup.AllowsTransparencyProperty, true).Set(Popup.PlacementProperty, PlacementMode.Right)
                        .Set(Popup.HorizontalOffsetProperty, -16.0).Set(Popup.VerticalOffsetProperty, -17.0).Set(UIElement.FocusableProperty, false)
                        .Set(Popup.PopupAnimationProperty, PopupAnimation.Fade)
                        .Follow(Popup.IsOpenProperty, nameof(MenuItem.IsSubmenuOpen), BindingMode.OneWay)
                        .With(Shadowed(Part(typeof(ScrollViewer)).Set(FrameworkElement.MaxHeightProperty, 480.0)
                            .Set(ScrollViewer.VerticalScrollBarVisibilityProperty, ScrollBarVisibility.Auto).With(Part(typeof(ItemsPresenter))),
                            new Thickness(16, 12, 16, 24)))));
        return Styled(typeof(MenuItem),
            To(FrameworkElement.OverridesDefaultStyleProperty, true),
            ToTone(Control.ForegroundProperty, Tone.Text),
            To(Control.TemplateProperty, Template(typeof(MenuItem), tree,
                When(MenuItem.IsHighlightedProperty, true, ToTone(Border.BackgroundProperty, Tone.Hover, "body")),
                When(MenuItem.IsCheckedProperty, true, To(UIElement.VisibilityProperty, Visibility.Visible, "tick")),
                When(MenuItem.RoleProperty, MenuItemRole.SubmenuHeader, To(UIElement.VisibilityProperty, Visibility.Visible, "more")),
                When(UIElement.IsEnabledProperty, false, To(UIElement.OpacityProperty, 0.4, "body")))));
    }

    private static Style MenuLine() => Styled(typeof(Separator),
        To(FrameworkElement.OverridesDefaultStyleProperty, true),
        To(UIElement.IsEnabledProperty, false),
        To(Control.TemplateProperty, Template(typeof(Separator), Part(typeof(Border)).Set(FrameworkElement.HeightProperty, 1.0)
            .Set(FrameworkElement.MarginProperty, new Thickness(-4, 4, -4, 4)).Colour(Border.BackgroundProperty, Tone.Line))));

    private static Style Tip()
    {
        var tree = Part(typeof(Border)).Set(Border.CornerRadiusProperty, new CornerRadius(4)).Set(Border.BorderThicknessProperty, new Thickness(1))
            .Set(Border.PaddingProperty, new Thickness(9, 5, 9, 6)).Colour(Border.BackgroundProperty, Tone.Surface).Colour(Border.BorderBrushProperty, Tone.Edge)
            .With(Part(typeof(ContentPresenter)).From(ContentPresenter.ContentProperty, ContentControl.ContentProperty));
        return Styled(typeof(ToolTip),
            To(FrameworkElement.OverridesDefaultStyleProperty, true),
            To(ToolTip.HasDropShadowProperty, false),
            To(FrameworkElement.MaxWidthProperty, 360.0),
            To(Control.FontFamilyProperty, Theme.TextFont), To(Control.FontSizeProperty, 12.0),
            ToTone(Control.ForegroundProperty, Tone.Text),
            To(Control.TemplateProperty, Template(typeof(ToolTip), tree)));
    }
}
