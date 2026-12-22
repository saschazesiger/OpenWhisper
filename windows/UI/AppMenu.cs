using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// The menu of the icon in the taskbar. The bar at the bottom has the same.
internal static class AppMenu
{
    /// What to do when somebody wants to quit.
    public static Action Quit { get; set; } = () => { };

    /// An invisible window that is in front while the menu is open.
    public static IntPtr Owner { get; set; }

    private static ContextMenu? open;

    /// Opens it where the pointer is.
    public static void Open()
    {
        if (open is not null) return;
        // One of our windows has to be in front while the menu is open, or a
        // click elsewhere would not close it. In front before it opens: a menu
        // that is brought forward itself loses the keyboard and closes again.
        // Afterwards the app from before gets its place back.
        var before = Native.GetForegroundWindow();
        if (Owner != IntPtr.Zero && !Native.IsOurs(before)) Native.SetForegroundWindow(Owner);
        var menu = Build();
        open = menu;
        menu.Placement = PlacementMode.MousePoint;
        menu.Closed += (_, _) =>
        {
            open = null;
            var now = Native.GetForegroundWindow();
            if (before != IntPtr.Zero && !Native.IsOurs(before) && (now == IntPtr.Zero || Native.IsOurs(now)) && MainWindow.Current?.IsActive != true)
                Native.SetForegroundWindow(before);
        };
        menu.IsOpen = true;
    }

    /// Another app came to the front.
    public static void Leave()
    {
        if (open is not null && !Native.IsOurs(Native.GetForegroundWindow())) open.IsOpen = false;
    }

    public static ContextMenu Build()
    {
        var preferences = Preferences.Shared;
        var dictation = Dictation.Shared;
        var menu = new ContextMenu();

        if (preferences.HasConnection)
            // The menu has to be gone first, or it would take the inserted text.
            Add(menu, dictation.Phase.IsListening ? Tr("Finish dictation", "Diktat beenden") : Tr("Start dictation", "Diktat beginnen"),
                () => Ui.After(0.15, () => dictation.Toggle()));
        else
            Add(menu, Tr("Set up OpenWhisper …", "OpenWhisper einrichten …"), () => MainWindow.StartSetup());
        if (dictation.LastText.Length > 0)
        {
            Add(menu, Tr("Copy last text", "Letzten Text kopieren"), () => Inserter.Copy(dictation.LastText)).ToolTip =
                new TextBlock { Text = Characters.Prefix(dictation.LastText, 300), TextWrapping = TextWrapping.Wrap };
        }
        menu.Items.Add(new Separator());

        var languages = new MenuItem { Header = Tr("Language", "Sprache") };
        void AddLanguage(string id, string name) =>
            Add(languages, name, () => preferences.Language = SpokenLanguage.Find(id)).IsChecked = preferences.Language.Id == id;
        AddLanguage("", Tr("Detect automatically", "Automatisch erkennen"));
        languages.Items.Add(new Separator());
        foreach (var language in SpokenLanguage.All) AddLanguage(language.Id, language.Name);
        menu.Items.Add(languages);
        Add(menu, Tr("Remove filler words", "Füllwörter entfernen"), () => preferences.Verbatim = !preferences.Verbatim).IsChecked = !preferences.Verbatim;
        Add(menu, Tr("Always show the bar", "Leiste immer zeigen"), () => preferences.ShowIdleBar = !preferences.ShowIdleBar).IsChecked = preferences.ShowIdleBar;
        Add(menu, Tr("Pause the key", "Taste pausieren"), () => preferences.HotkeyPaused = !preferences.HotkeyPaused).IsChecked = preferences.HotkeyPaused;

        menu.Items.Add(new Separator());
        Add(menu, Tr("Open OpenWhisper", "OpenWhisper öffnen"), () => MainWindow.Open(Section.History));
        Add(menu, Tr("Settings …", "Einstellungen …"), () => MainWindow.Open(Section.Settings));
        menu.Items.Add(new Separator());
        Add(menu, Tr("Quit OpenWhisper", "OpenWhisper beenden"), () => Quit());
        return menu;
    }

    private static MenuItem Add(ItemsControl to, string title, Action action)
    {
        var item = new MenuItem { Header = title };
        item.Click += (_, _) => action();
        to.Items.Add(item);
        return item;
    }
}
