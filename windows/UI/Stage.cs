using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using Microsoft.Win32;
using static OpenWhisper.Strings;

namespace OpenWhisper;

// What floats above all other windows: the bar, and the card above it.
//
// Two windows, with one job each. The card is large, transparent and only for
// the eyes: every click passes through it. The bar takes clicks, but only
// where something is drawn. That is why the shadow of the bar lies in the
// other window, and why the waveform, which draws sixty times a second, has a
// small window to itself.

/// Always on top, never in front: neither of the two ever takes the keyboard
/// away from the app somebody is typing in.
internal abstract class FloatingWindow : Window
{
    private readonly bool isForEyesOnly;

    protected FloatingWindow(string title, bool isForEyesOnly)
    {
        this.isForEyesOnly = isForEyesOnly;
        Title = title;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        ShowActivated = false;
        Topmost = true;
        Focusable = false;
        FontFamily = Theme.TextFont;
        UseLayoutRounding = true;
        WindowStartupLocation = WindowStartupLocation.Manual;
        // Until it is placed it lies where nobody sees it.
        Left = Top = -10_000;
    }

    public IntPtr Handle { get; private set; }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        Handle = new WindowInteropHelper(this).Handle;
        Native.AddExtendedStyle(Handle, Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE | (isForEyesOnly ? Native.WS_EX_TRANSPARENT : 0));
        (PresentationSource.FromVisual(this) as HwndSource)?.AddHook(Refuse);
    }

    private static IntPtr Refuse(IntPtr window, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        // A screen reader that presses a button brings its window to the front,
        // against the wish of the window. The text would go nowhere then.
        if (message == Native.WM_ACTIVATE && ((long)wParam & 0xFFFF) != 0) Ui.Post(() => AppMenu.GiveBack(window));
        if (message != Native.WM_MOUSEACTIVATE) return IntPtr.Zero;
        handled = true;
        return new IntPtr(Native.MA_NOACTIVATE);
    }

    /// In real pixels, because between two screens of different scale nothing
    /// else means the same on both sides.
    public void Place(int x, int y, int width, int height)
    {
        const uint quietly = Native.SWP_NOACTIVATE | Native.SWP_NOOWNERZORDER;
        Native.SetWindowPos(Handle, Native.HWND_TOPMOST, x, y, width, height, quietly);
        // On the way to a screen of another scale WPF corrects the size
        // itself, and not always to the same pixel.
        Native.SetWindowPos(Handle, Native.HWND_TOPMOST, x, y, width, height, quietly);
    }
}

internal sealed class CardWindow : FloatingWindow
{
    public CardWindow() : base("OpenWhisper card", isForEyesOnly: true) { }
}

internal sealed class BarWindow : FloatingWindow
{
    public BarWindow() : base("OpenWhisper bar", isForEyesOnly: false) { }
}

/// Both parts with everything between them. The screenshots lay them on top
/// of each other in one picture.
internal sealed class StageParts
{
    public const double Width = 560;
    public const double CardRoom = 380;
    public const double BarRoom = 64;
    /// Between the bar and the taskbar.
    public const double Gap = 10;
    /// Below the bar, for its shadow.
    public const double Foot = 24;

    public CardView Card { get; } = new();
    public BarView Bar { get; } = new();

    /// Shadow of the bar, or none.
    public bool HasShadow { get; private set; }

    public StageParts()
    {
        Bar.Moved += Follow;
        Lay(Foot);
    }

    /// Foot: how far the window of the card reaches below the work area.
    public void Lay(double foot)
    {
        Bar.Margin = new Thickness(0, 0, 0, Gap);
        Card.PillShadow.Margin = new Thickness(0, 0, 0, Gap + foot);
        // The hands-free bar is the highest one, and the card keeps its place.
        Card.Lift = Gap + foot + 42 + 12;
    }

    public void Update()
    {
        Bar.Update();
        Card.Update();
        Follow();
    }

    private void Follow()
    {
        Card.PillShadow.Width = Bar.Pill.ActualWidth;
        Card.PillShadow.Height = Bar.Pill.ActualHeight;
        var wants = !Bar.IsLine;
        if (wants == HasShadow) return;
        HasShadow = wants;
        Motion.Fade(Card.PillShadow, wants ? 1 : 0, 120);
    }
}

internal sealed class Stage
{
    private readonly StageParts parts = new();
    private readonly CardWindow card = new();
    private readonly BarWindow bar = new();
    private readonly Dictation dictation = Dictation.Shared;
    // Windows calls it for as long as the app runs.
    private readonly Native.WinEventProc onForeground;
    private readonly IDisposable watching;
    private Phase announced = Phase.Idle;
    private bool isCovered;

    public Stage()
    {
        parts.Card.PillShadow.Opacity = 0;
        card.Content = parts.Card;
        bar.Content = parts.Bar;
        AutomationProperties.SetLiveSetting(bar, AutomationLiveSetting.Assertive);
        new WindowInteropHelper(card).EnsureHandle();
        new WindowInteropHelper(bar).EnsureHandle();
        parts.Bar.Repaired += Repair;
        parts.Bar.Moved += Adjust;
        parts.Card.Vanished += Adjust;
        bar.MouseRightButtonUp += (_, click) => { click.Handled = true; AppMenu.Open(); };

        dictation.Appearing += Move;
        dictation.Changed += Update;
        Preferences.Shared.Changed += _ => Ui.Post(Update);
        Theme.Changed += Update;

        // The bar belongs to the screen people are working on.
        onForeground = (_, _, window, _, _, _, _) =>
        {
            // Only for a moment, see `Refuse`.
            if (window == bar.Handle || window == card.Handle) { AppMenu.GiveBack(window); return; }
            AppMenu.Remember(window);
            AppMenu.Leave();
            if (!dictation.Phase.IsBusy) Move();
            Look();
        };
        AppMenu.Remember(Native.GetForegroundWindow());
        Native.SetWinEventHook(Native.EVENT_SYSTEM_FOREGROUND, Native.EVENT_SYSTEM_FOREGROUND, IntPtr.Zero, onForeground, 0, 0, Native.WINEVENT_OUTOFCONTEXT);
        SystemEvents.DisplaySettingsChanged += (_, _) => Ui.Post(() => { place = default; Move(); });
        SystemEvents.UserPreferenceChanged += (_, change) =>
        {
            // The taskbar has moved, or hides itself now.
            if (change.Category == UserPreferenceCategory.Desktop) Ui.Post(Move);
        };
        // A video can go full screen without another window coming to the front.
        watching = Ui.Every(2, Look);

        Move();
        Update();
    }

    public void Close()
    {
        watching.Dispose();
        card.Close();
        bar.Close();
    }

    // ------------------------------------------------------------ showing

    private void Update()
    {
        parts.Update();
        Adjust();
        Announce();
    }

    /// Shows the two windows as long as there is something in them. A hidden
    /// window costs nothing, not even memory on the graphics card.
    private void Adjust()
    {
        var isIdle = dictation.Phase.Kind == PhaseKind.Idle;
        var showsBar = !parts.Bar.IsHidden && !(isIdle && isCovered);
        var showsCard = parts.Card.IsShown || (showsBar && parts.HasShadow);
        var isNew = (showsCard && !card.IsVisible) || (showsBar && !bar.IsVisible);
        if (showsCard && !card.IsVisible) card.Show();
        // Not while the card is still fading away.
        if (!showsCard && card.IsVisible && isIdle && !parts.Card.IsFading) card.Hide();
        if (showsBar && !bar.IsVisible) bar.Show();
        if (!showsBar && bar.IsVisible) bar.Hide();
        // The bar lies on top of its own shadow, whichever came last.
        if (!isNew) return;
        Raise(card);
        Raise(bar);
    }

    private static void Raise(FloatingWindow window) =>
        Native.SetWindowPos(window.Handle, Native.HWND_TOPMOST, 0, 0, 0, 0, Native.SWP_NOMOVE | Native.SWP_NOSIZE | Native.SWP_NOACTIVATE | Native.SWP_NOOWNERZORDER);

    /// A film, a game or a presentation. Nobody wants a line across it.
    private void Look()
    {
        const int busy = 2, game = 3, presentation = 4;
        var covered = Native.SHQueryUserNotificationState(out var state) == 0 && state is busy or game or presentation;
        if (covered == isCovered) return;
        isCovered = covered;
        Adjust();
    }

    // ------------------------------------------------------------ place

    private (IntPtr Monitor, Native.RECT Work, Native.RECT Whole, uint Dpi) place;

    private void Move()
    {
        var front = Native.GetForegroundWindow();
        // The menu of the icon is open. Nobody has gone to another screen.
        if (front != IntPtr.Zero && front == AppMenu.Owner && place.Monitor != IntPtr.Zero) return;
        var monitor = Native.MonitorFromWindow(front, Native.IsOurs(front) || front != IntPtr.Zero
            ? Native.MONITOR_DEFAULTTONEAREST : Native.MONITOR_DEFAULTTOPRIMARY);
        var info = new Native.MONITORINFO { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<Native.MONITORINFO>() };
        if (!Native.GetMonitorInfoW(monitor, ref info)) return;
        var next = (monitor, info.rcWork, info.rcMonitor, Native.DpiOf(monitor));
        if (next.Equals(place)) return;
        place = next;

        var scale = next.Item4 / 96.0;
        int Pixels(double units) => (int)Math.Round(units * scale);
        var work = info.rcWork;
        var width = Pixels(StageParts.Width);
        var left = work.Left + (work.Right - work.Left - width) / 2;
        // The shadow may fall on the taskbar, but not on the screen below.
        var foot = Math.Min(Pixels(StageParts.Foot), Math.Max(0, info.rcMonitor.Bottom - work.Bottom));
        parts.Lay(foot / scale);
        card.Place(left, work.Bottom + foot - Pixels(StageParts.CardRoom), width, Pixels(StageParts.CardRoom));
        bar.Place(left, work.Bottom - Pixels(StageParts.BarRoom), width, Pixels(StageParts.BarRoom));
    }

    // ------------------------------------------------------------ words

    /// The button on a failure: leads to where it can be put right.
    private void Repair()
    {
        if (dictation.Phase.Failure is not { } failure) return;
        dictation.Dismiss();
        switch (failure.Kind)
        {
            case FailureKind.NotSetUp: MainWindow.StartSetup(SetupStep.Connect); break;
            case FailureKind.MicrophoneNotAllowed: MicrophoneAccess.OpenSettings(); break;
            case FailureKind.NoMicrophone:
            case FailureKind.MicrophoneFailed:
            case FailureKind.MicrophoneMuted: SoundSettings.Open(); break;
            case FailureKind.KeyRefused:
            case FailureKind.RelayMissing:
            case FailureKind.Offline:
            case FailureKind.Gemini:
            case FailureKind.GoogleAway:
            case FailureKind.Quota:
            case FailureKind.Server:
            case FailureKind.NoText: MainWindow.Open(Section.Connection); break;
            case FailureKind.ClipboardBusy: dictation.Copy(failure.Detail ?? ""); break;
        }
    }

    /// Who cannot see the card is told what is on it.
    private void Announce()
    {
        var phase = dictation.Phase;
        if (phase == announced) return;
        announced = phase;
        var text = phase switch
        {
            { Failure: { } failure } => new FailureText(failure).Whole,
            { Receipt: { Inserted: false } } => Tr("Copied. Paste with Ctrl V.", "Kopiert. Einfügen mit Strg V."),
            _ => null,
        };
        if (text is null || !AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged)) return;
        AutomationProperties.SetName(bar, text);
        (UIElementAutomationPeer.FromElement(bar) ?? UIElementAutomationPeer.CreatePeerForElement(bar))
            ?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }
}
