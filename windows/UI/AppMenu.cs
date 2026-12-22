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

    /// The window somebody works in. That may be the one of this app.
    private static IntPtr last;

    /// Another window came to the front.
    public static void Remember(IntPtr window)
    {
        if (window != IntPtr.Zero && window != Owner && !FrontApp.IsTaskbar(window)) last = window;
    }

    /// The bar has been given the keyboard. It belongs to the window from
    /// before. Asked for more than once, because the news comes before the
    /// change is complete.
    public static void GiveBack(IntPtr bar, int attempts = 10)
    {
        if (Native.GetForegroundWindow() == bar && Win32.IsWindowVisible(last) && !Win32.IsIconic(last)
            && !Native.BringToFront(last) && attempts == 1) Log.Write("the bar could not give the keyboard back");
        if (attempts > 1) Ui.After(0.03, () => GiveBack(bar, attempts - 1));
    }

    /// Opens it where the pointer is.
    public static void Open()
    {
        if (open is not null) return;
        // One of our windows has to be in front while the menu is open, or a
        // click elsewhere would not close it. In front before it opens: a menu
        // that is brought forward itself loses the keyboard and closes again.
        // Afterwards the app from before gets its place back.
        var front = Native.GetForegroundWindow();
        // The click on the icon has put the taskbar in front already. Nobody
        // wants to dictate into that.
        var before = (front == IntPtr.Zero || FrontApp.IsTaskbar(front)) && Win32.IsWindowVisible(last) && !Win32.IsIconic(last) ? last : front;
        if (Owner != IntPtr.Zero && !Native.IsOurs(front)) Native.SetForegroundWindow(Owner);
        var menu = Build();
        open = menu;
        menu.Placement = PlacementMode.MousePoint;
        menu.Closed += (_, _) =>
        {
            open = null;
            var now = Native.GetForegroundWindow();
            if (before != IntPtr.Zero && (now == IntPtr.Zero || Native.IsOurs(now)) && MainWindow.Current?.IsActive != true)
                Native.BringToFront(before);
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
            Add(menu, Tr("Copy last text", "Letzten Text kopieren"), () => _ = Inserter.Copy(dictation.LastText)).ToolTip =
                new TextBlock { Text = Characters.Prefix(dictation.LastText, 300), TextWrapping = TextWrapping.Wrap };
        }
        menu.Items.Add(new Separator());

        var languages = new MenuItem { Header = Tr("Language", "Sprache") };
        void AddLanguage(string id, string name) =>
            AddSwitch(languages, name, preferences.Language.Id == id, _ => preferences.Language = SpokenLanguage.Find(id));
        AddLanguage("", Tr("Detect automatically", "Automatisch erkennen"));
        languages.Items.Add(new Separator());
        foreach (var language in SpokenLanguage.All) AddLanguage(language.Id, language.Name);
        menu.Items.Add(languages);
        AddSwitch(menu, Tr("Remove filler words", "Füllwörter entfernen"), !preferences.Verbatim, on => preferences.Verbatim = !on);
        AddSwitch(menu, Tr("Always show the bar", "Leiste immer zeigen"), preferences.ShowIdleBar, on => preferences.ShowIdleBar = on);
        AddSwitch(menu, Tr("Pause the key", "Taste pausieren"), preferences.HotkeyPaused, on => preferences.HotkeyPaused = on);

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

    /// Checkable, or a screen reader would not say whether it is on. And not
    /// by its click: a screen reader switches without one.
    private static void AddSwitch(ItemsControl to, string title, bool isOn, Action<bool> set)
    {
        var item = new MenuItem { Header = title, IsCheckable = true, IsChecked = isOn };
        item.Checked += (_, _) => set(true);
        item.Unchecked += (_, _) => set(false);
        to.Items.Add(item);
    }
}
