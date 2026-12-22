using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;

namespace OpenWhisper;

/// Everything the user can change. Written to settings.json at once, so a
/// crash never loses a setting. Changed on the UI thread only.
internal sealed class Preferences
{
    // Above `Shared`: C# fills static fields from top to bottom, and the
    // constructor already reads this file.
    private static readonly string file = AppFolder.File("settings.json");

    public static readonly Preferences Shared = new();

    /// With the name of the property.
    public event Action<string>? Changed;

    /// What the user has set. A default is not written down, so a later
    /// version may choose a better one.
    private readonly Dictionary<string, object?> stored;

    private bool usesServer, isVerified, hotkeyPaused, verbatim, setupDone;
    private bool autoPaste, keepHistory, showIdleBar, showCard, playSounds;
    private string server, microphone, apiKey, googleKey;
    private Hotkey hotkey;
    private SpokenLanguage language;
    private IReadOnlyList<string> vocabulary;

    // ---- Connection

    /// A LiteLLM server of one's own instead of a key from Google.
    public bool UsesServer { get => usesServer; set => Set(ref usesServer, value, value); }
    public string Server { get => server; set => Set(ref server, value, value); }
    /// The key for LiteLLM.
    public string ApiKey { get => apiKey; set => SetSecret(ref apiKey, value, Credentials.LiteLLM); }
    public string GoogleKey { get => googleKey; set => SetSecret(ref googleKey, value, Credentials.Gemini); }
    /// The connection that is stored now has passed the check.
    public bool IsVerified { get => isVerified; set => Set(ref isVerified, value, value); }

    // ---- Dictation

    public Hotkey Hotkey { get => hotkey; set => Set(ref hotkey, value, value.ToJson()); }
    public bool HotkeyPaused { get => hotkeyPaused; set => Set(ref hotkeyPaused, value, value); }
    public SpokenLanguage Language { get => language; set => Set(ref language, value, value.Id); }
    /// Every word exactly as spoken, instead of cleaned up.
    public bool Verbatim { get => verbatim; set => Set(ref verbatim, value, value); }
    public IReadOnlyList<string> Vocabulary
    {
        get => vocabulary;
        set
        {
            if (vocabulary.SequenceEqual(value)) return;
            var copy = value.ToArray();
            Set(ref vocabulary, copy, copy.Cast<object?>().ToList());
        }
    }
    /// The id of a microphone. Empty: the app chooses.
    public string Microphone { get => microphone; set => Set(ref microphone, value, value); }

    // ---- Result

    public bool AutoPaste { get => autoPaste; set => Set(ref autoPaste, value, value); }
    public bool KeepHistory { get => keepHistory; set => Set(ref keepHistory, value, value); }

    // ---- Appearance

    /// The small bar stays on screen while nothing happens.
    public bool ShowIdleBar { get => showIdleBar; set => Set(ref showIdleBar, value, value); }
    public bool ShowCard { get => showCard; set => Set(ref showCard, value, value); }
    public bool PlaySounds { get => playSounds; set => Set(ref playSounds, value, value); }

    public bool SetupDone { get => setupDone; set => Set(ref setupDone, value, value); }

    // ---- Where the voice goes

    public bool HasConnection => Target is not null;

    public Target? Target
    {
        get
        {
            if (!usesServer) return googleKey.Length > 0 ? new Target.Google(googleKey) : null;
            return apiKey.Length > 0 && ServerAddress.Parse(server) is { } address ? new Target.Server(address, apiKey) : null;
        }
    }

    // ------------------------------------------------------------ reading

    private Preferences()
    {
        stored = Load();
        server = Text("server");
        usesServer = Flag("usesServer", server.Length > 0);
        isVerified = Flag("isVerified", false);
        hotkey = Hotkey.FromJson(stored.TryGetValue("hotkey", out var key) ? key : null) ?? Hotkey.Default;
        hotkeyPaused = Flag("hotkeyPaused", false);
        language = stored.ContainsKey("language") ? SpokenLanguage.Find(Text("language")) : SpokenLanguage.OfSystem();
        verbatim = Flag("verbatim", false);
        vocabulary = stored.TryGetValue("vocabulary", out var words) && words is List<object?> list
            ? list.OfType<string>().ToArray() : Array.Empty<string>();
        microphone = Text("microphone");
        autoPaste = Flag("autoPaste", true);
        keepHistory = Flag("keepHistory", true);
        showIdleBar = Flag("showIdleBar", true);
        showCard = Flag("showCard", true);
        playSounds = Flag("playSounds", true);
        setupDone = Flag("setupDone", false);
        apiKey = Runtime.IsTest ? "" : Credentials.Read(Credentials.LiteLLM) ?? "";
        googleKey = Runtime.IsTest ? "" : Credentials.Read(Credentials.Gemini) ?? "";

        // The end-to-end test starts the real app without a user.
        if (Runtime.Variable("OPENWHISPER_GOOGLE_KEY") is { } google)
        {
            googleKey = google;
            usesServer = false;
        }
        if (Runtime.Variable("OPENWHISPER_SERVER") is { } address && Runtime.Variable("OPENWHISPER_KEY") is { } secret)
        {
            server = address;
            apiKey = secret;
            usesServer = true;
        }
        if (Demo.IsOn)
        {
            usesServer = false;
            googleKey = "demo-not-a-real-key";
            isVerified = true;
            setupDone = true;
            language = SpokenLanguage.Find(Strings.IsGerman ? "de-DE" : "en-US");
            vocabulary = Demo.Vocabulary;
        }
    }

    private static Dictionary<string, object?> Load()
    {
        if (Demo.IsOn || !File.Exists(file)) return new();
        try
        {
            if (Json.Parse(File.ReadAllText(file)) is Dictionary<string, object?> known) return known;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or FormatException) { }
        // Put aside, not overwritten: somebody may want to look at it.
        try
        {
            var aside = AppFolder.File("settings-unreadable.json");
            File.Delete(aside);
            File.Move(file, aside);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        Log.Write("the settings could not be read, starting with the defaults");
        return new();
    }

    private bool Flag(string name, bool otherwise) => stored.TryGetValue(name, out var value) && value is bool flag ? flag : otherwise;
    private string Text(string name) => stored.TryGetValue(name, out var value) && value is string text ? text : "";

    // ------------------------------------------------------------ writing

    private void Set<T>(ref T field, T value, object? json, [CallerMemberName] string name = "")
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        if (!Demo.IsOn)
        {
            stored[char.ToLowerInvariant(name[0]) + name.Substring(1)] = json;
            var text = Json.Write(stored);
            Disk.Write(file, () => text);
        }
        Changed?.Invoke(name);
    }

    private void SetSecret(ref string field, string value, string target, [CallerMemberName] string name = "")
    {
        if (field == value) return;
        field = value;
        if (!Runtime.IsTest && !Credentials.Write(target, value) && value.Length > 0) Log.Write("the key could not be stored");
        Changed?.Invoke(name);
    }
}
