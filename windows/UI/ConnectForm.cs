using System;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using static OpenWhisper.Strings;

namespace OpenWhisper;

/// Where the voice goes: to Google with a key of one's own, or to a LiteLLM
/// server. The same form in the setup and in the settings.
///
/// What is typed stays in the form until it is known to work, so opening the
/// settings and changing one's mind never costs a connection that worked.
internal sealed class ConnectForm : StackPanel
{
    private const string keyPage = "https://aistudio.google.com/apikey";
    private const string serverGuide = "https://github.com/saschazesiger/OpenWhisper/blob/main/litellm/README.md";
    /// Shorter than any key Google has given out so far. What is this long
    /// can be tried without asking.
    private const int keyLength = 35;

    /// The connection was found to work, or something was changed.
    public event Action? Changed;

    public bool IsConnected { get; private set; }
    public bool UsesServer { get; private set; }

    private readonly Preferences preferences = Preferences.Shared;
    private readonly TextBlock title = Make.Title("");
    private readonly TextBlock lead = Make.Lead("");
    private readonly StackPanel google = new() { Margin = new Thickness(0, 24, 0, 0) };
    private readonly StackPanel server = new() { Margin = new Thickness(0, 24, 0, 0) };
    private readonly Field googleKey = new(Tr("Google key", "Google-Schlüssel"), Tr("Paste the key here", "Schlüssel hier einfügen"), isSecret: true);
    private readonly Field address = new(Tr("Address", "Adresse"), "https://litellm.example.com");
    private readonly Field serverKey = new(Tr("LiteLLM key", "LiteLLM-Schlüssel"), "sk-...", isSecret: true);
    private readonly TextBlock warning = Make.Small(Tr(
        "Without https anyone on the way can read your key and hear your dictation.",
        "Ohne https kann unterwegs jeder deinen Schlüssel lesen und dein Diktat mithören."));
    private readonly Button check;
    private readonly StackPanel result = new() { Margin = new Thickness(0, 12, 0, 0) };
    private readonly TextBlock print = Make.Small("");
    private readonly Button swap;

    private int run;
    private bool isRunning;
    private IDisposable? waiting;
    private Window? window;

    public ConnectForm()
    {
        UsesServer = preferences.UsesServer;

        google.Children.Add(new StackPanel
        {
            Children = { Make.Button(Tr("Get a key", "Schlüssel holen"), () => Links.Open(keyPage)) },
            Orientation = Orientation.Horizontal,
        });
        google.Children.Add(googleKey.At(0, 16));

        warning.SetResourceReference(TextBlock.ForegroundProperty, Tone.Bad);
        warning.Margin = new Thickness(0, 6, 0, 0);
        check = Make.Button(Tr("Check", "Prüfen"), Check);
        var guide = Make.Link(Tr("How to set it up", "So richtest du ihn ein"), () => Links.Open(serverGuide), 13);
        guide.Margin = new Thickness(16, 0, 0, 0);
        server.Children.Add(Make.Text(Tr("Address", "Adresse"), 13));
        server.Children.Add(address.At(0, 6));
        server.Children.Add(warning);
        server.Children.Add(Make.Text(Tr("LiteLLM key", "LiteLLM-Schlüssel"), 13).At(0, 16));
        server.Children.Add(serverKey.At(0, 6));
        server.Children.Add(new[] { check, guide }.Stack(Orientation.Horizontal).At(0, 16));

        swap = Make.Link("", Swap, 13);
        AutomationProperties.SetLiveSetting(result, AutomationLiveSetting.Polite);
        foreach (var part in new UIElement[] { title, lead, google, server, result, print.At(0, 16), swap.At(0, 24) }) Children.Add(part);

        googleKey.Value = preferences.GoogleKey;
        address.Value = preferences.Server;
        serverKey.Value = preferences.ApiKey;
        googleKey.Edited += added => GoogleKeyEdited(added);
        address.Edited += _ => Edited();
        serverKey.Edited += _ => Edited();
        googleKey.Submitted += Check;
        address.Submitted += () => { if (serverKey.Value.Length == 0) serverKey.Input.Focus(); else Check(); };
        serverKey.Submitted += Check;
        this.WhileLoaded(() =>
        {
            window = Window.GetWindow(this);
            if (window is not null) window.Closing += Closing;
            // Stored, but not known to work: that is what this form is for.
            if (!Demo.IsOn && IsStored && !IsConnected) Check();
        }, () =>
        {
            if (window is not null) window.Closing -= Closing;
            Leave();
        });

        Fill();
    }

    /// Where typing should begin.
    public Control First => !UsesServer ? googleKey.Input : address.Value.Length == 0 ? address.Input : serverKey.Input;

    // ------------------------------------------------------------ what it shows

    private void Fill()
    {
        title.Text = UsesServer ? Tr("Connect to your server", "Mit deinem Server verbinden") : Tr("Connect to Google", "Mit Google verbinden");
        lead.Text = UsesServer
            ? Tr("OpenWhisper writes with Google's Gemini. Your own LiteLLM server passes everything on.",
                 "OpenWhisper schreibt mit Googles Gemini. Dein eigener LiteLLM-Server leitet alles weiter.")
            : Tr("OpenWhisper writes with Google's Gemini. You need a free key for it.",
                 "OpenWhisper schreibt mit Googles Gemini. Du brauchst dafür einen kostenlosen Schlüssel.");
        google.Visibility = UsesServer ? Visibility.Collapsed : Visibility.Visible;
        server.Visibility = UsesServer ? Visibility.Visible : Visibility.Collapsed;
        print.Text = UsesServer
            ? Tr("The key stays in Windows Credential Manager. The Google key stays on the server.",
                 "Der Schlüssel bleibt in der Windows-Anmeldeinformationsverwaltung. Der Google-Schlüssel bleibt auf dem Server.")
            : Tr("The key stays in Windows Credential Manager. On the free tier Google may use dictations to improve its products.",
                 "Der Schlüssel bleibt in der Windows-Anmeldeinformationsverwaltung. Im Gratiskontingent darf Google Diktate zur Verbesserung seiner Produkte nutzen.");
        swap.Content = UsesServer ? Tr("Use a Google key instead", "Stattdessen einen Google-Schlüssel verwenden")
                                  : Tr("Use my own LiteLLM server", "Meinen eigenen LiteLLM-Server verwenden");
        ShowWarning();
        // What was tested before needs no second test.
        IsConnected = preferences.IsVerified && IsStored;
        if (IsConnected) ShowSuccess();
        // The server has this button next to its fields.
        else if (!UsesServer && CanCheck) Show(Again(Tr("Check", "Prüfen")));
        else result.Children.Clear();
        check.IsEnabled = CanCheck;
    }

    /// What is in the fields is the connection in use.
    private bool IsStored => preferences.HasConnection && preferences.UsesServer == UsesServer
        && (UsesServer ? address.Value.Trim() == preferences.Server && serverKey.Value.Trim() == preferences.ApiKey
                       : googleKey.Value.Trim() == preferences.GoogleKey);

    private FrameworkElement Again(string text) => new[] { Make.Button(text, Check) }.Stack(Orientation.Horizontal);

    private void Swap()
    {
        run++;
        isRunning = false;
        UsesServer = !UsesServer;
        Fill();
        Motion.Appear(this);
        Changed?.Invoke();
        Dispatcher.BeginInvoke(DispatcherPriority.Input, new Action(() => First.Focus()));
    }

    private void ShowWarning() => warning.Visibility =
        ServerAddress.Parse(address.Value) is { IsEncrypted: false, IsLocal: false } ? Visibility.Visible : Visibility.Collapsed;

    private void ShowSuccess()
    {
        var tick = Icons.Draw(Icons.Tick, Tone.Good, 2);
        tick.Margin = new Thickness(0, 1, 9, 0);
        Show(new UIElement[] { tick, Make.Text(Tr("Connected", "Verbunden"), 14, isStrong: true) }.Stack(Orientation.Horizontal));
    }

    private void ShowProblem(ConnectionProblem problem)
    {
        var (head, detail) = ProblemText.Of(problem, UsesServer);
        Show(Make.Text(head, 14, Tone.Bad, isStrong: true), Make.Text(detail, 13, Tone.Muted).At(0, 3));
        // A key is checked by itself once, when it is pasted.
        if (!UsesServer) result.Children.Add(Again(Tr("Try again", "Nochmal versuchen")).At(0, 12));
    }

    private void Show(params UIElement[] parts)
    {
        // The button that was just pressed goes, the keyboard stays.
        if (result.IsKeyboardFocusWithin) First.Focus();
        result.Children.Clear();
        foreach (var part in parts) result.Children.Add(part);
        if (IsLoaded) Motion.Appear(result);
        // Read aloud without taking the focus away from the field.
        (UIElementAutomationPeer.FromElement(result) ?? UIElementAutomationPeer.CreatePeerForElement(result))
            ?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    // ------------------------------------------------------------ typing

    private bool CanCheck => !isRunning && (UsesServer ? address.Value.Trim().Length > 0 && serverKey.Value.Trim().Length > 0
                                                       : googleKey.Value.Trim().Length > 0);

    /// Typing makes the last result worthless.
    private void Edited()
    {
        run++;
        isRunning = false;
        waiting?.Dispose();
        IsConnected = false;
        result.Children.Clear();
        ShowWarning();
        check.IsEnabled = CanCheck;
        Changed?.Invoke();
    }

    /// A pasted key is tried at once, a typed one as soon as it could be
    /// complete and the fingers rest.
    private void GoogleKeyEdited(int added)
    {
        Edited();
        if (googleKey.Value.Trim().Length < keyLength) return;
        waiting = Ui.After(added >= keyLength - 5 ? 0.05 : 0.9, Check);
    }

    // ------------------------------------------------------------ the check

    private async void Check()
    {
        waiting?.Dispose();
        if (!CanCheck) return;
        var current = ++run;
        var usesServer = UsesServer;
        var key = (usesServer ? serverKey.Value : googleKey.Value).Trim();
        // Show the address the way it is really used.
        var typed = address.Value.Trim();
        if (usesServer && ServerAddress.Parse(typed) is { } clean) address.Value = typed = clean.Text;
        isRunning = true;
        IsConnected = false;
        check.IsEnabled = false;
        Show(Make.Text(Tr("Checking …", "Wird geprüft …"), 14, Tone.Muted));

        ConnectionProblem? problem;
        ServerAddress? answered = null;
        if (!Target.IsUsable(key))
        {
            // A space or a line break in the middle. No server would take it.
            problem = new ConnectionProblem(usesServer ? ProblemKind.KeyRefused : ProblemKind.GeminiKeyRefused);
        }
        else
        {
            var milliseconds = 0;
            // Away from this thread, which has a window to draw.
            (problem, milliseconds, answered) = await Task.Run(() => usesServer
                ? ConnectionCheck.Run(typed, key)
                : ConnectionCheck.Run(new Target.Google(key)));
            Log.Write(problem is null ? $"connection check: fine, {milliseconds} ms" : $"connection check: {problem}");
        }
        if (run != current) return;

        var wasStored = IsStored;
        isRunning = false;
        check.IsEnabled = true;
        if (answered is not null) address.Value = typed = answered.Text;
        if (problem is null || IsWorthKeeping(problem))
        {
            if (usesServer) { preferences.Server = typed; preferences.ApiKey = key; } else preferences.GoogleKey = key;
            preferences.UsesServer = usesServer;
            preferences.IsVerified = problem is null || problem.Kind == ProblemKind.GeminiQuota;
        }
        // With an empty quota everything is right, only not right now.
        IsConnected = problem is null || problem.Kind == ProblemKind.GeminiQuota;
        // It worked once and does not any more. Being offline says nothing.
        if (wasStored && !IsConnected && problem is { IsPassing: false }) preferences.IsVerified = false;
        if (problem is null) ShowSuccess(); else ShowProblem(problem);
        Changed?.Invoke();
    }

    /// Without internet the key may still be the right one. It is only kept
    /// where nothing better would be lost.
    private bool IsWorthKeeping(ConnectionProblem problem) => problem.Kind == ProblemKind.GeminiQuota
        || (!preferences.HasConnection && problem.IsPassing);

    // ------------------------------------------------------------ leaving

    private void Closing(object? sender, EventArgs e) => Leave();

    /// Whoever empties the field of a key and goes wants the key gone from
    /// this PC. Not on every keystroke: the field is also empty for a moment
    /// before the next key is pasted.
    private void Leave()
    {
        run++;
        isRunning = false;
        waiting?.Dispose();
        if (Demo.IsOn) return;
        var isGoogleGone = preferences.GoogleKey.Length > 0 && googleKey.Value.Trim().Length == 0;
        var isServerGone = preferences.ApiKey.Length > 0 && serverKey.Value.Trim().Length == 0;
        if (preferences.UsesServer ? isServerGone : isGoogleGone) preferences.IsVerified = false;
        if (isGoogleGone) preferences.GoogleKey = "";
        if (isServerGone) preferences.ApiKey = "";
    }

    // ------------------------------------------------------------ screenshots

    /// Freezes a moment. Null: nothing was typed yet.
    public void Pose(string key, bool usesServer, bool isConnected, ConnectionProblem? problem)
    {
        UsesServer = usesServer;
        Fill();
        googleKey.Value = key;
        if (!usesServer) { address.Value = ""; serverKey.Value = ""; }
        check.IsEnabled = CanCheck;
        IsConnected = isConnected;
        result.Children.Clear();
        if (isConnected) ShowSuccess(); else if (problem is not null) ShowProblem(problem);
        Changed?.Invoke();
    }
}
