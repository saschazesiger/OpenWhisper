using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using static OpenWhisper.Strings;

namespace OpenWhisper;

internal enum SetupStep { Connect, Microphone, TryOut }

/// The first minutes: one thing per step, and at the end the user has
/// dictated a sentence.
internal sealed class SetupFlow : DockPanel, IScreen
{
    private readonly Action finished;
    private readonly ContentControl place = new() { Focusable = false };
    private readonly Button back;
    private readonly Button later;
    private readonly Button next;
    private ConnectForm? form;
    private MicrophoneStep? microphone;
    private TryOut? tryOut;
    /// On, unless somebody says otherwise. The second time that may have
    /// happened already.
    private bool startsWithWindows = !Preferences.Shared.SetupDone || Demo.IsOn || Autostart.IsEnabled;

    public SetupStep Step { get; private set; }
    /// For the screenshots.
    public ConnectForm? Form => form;
    public MicrophoneStep? Microphone => microphone;

    public SetupFlow(SetupStep step, Action finished)
    {
        this.finished = finished;
        back = Make.Button(Tr("Back", "Zurück"), GoBack);
        later = Make.Button(Tr("Later", "Später"), GoOn);
        next = Make.Button("", GoOn, Controls.Primary);
        next.IsDefault = true;
        var footer = new Footer(back, later, next);
        SetDock(footer, Dock.Bottom);
        Children.Add(footer);
        Children.Add(place);
        Go(step);
    }

    public Control? First => Step switch
    {
        SetupStep.Connect => form?.First,
        SetupStep.TryOut => tryOut?.Box,
        _ => next,
    };

    // ------------------------------------------------------------ steps

    public void Go(SetupStep step)
    {
        Step = step;
        form = null;
        microphone = null;
        tryOut = null;
        FrameworkElement content;
        switch (step)
        {
            case SetupStep.Connect:
                form = new ConnectForm();
                form.Changed += () =>
                {
                    Adjust();
                    // The key is in and works: Enter is all that is left.
                    if (form?.IsConnected == true) Dispatcher.BeginInvoke(DispatcherPriority.Input, new Action(() => next.Focus()));
                };
                content = form;
                break;
            case SetupStep.Microphone:
                microphone = new MicrophoneStep();
                microphone.Changed += Adjust;
                content = microphone;
                break;
            default:
                tryOut = new TryOut(startsWithWindows, on => startsWithWindows = on);
                content = tryOut;
                break;
        }
        place.Content = new Sheet(content);
        if (IsVisible) Motion.Appear(place);
        Adjust();
        Dispatcher.BeginInvoke(DispatcherPriority.Input, new Action(() => First?.Focus()));
    }

    private void Adjust()
    {
        var isDone = Step switch
        {
            SetupStep.Connect => form?.IsConnected == true,
            SetupStep.Microphone => microphone?.IsAllowed == true,
            _ => true,
        };
        back.Visibility = Step == SetupStep.Connect ? Visibility.Collapsed : Visibility.Visible;
        // Windows knows more switches than an app can read. Nobody gets stuck.
        later.Visibility = Step == SetupStep.Microphone && !isDone ? Visibility.Visible : Visibility.Collapsed;
        next.IsEnabled = isDone;
        next.Content = Step == SetupStep.TryOut ? Tr("Done", "Fertig") : Tr("Continue", "Weiter");
    }

    private void GoOn()
    {
        switch (Step)
        {
            // Windows lets every app hear, unless somebody forbade it.
            case SetupStep.Connect: Go(MicrophoneAccess.IsBlocked ? SetupStep.Microphone : SetupStep.TryOut); break;
            case SetupStep.Microphone: Go(SetupStep.TryOut); break;
            default: Leave(); finished(); break;
        }
    }

    private void GoBack() => Go(Step == SetupStep.TryOut && MicrophoneAccess.IsBlocked ? SetupStep.Microphone : SetupStep.Connect);

    /// The window closes. At the last step that means: done.
    public void Leave()
    {
        if (Step != SetupStep.TryOut) return;
        Preferences.Shared.SetupDone = true;
        Autostart.Set(startsWithWindows);
    }
}

/// Only shown when the privacy settings of Windows forbid the microphone.
internal sealed class MicrophoneStep : StackPanel
{
    public event Action? Changed;
    public bool IsAllowed { get; private set; }

    private readonly ContentControl state = new() { Focusable = false };
    private IDisposable? watching;

    public MicrophoneStep()
    {
        Children.Add(Make.Title(Tr("Allow the microphone", "Mikrofon erlauben")));
        Children.Add(Make.Lead(Tr("Windows blocks it for desktop apps. OpenWhisper only listens while you dictate.",
                                  "Windows sperrt es für Desktop-Apps. OpenWhisper hört nur zu, während du diktierst.")));
        Children.Add(Make.Group(Make.Row(Tr("Microphone", "Mikrofon"),
            Tr("Switch on “Let desktop apps access your microphone”.", "Schalte «Desktop-Apps den Zugriff auf das Mikrofon erlauben» ein."),
            state)).At(0, 24));
        Show(!MicrophoneAccess.IsBlocked);
        // It ticks by itself when somebody comes back from the settings.
        this.WhileLoaded(() => watching = Ui.Every(1, Look), () => watching?.Dispose());
    }

    private void Look()
    {
        var isAllowed = !MicrophoneAccess.IsBlocked;
        if (isAllowed == IsAllowed) return;
        Show(isAllowed);
        Changed?.Invoke();
    }

    private void Show(bool isAllowed)
    {
        IsAllowed = isAllowed;
        if (isAllowed) state.Content = Icons.Draw(Icons.Tick, Tone.Good, 2);
        else state.Content = Make.Button(Tr("Open settings", "Einstellungen öffnen"), MicrophoneAccess.OpenSettings);
    }

    /// For the screenshots.
    public void Pose(bool isAllowed)
    {
        Show(isAllowed);
        Changed?.Invoke();
    }
}

/// The first dictation. The text box has the focus, so it lands there.
internal sealed class TryOut : StackPanel
{
    public TextBox Box { get; }

    private readonly Preferences preferences = Preferences.Shared;
    private readonly ContentControl lead = new() { Focusable = false, Margin = new Thickness(0, 6, 0, 0) };

    public TryOut(bool startsWithWindows, Action<bool> setStart)
    {
        Box = new TextBox
        {
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            Height = 136,
            FontSize = 15,
            Padding = new Thickness(12, 10, 12, 10),
            VerticalContentAlignment = VerticalAlignment.Top,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            ContextMenu = Field.EditMenu(),
        };
        System.Windows.Automation.AutomationProperties.SetName(Box, Tr("Try it", "Probier es aus"));
        Children.Add(Make.Title(Tr("Try it", "Probier es aus")));
        Children.Add(lead);
        Children.Add(Box.At(0, 24));
        Children.Add(Make.Group(
            Make.Row(Tr("Key", "Taste"), Tr("Tap it twice to keep your hands free.", "Zweimal tippen für freie Hände."), new HotkeyPicker()),
            Make.Toggle(Tr("Start with Windows", "Mit Windows starten"), null, () => startsWithWindows, setStart)).At(0, 24));
        ShowKey();
        this.WhileLoaded(() => preferences.Changed += PreferenceChanged, () => preferences.Changed -= PreferenceChanged);
    }

    private void PreferenceChanged(string name) => Ui.Post(ShowKey);
    private void ShowKey() => lead.Content = Make.Instruction(preferences.Hotkey.Label, 15, Tone.Muted);
}
