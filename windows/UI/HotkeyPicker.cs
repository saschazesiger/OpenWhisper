using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Threading;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// Shows the key, and takes the next one that is pressed as the new one.
internal sealed class HotkeyPicker : StackPanel
{
    private readonly Preferences preferences = Preferences.Shared;
    private readonly ContentControl shown = new() { Focusable = false, VerticalAlignment = VerticalAlignment.Center };
    private readonly Button button;
    private bool isWaiting;

    public HotkeyPicker()
    {
        Orientation = Orientation.Horizontal;
        button = Make.Button("", Press);
        button.Margin = new Thickness(12, 0, 0, 0);
        AutomationProperties.SetName(button, Tr("Change the key", "Taste ändern"));
        Children.Add(shown);
        Children.Add(button);
        Show();
        this.WhileLoaded(() => preferences.Changed += PreferenceChanged,
                         () => { preferences.Changed -= PreferenceChanged; Stop(); });
        // Whoever goes to another window has changed their mind.
        button.LostKeyboardFocus += (_, _) => { if (isWaiting) Stop(); };
    }

    private void PreferenceChanged(string name) => Ui.Post(Show);

    private void Show()
    {
        shown.Content = isWaiting
            ? Make.Text(Tr("Press the new key", "Drück die neue Taste"), 13, Tone.Muted)
            : Make.Cap(preferences.Hotkey.Label);
        button.Content = isWaiting ? Tr("Cancel", "Abbrechen") : Tr("Change", "Ändern");
    }

    private void Press()
    {
        if (isWaiting) { Stop(); return; }
        isWaiting = true;
        Show();
        button.Focus();
        HotkeyMonitor.Capture(hotkey =>
        {
            isWaiting = false;
            if (hotkey is not null) preferences.Hotkey = hotkey;
            Show();
        });
    }

    private void Stop()
    {
        if (!isWaiting) return;
        isWaiting = false;
        HotkeyMonitor.CancelCapture();
        Show();
    }
}
