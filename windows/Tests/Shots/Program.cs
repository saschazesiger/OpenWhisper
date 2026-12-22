using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// Opens the real windows with made-up data and takes a picture of each, in
/// light and dark. The language comes from OPENWHISPER_LANG, so it takes one
/// run for each.
internal static class Program
{
    private const double dpi = 192;
    private static string folder = "";
    private static string? only;
    private static string suffix = "";

    [STAThread]
    private static int Main(string[] arguments)
    {
        if (arguments.Length is 0 or > 2)
        {
            Console.Error.WriteLine("Shots.exe <folder> [only names with this in them]");
            return 2;
        }
        folder = Path.GetFullPath(arguments[0]);
        only = arguments.Length > 1 ? arguments[1] : null;
        Directory.CreateDirectory(folder);
        // Before anything of the app is touched: it looks at this only once.
        Environment.SetEnvironmentVariable("OPENWHISPER_DEMO", "1");

        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Ui.Attach(app.Dispatcher);
        Theme.Forced = false;
        Theme.Install(app);
        WaveBars.FixedLevel = 0.62;

        foreach (var isDark in new[] { false, true })
        {
            Theme.Forced = isDark;
            Theme.Refresh();
            suffix = isDark ? "-dark" : "-light";
            Windows();
            Menu();
        }
        suffix = "";
        Floating();
        // Last, because nothing brings the entries back.
        History.Shared.Clear();
        foreach (var isDark in new[] { false, true })
        {
            Theme.Forced = isDark;
            Theme.Refresh();
            suffix = isDark ? "-dark" : "-light";
            Window("history-empty", window => window.Show(Section.History));
        }
        return 0;
    }

    // ------------------------------------------------------------ windows

    private static void Windows()
    {
        Window("history", window => window.Show(Section.History), window =>
            Find<EntryRow>(window).FirstOrDefault()?.ShowActions(true));
        Window("settings", window => window.Show(Section.Settings), window =>
            // The whole form, however long it is.
            window.Height = Find<SettingsPage>(window).First().ExtentHeight + 90);
        Window("connect", window => window.Show(Section.Connection));

        Setup("setup-connect", SetupStep.Connect, setup => setup.Form!.Pose("", false, false, null));
        Setup("setup-connect-ok", SetupStep.Connect, setup => setup.Form!.Pose(key, false, true, null));
        Setup("setup-connect-problem", SetupStep.Connect, setup =>
            setup.Form!.Pose(key, false, false, new ConnectionProblem(ProblemKind.GeminiKeyRefused, "API key not valid. Please pass a valid API key.")));
        Setup("setup-server", SetupStep.Connect, setup => setup.Form!.Pose("", true, false, null));
        Setup("setup-microphone", SetupStep.Microphone, setup => setup.Microphone!.Pose(false));
        Setup("setup-tryout", SetupStep.TryOut, _ => { });
    }

    private const string key = "not-a-key-only-dots-in-a-picture-000000";

    private static void Setup(string name, SetupStep step, Action<SetupFlow> pose) => Window(name, window =>
    {
        var setup = new SetupFlow(step, () => { });
        window.Content = setup;
        pose(setup);
    });

    private static void Window(string name, Action<MainWindow> fill, Action<MainWindow>? then = null)
    {
        if (!IsWanted(name)) return;
        var window = new MainWindow { WindowStartupLocation = WindowStartupLocation.Manual, Left = 40, Top = 20 };
        fill(window);
        window.Show();
        window.Activate();
        Wait(0.5);
        if (then is not null) { then(window); Wait(0.4); }
        Save(name, (FrameworkElement)VisualTreeHelper.GetChild(window, 0));
        window.Content = null;
        window.Close();
        Wait(0.05);
    }

    private static void Menu()
    {
        if (!IsWanted("tray-menu")) return;
        var menu = AppMenu.Build();
        menu.IsOpen = true;
        Wait(0.6);
        if (PresentationSource.FromVisual(menu) is HwndSource { RootVisual: FrameworkElement root }) Save("tray-menu", root);
        menu.IsOpen = false;
        Wait(0.2);
    }

    // ------------------------------------------------------------ the bar and the card

    private static void Floating()
    {
        const double taskbar = 48;
        var parts = new StageParts();
        parts.Lay(taskbar);
        parts.Bar.Margin = new Thickness(0, 0, 0, StageParts.Gap + taskbar);
        var dictation = Dictation.Shared;
        dictation.Changed += parts.Update;
        var desk = new Grid { Width = 680, Height = 400 };
        desk.Children.Add(Desktop(taskbar));
        desk.Children.Add(parts.Card);
        desk.Children.Add(parts.Bar);
        var window = new Window
        {
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, SizeToContent = SizeToContent.WidthAndHeight,
            Left = 40, Top = 20, Content = desk, FontFamily = Theme.TextFont, UseLayoutRounding = true,
        };
        window.Show();
        parts.Update();
        Wait(0.3);

        void Shot(string name, Phase phase, string text = "", string? final = null, Link link = Link.Live, double seconds = 7)
        {
            if (!IsWanted("stage-" + name)) return;
            dictation.Pose(Phase.Idle);
            Wait(0.05);
            dictation.Pose(phase, text, final, link, seconds);
            parts.Update();
            Wait(0.9);
            Save("stage-" + name, desk);
        }

        var half = Demo.Spoken.Substring(0, Demo.Spoken.IndexOf(' ', Demo.Spoken.Length * 6 / 10));
        var words = string.Join(" ", Demo.Entries().Select(entry => entry.Text.Replace("\n", " ")));
        Shot("idle", Phase.Idle);
        Shot("start", Phase.Listening(false));
        Shot("listening", Phase.Listening(false), half);
        Shot("handsfree", Phase.Listening(true), half);
        Shot("long", Phase.Listening(true), words, seconds: GeminiLive.LongestTake - 21);
        Shot("offline", Phase.Listening(false), half, link: Link.Interrupted);
        Shot("finishing", Phase.Finishing, Demo.Spoken);
        Shot("done", Phase.Done(new Receipt(18, "Slack", true)), Demo.Spoken, Demo.LastText);
        Shot("copied", Phase.Done(new Receipt(18, null, false)), Demo.Spoken, Demo.LastText);
        Shot("failed", Phase.Failed(new Failure(FailureKind.Offline)));
        Shot("short", Phase.Failed(new Failure(FailureKind.TooShort)));
        dictation.Pose(Phase.Idle);
        parts.Bar.Wake();
        Shot("hint", Phase.Idle);
        window.Close();
    }

    /// Something plain to float above.
    private static UIElement Desktop(double taskbar)
    {
        static Brush Grey(byte value) => new SolidColorBrush(Color.FromRgb(value, value, value));
        var lines = new StackPanel { Margin = new Thickness(40, 40, 40, 0) };
        foreach (var width in new[] { 180, 470, 440, 485, 455, 210 })
        {
            var isTitle = lines.Children.Count == 0;
            lines.Children.Add(new Border
            {
                Width = width, Height = isTitle ? 14 : 8, CornerRadius = new CornerRadius(4), Background = Grey((byte)(isTitle ? 205 : 230)),
                HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 0, 0, isTitle ? 22 : 13),
            });
        }
        return new Grid
        {
            Background = Grey(0xBC),
            Children =
            {
                new Border
                {
                    Margin = new Thickness(50, 28, 50, taskbar + 24), Background = Brushes.White, CornerRadius = new CornerRadius(8), Child = lines,
                    Effect = new DropShadowEffect { BlurRadius = 24, ShadowDepth = 6, Direction = 270, Opacity = 0.2 },
                },
                new Border { Height = taskbar, VerticalAlignment = VerticalAlignment.Bottom, Background = Grey(0xEE) },
            },
        };
    }

    // ------------------------------------------------------------ camera

    private static bool IsWanted(string name) => only is null || name.Contains(only);

    /// The windows go on living meanwhile: fonts, animations, focus.
    private static void Wait(double seconds)
    {
        var frame = new DispatcherFrame();
        Ui.After(seconds, () => frame.Continue = false);
        Dispatcher.PushFrame(frame);
    }

    private static void Save(string name, FrameworkElement what)
    {
        what.UpdateLayout();
        var picture = new RenderTargetBitmap((int)Math.Ceiling(what.ActualWidth * dpi / 96), (int)Math.Ceiling(what.ActualHeight * dpi / 96),
                                             dpi, dpi, PixelFormats.Pbgra32);
        picture.Render(what);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(picture));
        using var file = File.Create(Path.Combine(folder, name + suffix + ".png"));
        encoder.Save(file);
        Console.WriteLine($"drew {name}{suffix}");
    }

    private static IEnumerable<T> Find<T>(DependencyObject root) where T : DependencyObject
    {
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(root); index++)
        {
            var child = VisualTreeHelper.GetChild(root, index);
            if (child is T found) yield return found;
            foreach (var deeper in Find<T>(child)) yield return deeper;
        }
    }
}
