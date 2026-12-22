using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using static OpenWhisper.Strings;

namespace OpenWhisper;

internal sealed class SettingsPage : ScrollViewer
{
    private const string help = "https://github.com/saschazesiger/OpenWhisper/blob/main/docs/TROUBLESHOOTING.md";

    private readonly Preferences preferences = Preferences.Shared;
    private readonly List<Row> rows = new();
    private readonly ComboBox microphones = Choice(Tr("Microphone", "Mikrofon"));
    private readonly TextBox vocabulary;
    private readonly ContentControl connection = new() { Focusable = false };
    private readonly ContentControl deletion = new() { Focusable = false };
    private IDisposable? saving;
    private bool isFilling;

    public SettingsPage()
    {
        // WPF looks for a style by the exact class.
        SetResourceReference(StyleProperty, typeof(ScrollViewer));
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
        vocabulary = new TextBox
        {
            TextWrapping = TextWrapping.Wrap,
            MaxHeight = 116,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            ContextMenu = Field.EditMenu(),
        };
        AutomationProperties.SetName(vocabulary, Tr("Your words", "Eigene Wörter"));
        // Kept while typing, a moment after the last letter.
        vocabulary.TextChanged += (_, _) =>
        {
            if (isFilling) return;
            saving?.Dispose();
            saving = Ui.After(0.8, KeepVocabulary);
        };
        vocabulary.LostKeyboardFocus += (_, _) => KeepVocabulary();

        var content = new StackPanel { MaxWidth = 640, Margin = new Thickness(32, 24, 32, 24) };
        content.Children.Add(Make.Group(
            Make.Row(Tr("Key", "Taste"), Tr("Hold it to speak, tap it twice for hands-free.", "Zum Sprechen halten, für freie Hände zweimal tippen."), new HotkeyPicker()),
            Make.Row(Tr("Language", "Sprache"), Tr("Naming it makes short sentences more reliable.", "Eine feste Sprache macht kurze Sätze zuverlässiger."), Languages()),
            Make.Row(Tr("Microphone", "Mikrofon"), null, microphones),
            Toggle(Tr("Remove filler words", "Füllwörter entfernen"), Tr("Off: every word exactly as spoken.", "Aus: jedes Wort genau wie gesprochen."),
                () => !preferences.Verbatim, on => preferences.Verbatim = !on),
            Words()));
        content.Children.Add(Make.Group(connection).At(0, 16));
        content.Children.Add(Make.Group(
            Toggle(Tr("Insert at the cursor", "Am Cursor einfügen"), Tr("Off: the text only goes to the clipboard.", "Aus: Der Text kommt nur in die Zwischenablage."),
                () => preferences.AutoPaste, on => preferences.AutoPaste = on),
            Toggle(Tr("Live text", "Live-Text"), Tr("Shows your words while you speak.", "Zeigt deine Worte, während du sprichst."),
                () => preferences.ShowCard, on => preferences.ShowCard = on),
            Toggle(Tr("Always show the bar", "Leiste immer zeigen"), Tr("Off: it only appears while you dictate.", "Aus: Sie erscheint nur beim Diktieren."),
                () => preferences.ShowIdleBar, on => preferences.ShowIdleBar = on),
            Toggle(Tr("Sounds", "Töne"), null, () => preferences.PlaySounds, on => preferences.PlaySounds = on),
            Toggle(Tr("Start with Windows", "Mit Windows starten"), null, () => Demo.IsOn || Autostart.IsEnabled, Autostart.Set),
            new UIElement[]
            {
                Toggle(Tr("Keep history", "Verlauf behalten"), Tr("On this PC only.", "Nur auf diesem PC."),
                    () => preferences.KeepHistory, on => preferences.KeepHistory = on),
                deletion,
            }.Stack()).At(0, 16));
        content.Children.Add(Bottom());
        Content = content;

        microphones.SelectionChanged += (_, _) =>
        {
            if (!isFilling && microphones.SelectedItem is Option option) preferences.Microphone = option.Id;
        };
        Fill();
        ListMicrophones();

        this.WhileLoaded(() =>
        {
            preferences.Changed += PreferenceChanged;
            History.Shared.Changed += ShowDeletion;
            Recorder.MicrophonesChanged += MicrophonesChanged;
            Fill();
        }, () =>
        {
            preferences.Changed -= PreferenceChanged;
            History.Shared.Changed -= ShowDeletion;
            Recorder.MicrophonesChanged -= MicrophonesChanged;
            KeepVocabulary();
        });
    }

    private void PreferenceChanged(string name) => Ui.Post(Fill);
    private void MicrophonesChanged() => Ui.Post(ListMicrophones);

    private void Fill()
    {
        foreach (var row in rows) row.Refresh?.Invoke();
        ShowConnection();
        ShowDeletion();
        if (vocabulary.IsKeyboardFocusWithin) return;
        isFilling = true;
        var words = Vocabulary.Text(preferences.Vocabulary);
        if (vocabulary.Text != words) vocabulary.Text = words;
        isFilling = false;
    }

    private Row Toggle(string title, string? text, Func<bool> get, Action<bool> set)
    {
        var row = Make.Toggle(title, text, get, set);
        rows.Add(row);
        return row;
    }

    // ------------------------------------------------------------ choices

    /// An entry of a list.
    private sealed record Option(string Id, string Name)
    {
        public override string ToString() => Name;
    }

    private static ComboBox Choice(string name)
    {
        var box = new ComboBox { Width = 212 };
        AutomationProperties.SetName(box, name);
        // The wheel moves the page. A closed list that has the focus would
        // take the next entry instead, and nobody would notice.
        box.PreviewMouseWheel += (_, wheel) =>
        {
            if (box.IsDropDownOpen) return;
            wheel.Handled = true;
            (box.Parent as UIElement)?.RaiseEvent(
                new MouseWheelEventArgs(wheel.MouseDevice, wheel.Timestamp, wheel.Delta) { RoutedEvent = MouseWheelEvent });
        };
        return box;
    }

    private ComboBox Languages()
    {
        var box = Choice(Tr("Language", "Sprache"));
        box.Items.Add(new Option("", Tr("Detect automatically", "Automatisch erkennen")));
        foreach (var language in SpokenLanguage.All) box.Items.Add(new Option(language.Id, language.Name));
        void Select() => box.SelectedItem = box.Items.Cast<Option>().FirstOrDefault(option => option.Id == preferences.Language.Id);
        Select();
        box.SelectionChanged += (_, _) =>
        {
            if (box.SelectedItem is Option option && option.Id != preferences.Language.Id) preferences.Language = SpokenLanguage.Find(option.Id);
        };
        void Follow(string name) => Ui.Post(Select);
        box.WhileLoaded(() => { preferences.Changed += Follow; Select(); }, () => preferences.Changed -= Follow);
        return box;
    }

    /// Asking every device for its name can take a moment, so not here.
    private async void ListMicrophones()
    {
        ShowMicrophones(Array.Empty<Microphone>(), isComplete: false);
        if (Demo.IsOn) return;
        ShowMicrophones(await Task.Run(Recorder.Microphones), isComplete: true);
    }

    private void ShowMicrophones(IReadOnlyList<Microphone> found, bool isComplete)
    {
        isFilling = true;
        microphones.Items.Clear();
        microphones.Items.Add(new Option("", Tr("Automatic", "Automatisch")));
        foreach (var microphone in found) microphones.Items.Add(new Option(microphone.Id, microphone.Name));
        var chosen = preferences.Microphone;
        if (chosen.Length > 0 && found.All(microphone => microphone.Id != chosen))
            microphones.Items.Add(new Option(chosen, isComplete ? Tr("Not connected", "Nicht verbunden") : "…"));
        microphones.SelectedItem = microphones.Items.Cast<Option>().First(option => option.Id == chosen);
        isFilling = false;
    }

    // ------------------------------------------------------------ words

    private FrameworkElement Words()
    {
        var stack = new StackPanel { Margin = new Thickness(16, 10, 16, 16) };
        stack.Children.Add(Make.Text(Tr("Your words", "Eigene Wörter")));
        stack.Children.Add(Make.Small(Tr("Names and terms that should be spelled right, separated by commas.",
                                         "Namen und Begriffe, die richtig geschrieben werden sollen, mit Komma getrennt.")));
        stack.Children.Add(vocabulary.At(0, 8));
        return stack;
    }

    private void KeepVocabulary()
    {
        saving?.Dispose();
        saving = null;
        var words = Vocabulary.Parse(vocabulary.Text);
        if (!words.SequenceEqual(preferences.Vocabulary)) preferences.Vocabulary = words;
    }

    // ------------------------------------------------------------ connection

    private void ShowConnection()
    {
        var name = !preferences.UsesServer ? "Google Gemini"
            : ServerAddress.Parse(preferences.Server) is { } address ? "LiteLLM, " + address.Host : "LiteLLM";
        var change = Make.Button(preferences.HasConnection ? Tr("Change", "Ändern") : Tr("Connect", "Verbinden"),
                                 () => MainWindow.Open(Section.Connection));
        AutomationProperties.SetName(change, Tr("Change the connection", "Verbindung ändern"));
        var state = !preferences.HasConnection ? Tr("Not connected yet", "Noch nicht verbunden")
            : preferences.IsVerified ? Tr("Connected", "Verbunden") : Tr("Not checked yet", "Noch nicht geprüft");
        connection.Content = Make.Row(name, state, change);
    }

    // ------------------------------------------------------------ history

    /// Texts, and recordings that never became one.
    private static int Saved => History.Shared.Entries.Count + History.Shared.Unsent.Count;

    private void ShowDeletion()
    {
        if (Saved == 0) { deletion.Content = null; return; }
        ShowDeletion(Make.Row(Tr("Delete history", "Verlauf löschen"), null, Make.Button(Tr("Delete …", "Löschen …"), AskForDeletion)));
    }

    /// Asked right where the button was. A box in the middle of the screen
    /// would be one more window.
    private void AskForDeletion()
    {
        var count = Saved;
        var no = Make.Button(Tr("Cancel", "Abbrechen"), ShowDeletion);
        var yes = Make.Button(Tr("Delete", "Löschen"), () => History.Shared.Clear());
        yes.SetResourceReference(ForegroundProperty, Tone.Bad);
        yes.Margin = new Thickness(8, 0, 0, 0);
        ShowDeletion(Make.Row(
            count == 1 ? Tr("Delete the dictation?", "Das Diktat löschen?") : Tr($"Delete all {count} dictations?", $"Alle {count} Diktate löschen?"),
            Tr("This cannot be undone.", "Das lässt sich nicht rückgängig machen."),
            new[] { no, yes }.Stack(Orientation.Horizontal)));
        no.Focus();
    }

    private void ShowDeletion(Row row) => deletion.Content = new UIElement[] { Make.Hairline(), row }.Stack();

    // ------------------------------------------------------------ footer

    private static FrameworkElement Bottom()
    {
        var line = new WrapPanel { Margin = new Thickness(0, 20, 0, 0), HorizontalAlignment = HorizontalAlignment.Center };
        var version = Make.Text("OpenWhisper " + Runtime.Version, 12, Tone.Muted);
        version.VerticalAlignment = VerticalAlignment.Center;
        Button? copy = null;
        copy = Make.Link(Tr("Copy diagnostics", "Diagnose kopieren"), async () =>
        {
            if (await Inserter.Copy(Log.Snapshot())) Make.SayBriefly(copy!, Tr("Copied", "Kopiert"));
        });
        line.Children.Add(version);
        line.Children.Add(Make.Link(Tr("Help", "Hilfe"), () => Links.Open(help)).At(24, 0));
        line.Children.Add(copy.At(24, 0));
        return line;
    }
}
