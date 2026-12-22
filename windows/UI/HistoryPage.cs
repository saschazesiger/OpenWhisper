using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// What was said. Above it one plain row for each thing that is missing.
internal sealed class HistoryPage : Grid
{
    /// With fewer entries, looking is faster than searching.
    private const int worthSearching = 8;

    private readonly Preferences preferences = Preferences.Shared;
    private readonly History history = History.Shared;
    private readonly StackPanel notices = new();
    private readonly ScrollViewer noticeRoom;
    private readonly Field search = new(Tr("Search", "Suchen"), Tr("Search", "Suchen"));
    private readonly EntryList list = new();
    private readonly ContentControl empty = new() { Focusable = false, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(32) };
    private IDisposable? watching;
    private bool wasBlocked;

    public HistoryPage()
    {
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition());
        // Many recordings without internet must not push the texts away.
        noticeRoom = new ScrollViewer { Content = notices, MaxHeight = 236, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        search.Margin = new Thickness(32, 20, 32, 0);
        search.MaxWidth = 640;
        SetRow(search, 1);
        SetRow(list, 2);
        SetRow(empty, 2);
        Children.Add(noticeRoom);
        Children.Add(search);
        Children.Add(list);
        Children.Add(empty);

        search.Edited += _ => FillList();
        PreviewKeyDown += Shortcut;
        this.WhileLoaded(() =>
        {
            preferences.Changed += PreferenceChanged;
            history.Changed += Fill;
            Dictation.Shared.Changed += FillNotices;
            watching = Ui.Every(2, WatchMicrophone);
            Fill();
        }, () =>
        {
            preferences.Changed -= PreferenceChanged;
            history.Changed -= Fill;
            Dictation.Shared.Changed -= FillNotices;
            watching?.Dispose();
        });
        Fill();
    }

    private void PreferenceChanged(string name) => Ui.Post(Fill);

    private void WatchMicrophone()
    {
        if (MicrophoneAccess.IsBlocked != wasBlocked) FillNotices();
    }

    private void Fill()
    {
        FillNotices();
        search.Visibility = history.Entries.Count > worthSearching ? Visibility.Visible : Visibility.Collapsed;
        if (search.Visibility != Visibility.Visible) search.Value = "";
        FillList();
    }

    private void FillList()
    {
        var found = history.Search(search.Value);
        list.Show(found);
        list.Visibility = found.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (found.Count > 0) empty.Content = null;
        else if (history.Entries.Count > 0) empty.Content = Centred(Make.Text(Tr("Nothing found", "Nichts gefunden"), 14, Tone.Muted));
        // Without a connection the instruction would be a lie.
        else empty.Content = preferences.HasConnection ? Centred(Make.Instruction(preferences.Hotkey.Label, 18, Tone.Text)) : null;
    }

    private static FrameworkElement Centred(FrameworkElement element)
    {
        element.HorizontalAlignment = HorizontalAlignment.Center;
        if (element is TextBlock text) text.TextAlignment = TextAlignment.Center;
        return element;
    }

    private void Shortcut(object sender, KeyEventArgs key)
    {
        if (search.Visibility != Visibility.Visible) return;
        if (key.Key == Key.F && Keyboard.Modifiers == System.Windows.Input.ModifierKeys.Control)
        {
            key.Handled = true;
            search.Input.Focus();
            search.Box?.SelectAll();
        }
        else if (key.Key == Key.Escape && search.Value.Length > 0)
        {
            key.Handled = true;
            search.Value = "";
            FillList();
        }
    }

    // ------------------------------------------------------------ notices

    private string shownNotices = "";
    private readonly Dictionary<string, string> problems = new();

    private void FillNotices()
    {
        wasBlocked = MicrophoneAccess.IsBlocked;
        // The dictation changes all the time. Only rebuild what looks different,
        // or a button would vanish under the finger.
        var now = string.Join("|", new[] { $"{preferences.HasConnection} {wasBlocked} {preferences.HotkeyPaused}" }
            .Concat(history.Unsent.Select(take => $"{take.Id} {Dictation.Shared.IsResending(take)} {(problems.TryGetValue(take.Id, out var text) ? text : "")}")));
        if (now == shownNotices) return;
        shownNotices = now;
        notices.Children.Clear();

        if (!preferences.HasConnection)
            Add(Tr("Not connected yet", "Noch nicht verbunden"), null, Make.Button(Tr("Connect", "Verbinden"), () => MainWindow.Open(Section.Connection)));
        if (wasBlocked)
            Add(Tr("Windows blocks the microphone", "Windows sperrt das Mikrofon"), null,
                Make.Button(Tr("Open settings", "Einstellungen öffnen"), MicrophoneAccess.OpenSettings));
        if (preferences.HotkeyPaused)
            Add(Tr("The key is paused", "Die Taste ist pausiert"), null, Make.Button(Tr("Resume", "Fortsetzen"), () => preferences.HotkeyPaused = false));
        foreach (var take in history.Unsent) AddUnsent(take);
        noticeRoom.Visibility = notices.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void Add(string title, string? text, FrameworkElement control)
    {
        var row = Make.Row(title, text, control);
        row.Margin = new Thickness(32, 4, 32, 4);
        notices.Children.Add(row);
        notices.Children.Add(Make.Hairline());
    }

    private void AddUnsent(UnsentTake take)
    {
        FrameworkElement control;
        if (Dictation.Shared.IsResending(take))
        {
            control = Make.Text(Tr("Sending …", "Wird gesendet …"), 14, Tone.Muted);
        }
        else
        {
            var send = Make.Button(Tr("Send again", "Nochmal senden"), () => Resend(take));
            var discard = Make.Link(Tr("Discard", "Verwerfen"), () => history.Discard(take), 14);
            discard.Margin = new Thickness(0, 0, 16, 0);
            control = new[] { discard, send }.Stack(Orientation.Horizontal);
        }
        var length = TimeSpan.FromSeconds(Math.Round(take.Duration));
        var spoken = FormattableString.Invariant($"{(int)length.TotalMinutes}:{length.Seconds:00}");
        var when = Dates.Moment(take.Date);
        Add(Tr("A dictation was not sent", "Ein Diktat wurde nicht gesendet"),
            problems.TryGetValue(take.Id, out var problem) ? problem
                : Tr($"{when}, {spoken} minutes. The recording is saved.", $"{when}, {spoken} Minuten. Die Aufnahme ist gesichert."), control);
    }

    private async void Resend(UnsentTake take)
    {
        problems.Remove(take.Id);
        var failure = await Dictation.Shared.Resend(take);
        if (failure is not null) problems[take.Id] = new FailureText(failure).Whole;
        FillNotices();
    }
}

/// Days and times as Windows writes them.
internal static class Dates
{
    private static readonly CultureInfo culture = Find();

    private static CultureInfo Find()
    {
        // The names of the days belong to the language of the app, the order
        // of day and month to the country.
        var own = CultureInfo.CurrentCulture;
        if ((own.TwoLetterISOLanguageName == "de") == IsGerman && (IsGerman || own.TwoLetterISOLanguageName == "en")) return own;
        return CultureInfo.GetCultureInfo(Tr("en-US", "de-CH"));
    }

    public static string Time(DateTime utc) => utc.ToLocalTime().ToString("t", culture);

    public static string Moment(DateTime utc) => Day(utc) + " " + Time(utc);

    public static string Day(DateTime utc)
    {
        var day = utc.ToLocalTime().Date;
        if (day == DateTime.Today) return Tr("Today", "Heute");
        if (day == DateTime.Today.AddDays(-1)) return Tr("Yesterday", "Gestern");
        return day.ToString("D", culture);
    }
}

// ---------------------------------------------------------------- List

/// Thousands of entries, of which only the visible ones exist as controls.
/// Arrow keys walk through them, Enter copies, Delete deletes, and the menu
/// key offers the rest.
internal sealed class EntryList : ListBox
{
    private sealed record DayName(string Text)
    {
        public override string ToString() => Text;
    }

    /// Long texts that were opened with a click.
    public HashSet<Guid> OpenEntries { get; } = new();

    public EntryList()
    {
        BorderThickness = new Thickness(0);
        Background = Brushes.Transparent;
        SelectionMode = SelectionMode.Single;
        SetValue(ScrollViewer.HorizontalScrollBarVisibilityProperty, ScrollBarVisibility.Disabled);
        SetValue(ScrollViewer.CanContentScrollProperty, true);
        VirtualizingPanel.SetIsVirtualizing(this, true);
        VirtualizingPanel.SetVirtualizationMode(this, VirtualizationMode.Recycling);
        VirtualizingPanel.SetScrollUnit(this, ScrollUnit.Pixel);
        AutomationProperties.SetName(this, Tr("History", "Verlauf"));
        // The space above and below scrolls along, because it belongs to the panel.
        var panel = new FrameworkElementFactory(typeof(VirtualizingStackPanel));
        panel.SetValue(MarginProperty, new Thickness(20, 4, 20, 24));
        panel.SetValue(MaxWidthProperty, 664.0);
        ItemsPanel = new ItemsPanelTemplate(panel);

        var scroller = new FrameworkElementFactory(typeof(ScrollViewer));
        scroller.SetValue(ScrollViewer.CanContentScrollProperty, true);
        scroller.SetValue(ScrollViewer.VerticalScrollBarVisibilityProperty, ScrollBarVisibility.Auto);
        scroller.SetValue(ScrollViewer.HorizontalScrollBarVisibilityProperty, ScrollBarVisibility.Disabled);
        scroller.AppendChild(new FrameworkElementFactory(typeof(ItemsPresenter)));
        Template = new ControlTemplate(typeof(ListBox)) { VisualTree = scroller };

        var place = new FrameworkElementFactory(typeof(ContentPresenter));
        var container = new Style(typeof(ListBoxItem));
        container.Setters.Add(new Setter(TemplateProperty, new ControlTemplate(typeof(ListBoxItem)) { VisualTree = place }));
        container.Setters.Add(new Setter(HorizontalContentAlignmentProperty, HorizontalAlignment.Stretch));
        container.Setters.Add(new Setter(FocusVisualStyleProperty, Controls.Focus(8, -2)));
        ItemContainerStyle = container;
        ItemTemplateSelector = new Selector();
    }

    private sealed class Selector : DataTemplateSelector
    {
        private readonly DataTemplate day = new() { VisualTree = new FrameworkElementFactory(typeof(DayRow)) };
        private readonly DataTemplate entry = new() { VisualTree = new FrameworkElementFactory(typeof(EntryRow)) };
        public override DataTemplate SelectTemplate(object item, DependencyObject container) => item is Entry ? entry : day;
    }

    public void Show(IReadOnlyList<Entry> entries)
    {
        var rows = new List<object>(entries.Count + 16);
        string? last = null;
        foreach (var entry in entries)
        {
            var day = Dates.Day(entry.Date);
            if (day != last) rows.Add(new DayName(day));
            last = day;
            rows.Add(entry);
        }
        // The same list again would scroll back to the top for nothing.
        if (ItemsSource is List<object> shown && shown.SequenceEqual(rows)) return;
        var chosen = SelectedIndex;
        var hadFocus = IsKeyboardFocusWithin;
        ItemsSource = rows;
        if (!hadFocus || chosen < 0 || rows.Count == 0) return;
        // Something was deleted. The next one takes its place.
        SelectedIndex = Math.Min(chosen, rows.Count - 1);
        UpdateLayout();
        (ItemContainerGenerator.ContainerFromIndex(SelectedIndex) as UIElement)?.Focus();
    }

    protected override void PrepareContainerForItemOverride(DependencyObject element, object item)
    {
        base.PrepareContainerForItemOverride(element, item);
        if (element is not ListBoxItem row) return;
        // The name of a day is not something one can choose.
        row.IsEnabled = item is Entry;
        AutomationProperties.SetName(row, item is Entry entry ? $"{entry.Text}, {EntryRow.Origin(entry)}" : item.ToString() ?? "");
        row.ContextMenu = item is Entry chosen ? EntryRow.Menu(chosen) : null;
    }

    protected override void ClearContainerForItemOverride(DependencyObject element, object item)
    {
        if (element is ListBoxItem row) row.ContextMenu = null;
        base.ClearContainerForItemOverride(element, item);
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (SelectedItem is Entry entry && IsKeyboardFocusWithin)
        {
            var copies = e.Key == Key.Enter || (e.Key == Key.C && Keyboard.Modifiers == System.Windows.Input.ModifierKeys.Control);
            if (copies) { _ = Inserter.Copy(entry.Text); e.Handled = true; return; }
            if (e.Key == Key.Delete) { History.Shared.Delete(entry); e.Handled = true; return; }
        }
        base.OnKeyDown(e);
    }
}

internal sealed class DayRow : Border
{
    public DayRow()
    {
        var text = Make.Text("", 13, Tone.Muted, isStrong: true);
        Padding = new Thickness(12, 22, 12, 6);
        Child = text;
        DataContextChanged += (_, _) => text.Text = DataContext?.ToString() ?? "";
    }
}

internal sealed class EntryRow : Border
{
    private const double lineHeight = 21;

    private readonly TextBlock text = Make.Text("");
    private readonly TextBlock origin = Make.Text("", 12, Tone.Muted);
    private readonly StackPanel actions = new() { Orientation = Orientation.Horizontal, Opacity = 0 };
    private readonly Button wording;
    private readonly Button copy;
    private Entry? entry;
    private bool showsWording;

    public EntryRow()
    {
        CornerRadius = new CornerRadius(8);
        Padding = new Thickness(12, 9, 12, 10);
        Background = Brushes.Transparent;
        text.LineHeight = lineHeight;
        text.TextTrimming = TextTrimming.CharacterEllipsis;
        origin.VerticalAlignment = VerticalAlignment.Center;

        wording = Make.Link("", SwapWording);
        copy = Make.Link(Tr("Copy", "Kopieren"), Copy);
        var delete = Make.Link(Tr("Delete", "Löschen"), () => { if (entry is not null) History.Shared.Delete(entry); });
        foreach (var button in new[] { wording, copy, delete })
        {
            // The keyboard has Enter, Delete and the menu key instead.
            button.Focusable = false;
            button.MinHeight = 22;
            button.Margin = new Thickness(16, 0, 0, 0);
            actions.Children.Add(button);
        }
        var line = new Grid { Margin = new Thickness(0, 2, 0, 0) };
        line.ColumnDefinitions.Add(new ColumnDefinition());
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(actions, 1);
        line.Children.Add(origin);
        line.Children.Add(actions);
        Child = new UIElement[] { text, line }.Stack();

        DataContextChanged += (_, _) => Fill();
        MouseLeftButtonUp += (_, click) => { if (!click.Handled) Unfold(); };
    }

    private HashSet<Guid>? Open => ItemsControl.ItemsControlFromItemContainer(TemplatedParentItem) is EntryList list ? list.OpenEntries : null;

    private DependencyObject? TemplatedParentItem
    {
        get
        {
            DependencyObject? above = this;
            while (above is not null and not ListBoxItem) above = VisualTreeHelper.GetParent(above);
            return above;
        }
    }

    private void Fill()
    {
        entry = DataContext as Entry;
        showsWording = false;
        ShowActions(false);
        Refresh();
    }

    private void Refresh()
    {
        if (entry is null) return;
        text.Text = showsWording ? entry.RawText ?? entry.Text : entry.Text;
        // Four lines say what it was. A click shows the rest.
        text.MaxHeight = showsWording || Open?.Contains(entry.Id) == true ? double.PositiveInfinity : 4 * lineHeight;
        origin.Text = Origin(entry);
        wording.Visibility = entry.RawText is null ? Visibility.Collapsed : Visibility.Visible;
        wording.Content = showsWording ? Tr("Cleaned up", "Bereinigt") : Tr("Wording", "Wortlaut");
    }

    public static string Origin(Entry entry) => entry.App is { Length: > 0 } app ? $"{Dates.Time(entry.Date)} · {app}" : Dates.Time(entry.Date);

    protected override void OnVisualParentChanged(DependencyObject oldParent)
    {
        base.OnVisualParentChanged(oldParent);
        Refresh();
    }

    private void Unfold()
    {
        if (entry is null || Open is not { } open) return;
        if (!open.Remove(entry.Id)) open.Add(entry.Id);
        Refresh();
    }

    private void SwapWording()
    {
        showsWording = !showsWording;
        Refresh();
    }

    private async void Copy()
    {
        if (entry is null) return;
        if (await Inserter.Copy(showsWording ? entry.RawText ?? entry.Text : entry.Text)) Make.SayBriefly(copy, Tr("Copied", "Kopiert"));
    }

    protected override void OnMouseEnter(MouseEventArgs e) { base.OnMouseEnter(e); ShowActions(true); }
    protected override void OnMouseLeave(MouseEventArgs e) { base.OnMouseLeave(e); ShowActions(false); }

    /// Also for the screenshots.
    public void ShowActions(bool on)
    {
        if (on) SetResourceReference(BackgroundProperty, Tone.Hover); else Background = Brushes.Transparent;
        actions.BeginAnimation(OpacityProperty, null);
        actions.Opacity = on ? 1 : 0;
        actions.IsHitTestVisible = on;
    }

    public static ContextMenu Menu(Entry entry)
    {
        var menu = new ContextMenu();
        void Add(string title, Action action)
        {
            var item = new MenuItem { Header = title };
            item.Click += (_, _) => action();
            menu.Items.Add(item);
        }
        Add(Tr("Copy", "Kopieren"), () => _ = Inserter.Copy(entry.Text));
        if (entry.RawText is { } raw) Add(Tr("Copy wording", "Wortlaut kopieren"), () => _ = Inserter.Copy(raw));
        menu.Items.Add(new Separator());
        Add(Tr("Delete", "Löschen"), () => History.Shared.Delete(entry));
        return menu;
    }
}
