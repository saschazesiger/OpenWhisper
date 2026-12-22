using System;
using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using static OpenWhisper.Strings;

namespace OpenWhisper;

internal enum Section { History, Settings, Connection }

/// The one window. Dictation works without it. Everything that is searched
/// or set lives here, and the setup.
internal sealed class MainWindow : Window
{
    /// The window while it is open.
    public static MainWindow? Current { get; private set; }

    public static void Open(Section? section = null)
    {
        var window = Current ??= new MainWindow();
        if (section is { } wanted)
        {
            // The setup has a step for the connection. For anything else it
            // makes room.
            if (window.Content is SetupFlow setup && wanted == Section.Connection) setup.Go(SetupStep.Connect);
            else window.Show(wanted);
        }
        window.BringToFront();
    }

    public static void StartSetup(SetupStep? step = null)
    {
        var window = Current ??= new MainWindow();
        if (window.Content is SetupFlow setup) { if (step is { } wanted) setup.Go(wanted); }
        else window.Place(new SetupFlow(step ?? SetupStep.Connect, () => window.Show(Section.History)));
        window.BringToFront();
    }

    public MainWindow()
    {
        Title = "OpenWhisper";
        Theme.Dress(this);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        MinWidth = 560;
        MinHeight = 480;
        Width = 640;
        // Small screens at a large scale have less than that.
        Height = Math.Max(MinHeight, Math.Min(640, SystemParameters.WorkArea.Height - 32));
        Show(Section.History);
    }

    private void BringToFront()
    {
        if (!IsVisible) Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }

    // ------------------------------------------------------------ screens

    public void Show(Section section)
    {
        if (section == Section.Connection) { Place(new ConnectPage(() => Show(Section.Settings))); return; }
        if (Content is TabbedPages open) open.Select(section); else Place(new TabbedPages(section));
    }

    private void Place(FrameworkElement screen)
    {
        Content = screen;
        if (IsVisible) Motion.Appear(screen);
        if (screen is IScreen { First: { } first })
            Dispatcher.BeginInvoke(DispatcherPriority.Input, new Action(() => { if (first.IsVisible) first.Focus(); }));
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        base.OnClosing(e);
        // Closed at the last step: everything needed is there. Before that,
        // the setup comes back at the next start.
        if (!e.Cancel && Content is SetupFlow setup) setup.Leave();
    }

    protected override void OnClosed(EventArgs e)
    {
        base.OnClosed(e);
        // The screens go as well: a closed window should not cost memory.
        Content = null;
        if (Current == this) Current = null;
    }

    protected override void OnPreviewKeyDown(KeyEventArgs e)
    {
        // The shortcut every window has, and the one browsers have for closing.
        if (e.Key == Key.W && Keyboard.Modifiers == System.Windows.Input.ModifierKeys.Control) { e.Handled = true; Close(); return; }
        base.OnPreviewKeyDown(e);
    }
}

/// A screen that knows where typing begins.
internal interface IScreen
{
    Control? First { get; }
}

/// History and settings, side by side.
internal sealed class TabbedPages : Grid
{
    private readonly TabControl tabs = new();

    public TabbedPages(Section section)
    {
        // The settings are only built when somebody looks at them.
        tabs.Items.Add(new TabItem { Header = Tr("History", "Verlauf"), Content = new HistoryPage() });
        var settings = new TabItem { Header = Tr("Settings", "Einstellungen") };
        tabs.Items.Add(settings);
        tabs.SelectionChanged += (_, change) =>
        {
            if (change.OriginalSource != tabs) return;
            if (settings.IsSelected) settings.Content ??= new SettingsPage();
            if (tabs.IsLoaded && tabs.SelectedContent is UIElement page) Motion.Appear(page);
        };
        Children.Add(tabs);
        Select(section);
    }

    public void Select(Section section) => tabs.SelectedIndex = section == Section.Settings ? 1 : 0;
}

/// The connection, opened from the settings. Escape goes back.
internal sealed class ConnectPage : DockPanel, IScreen
{
    private readonly ConnectForm form = new();

    public ConnectPage(Action back)
    {
        var done = Make.Button(Tr("Done", "Fertig"), back, Controls.Primary);
        void Follow() => done.IsEnabled = form.IsConnected;
        form.Changed += () =>
        {
            Follow();
            if (form.IsConnected) done.Focus();
        };
        Follow();
        var footer = new Footer(Make.Button(Tr("Back", "Zurück"), back), done);
        SetDock(footer, Dock.Bottom);
        Children.Add(footer);
        Children.Add(new Sheet(form));
        PreviewKeyDown += (_, key) =>
        {
            if (key.Key != Key.Escape) return;
            key.Handled = true;
            back();
        };
    }

    public Control? First => form.First;
}

/// One column of readable width in the middle, scrolling when it must.
internal sealed class Sheet : ScrollViewer
{
    public Sheet(FrameworkElement content, double width = 456, double top = 48)
    {
        // WPF looks for a style by the exact class.
        SetResourceReference(StyleProperty, typeof(ScrollViewer));
        content.MaxWidth = width;
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
        // The width is given, so that text decides about the height only.
        Content = new Border { Padding = new Thickness(32, top, 32, 32), Child = content };
    }
}

/// Back on the left, on on the right.
internal sealed class Footer : Border
{
    public Footer(Button? back, params Button[] forward)
    {
        BorderThickness = new Thickness(0, 1, 0, 0);
        SetResourceReference(BorderBrushProperty, Tone.Line);
        Padding = new Thickness(24, 14, 24, 14);
        var line = new DockPanel { LastChildFill = false, MinHeight = 36 };
        if (back is not null)
        {
            back.MinHeight = 36;
            DockPanel.SetDock(back, Dock.Left);
            line.Children.Add(back);
        }
        var right = forward.Stack(Orientation.Horizontal);
        for (var index = 1; index < forward.Length; index++) forward[index].Margin = new Thickness(12, 0, 0, 0);
        DockPanel.SetDock(right, Dock.Right);
        line.Children.Add(right);
        Child = line;
    }
}
