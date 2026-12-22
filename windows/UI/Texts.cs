using static OpenWhisper.Strings;

namespace OpenWhisper;

// What the app says when something goes wrong: what it is, and what to do.

/// For the card and the bar. The button leads to the place where it can be
/// put right.
internal sealed class FailureText
{
    public string Title { get; }
    public string Detail { get; }
    public string Button { get; }

    public FailureText(Failure failure) : this(failure, Preferences.Shared.UsesServer) { }

    public FailureText(Failure failure, bool usesServer)
    {
        var connection = Tr("Check connection", "Verbindung prüfen");
        var saved = Tr("Your recording is saved.", "Deine Aufnahme ist gesichert.");
        var sound = Tr("Sound settings", "Toneinstellungen");
        (Title, Detail, Button) = failure.Kind switch
        {
            FailureKind.NotSetUp => (
                Tr("Not set up yet", "Noch nicht eingerichtet"),
                Tr("OpenWhisper needs a key from Google. It is free and takes a minute.",
                   "OpenWhisper braucht einen Schlüssel von Google. Er ist gratis und in einer Minute geholt."),
                Tr("Set up", "Einrichten")),
            FailureKind.MicrophoneNotAllowed => (
                Tr("Windows blocks the microphone", "Windows sperrt das Mikrofon"),
                Tr("In the settings, allow desktop apps to use the microphone.",
                   "Erlaube in den Einstellungen Desktop-Apps den Zugriff auf das Mikrofon."),
                Tr("Open settings", "Einstellungen öffnen")),
            FailureKind.NoMicrophone => (
                Tr("No microphone found", "Kein Mikrofon gefunden"),
                Tr("Connect one, or choose it in the sound settings.", "Schliess eines an oder wähle es in den Toneinstellungen."),
                sound),
            FailureKind.MicrophoneFailed => (
                Tr("The microphone did not start", "Das Mikrofon ist nicht gestartet"),
                failure.Detail ?? "",
                sound),
            FailureKind.MicrophoneMuted => (
                Tr("The microphone is silent", "Das Mikrofon ist stumm"),
                Tr("Not a single sound arrived. It is probably muted, or the wrong one is selected.",
                   "Es kam kein einziger Ton an. Wahrscheinlich ist es stummgeschaltet oder das falsche ausgewählt."),
                sound),
            FailureKind.NothingHeard => (Tr("I heard nothing", "Ich habe nichts gehört"), "", ""),
            FailureKind.TooShort => (Tr("Hold the key while you speak, or tap twice", "Beim Sprechen halten oder zweimal tippen"), "", ""),
            FailureKind.KeyRefused => (
                usesServer ? Tr("LiteLLM refuses the key", "LiteLLM lehnt den Schlüssel ab") : Tr("Google refuses the key", "Google lehnt den Schlüssel ab"),
                Tr("It is wrong, expired, or not allowed for this model. ", "Er ist falsch, abgelaufen oder für dieses Modell nicht erlaubt. ") + saved,
                connection),
            FailureKind.RelayMissing => (
                Tr("The extension is missing on the server", "Auf dem Server fehlt die Erweiterung"),
                Tr("LiteLLM answers, but without openwhisper_live.py. ", "LiteLLM antwortet, aber ohne openwhisper_live.py. ") + saved,
                connection),
            FailureKind.Offline => (
                usesServer ? Tr("The server cannot be reached", "Der Server ist nicht erreichbar") : Tr("No connection", "Keine Verbindung"),
                saved,
                connection),
            FailureKind.Gemini => (
                usesServer ? Tr("Gemini refused the dictation", "Gemini hat das Diktat abgelehnt")
                           : Tr("Google refuses the dictation", "Google lehnt das Diktat ab"),
                Sentence(failure.Detail) + saved,
                connection),
            FailureKind.GoogleAway => usesServer
                ? (Tr("Your server does not reach Google", "Dein Server erreicht Google nicht"),
                   Tr("LiteLLM answers, but Gemini does not. Often this passes by itself. ",
                      "LiteLLM antwortet, Gemini aber nicht. Oft geht das von selbst vorbei. ") + saved,
                   connection)
                : (Tr("Google does not answer", "Google antwortet nicht"),
                   Tr("Often this passes by itself. ", "Oft geht das von selbst vorbei. ") + saved,
                   connection),
            FailureKind.Quota => (
                Tr("Google's quota is used up", "Das Kontingent bei Google ist aufgebraucht"),
                Tr("The free tier has limits per minute and per day. Try again later, or switch on billing in Google AI Studio. ",
                   "Das Gratiskontingent gilt pro Minute und pro Tag. Versuch es später nochmal oder aktiviere in Google AI Studio die Abrechnung. ") + saved,
                connection),
            FailureKind.NoText => (
                Tr("No text came back", "Es kam kein Text zurück"),
                Tr("You were heard, but Gemini sent nothing. Is the right language chosen? ",
                   "Du warst zu hören, aber Gemini hat nichts geschickt. Stimmt die gewählte Sprache? ") + saved,
                connection),
            FailureKind.ElevatedWindow => (
                Tr("This window takes no text", "Dieses Fenster nimmt keinen Text an"),
                Tr("It runs as administrator. The text is on the clipboard, paste it with Ctrl+V.",
                   "Es läuft als Administrator. Der Text liegt in der Zwischenablage, füg ihn mit Strg+V ein."),
                "OK"),
            FailureKind.ClipboardBusy => (
                Tr("The clipboard is in use", "Die Zwischenablage ist belegt"),
                Tr("Another app does not let go of it, so the text did not get there.",
                   "Eine andere App gibt sie nicht frei, darum kam der Text nicht an."),
                Tr("Copy", "Kopieren")),
            _ => (
                Tr($"The server reports error {failure.Status}", $"Der Server meldet Fehler {failure.Status}"),
                saved,
                connection),
        };
    }

    /// What Google says, cut to a readable length, with a full stop.
    private static string Sentence(string? words)
    {
        var text = Characters.Prefix((words ?? "").Trim(), 160).Trim();
        if (text.Length == 0) return "";
        return text[text.Length - 1] is '.' or '!' or '?' ? text + " " : text + ". ";
    }

    /// For lists and screen readers.
    public string Whole => Detail.Length == 0 ? Title : Title + ". " + Detail;
}

/// For the form with the key: what the check found.
internal static class ProblemText
{
    public static (string Title, string Detail) Of(ConnectionProblem problem, bool usesServer)
    {
        var said = problem.Detail is { Length: > 0 } words ? words : null;
        string After(string text) => said is null ? text : text + "\n" + said;
        const string port = "generativelanguage.googleapis.com";
        switch (problem.Kind)
        {
            case ProblemKind.BadAddress:
                return (Tr("This is not an address", "Das ist keine Adresse"),
                        Tr("It should look like https://litellm.example.com or http://192.168.1.20:4000.",
                           "Sie sollte aussehen wie https://litellm.example.com oder http://192.168.1.20:4000."));
            case ProblemKind.HostNotFound:
                return usesServer
                    ? (Tr("No server with this name", "Kein Server mit diesem Namen"),
                       Tr("Check the spelling. Does the server need a VPN?", "Prüfe die Schreibweise. Braucht der Server ein VPN?"))
                    : NoInternet();
            case ProblemKind.Certificate:
                return usesServer
                    ? (Tr("The certificate is not trusted", "Dem Zertifikat wird nicht vertraut"),
                       Tr("It is expired, made for another name, or self-signed. Install a valid one on the server, for example with Let's Encrypt.",
                          "Es ist abgelaufen, für einen anderen Namen ausgestellt oder selbst signiert. Installiere auf dem Server ein gültiges, zum Beispiel mit Let's Encrypt."))
                    : (Tr("The connection is not secure", "Die Verbindung ist nicht sicher"),
                       Tr("Something between this PC and Google reads along, for example a virus scanner or a company network. It has to let OpenWhisper through.",
                          "Etwas zwischen diesem PC und Google liest mit, zum Beispiel ein Virenscanner oder ein Firmennetz. Es muss OpenWhisper durchlassen."));
            case ProblemKind.NotEncrypted:
                return (Tr("This port does not speak https", "Dieser Port spricht kein https"),
                        Tr("LiteLLM itself only speaks http. In your own network start the address with http://. For access from outside, put a reverse proxy with a certificate in front.",
                           "LiteLLM selbst spricht nur http. Schreib die Adresse im eigenen Netz mit http:// am Anfang. Für Zugriff von aussen gehört ein Reverse Proxy mit Zertifikat davor."));
            case ProblemKind.Redirected:
                return (Tr("The server points to another address", "Der Server verweist auf eine andere Adresse"),
                        After(Tr("Enter the address where LiteLLM itself answers. If a login page stands in front of it, it has to let this app through. The server points to:",
                                 "Trag die Adresse ein, unter der LiteLLM selbst antwortet. Steht eine Anmeldeseite davor, muss sie diese App durchlassen. Der Server verweist auf:")));
            case ProblemKind.GeminiQuota:
                return (Tr("Google's quota is used up", "Das Kontingent bei Google ist aufgebraucht"),
                        Tr("Everything is set up correctly. The free tier has limits per minute and per day. Try again later, or switch on billing in Google AI Studio.",
                           "Es ist alles richtig eingerichtet. Das Gratiskontingent gilt pro Minute und pro Tag. Versuch es später nochmal oder aktiviere in Google AI Studio die Abrechnung."));
            case ProblemKind.NoAnswer:
                return usesServer
                    ? (Tr("The server does not answer", "Der Server antwortet nicht"),
                       After(Tr("Is LiteLLM running, and is the port right (usually 4000)? A firewall may be in the way as well.",
                                "Läuft LiteLLM, und stimmt der Port (meist 4000)? Auch eine Firewall kann im Weg sein.")))
                    : NoInternet();
            case ProblemKind.NotLiteLLM:
                return (Tr("Something else answers there", "Dort antwortet etwas anderes"),
                        Tr($"A server is running at this address, but it is not LiteLLM (status {problem.Status}). Is a sub-path or a port missing?",
                           $"Unter dieser Adresse läuft ein Server, aber nicht LiteLLM (Status {problem.Status}). Fehlt ein Unterpfad oder ein Port?"));
            case ProblemKind.ServerError:
                return usesServer
                    ? (Tr($"The server reports error {problem.Status}", $"Der Server meldet Fehler {problem.Status}"),
                       Tr("LiteLLM is probably still starting or not running. Look at its log.",
                          "Wahrscheinlich startet LiteLLM noch oder läuft nicht. Ein Blick in sein Log hilft."))
                    : GoogleAway();
            case ProblemKind.KeyRefused:
                return usesServer
                    ? (Tr("LiteLLM refuses the key", "LiteLLM lehnt den Schlüssel ab"),
                       Tr($"Is it complete, still valid, and allowed for the model {GeminiLive.Model}? The Google key does not belong here.",
                          $"Ist er vollständig, noch gültig und für das Modell {GeminiLive.Model} erlaubt? Der Google-Schlüssel gehört nicht hierher.")
                       + (said is null ? "" : "\n" + Tr("LiteLLM says: ", "LiteLLM sagt: ") + said))
                    : KeyRefusedByGoogle(said);
            case ProblemKind.RelayMissing:
                return (Tr("The extension is missing", "Die Erweiterung fehlt"),
                        Tr("LiteLLM runs and accepts the key, but does not know openwhisper_live.py. “How to set it up” explains where the file goes.",
                           "LiteLLM läuft und akzeptiert den Schlüssel, kennt aber openwhisper_live.py nicht. «So richtest du ihn ein» erklärt, wohin die Datei gehört."));
            case ProblemKind.RelayOutdated:
                return (Tr("The extension is too old", "Die Erweiterung ist zu alt"),
                        Tr("Replace openwhisper_live.py on the server with the current one, then restart LiteLLM.",
                           "Ersetze openwhisper_live.py auf dem Server durch die aktuelle Datei und starte LiteLLM neu."));
            case ProblemKind.GeminiKeyMissing:
                return (Tr("The server has no Gemini key", "Dem Server fehlt der Gemini-Schlüssel"),
                        Tr("Set the variable GEMINI_API_KEY where LiteLLM runs, then restart it.",
                           "Setze dort, wo LiteLLM läuft, die Variable GEMINI_API_KEY und starte es neu."));
            case ProblemKind.GeminiKeyRefused:
                return usesServer
                    ? (Tr("Google refuses the Gemini key", "Google lehnt den Gemini-Schlüssel ab"),
                       After(Tr("Check GEMINI_API_KEY on the server. Google says:", "Prüfe GEMINI_API_KEY auf dem Server. Google sagt:")))
                    : KeyRefusedByGoogle(said);
            case ProblemKind.GeminiUnreachable:
                return usesServer
                    ? (Tr("The server does not reach Google", "Der Server erreicht Google nicht"),
                       After(Tr($"It needs outgoing access to {port}, port 443.", $"Er braucht ausgehenden Zugriff auf {port}, Port 443.")))
                    : GoogleAway();
            case ProblemKind.NoWebSocket:
                var status = problem.Status is { } number ? $" ({number})" : "";
                return usesServer
                    ? (Tr("WebSockets do not get through", "WebSockets kommen nicht durch"),
                       Tr($"Normal requests work, the live connection does not{status}. The reverse proxy in front of LiteLLM has to pass WebSockets on. “How to set it up” has the lines for nginx.",
                          $"Normale Anfragen gehen, die Live-Verbindung nicht{status}. Der Reverse Proxy vor LiteLLM muss WebSockets durchlassen. «So richtest du ihn ein» enthält die Zeilen für nginx."))
                    : (Tr("The live connection does not get through", "Die Live-Verbindung kommt nicht durch"),
                       Tr($"A company network or a virus scanner may block WebSockets to {port}{status}.",
                          $"Vielleicht sperrt ein Firmennetz oder ein Virenscanner WebSockets zu {port}{status}."));
            default:
                return (Tr("The live connection broke off", "Die Live-Verbindung brach ab"), said ?? Tr("Try again.", "Versuch es nochmal."));
        }
    }

    private static (string, string) NoInternet() =>
        (Tr("No connection to Google", "Keine Verbindung zu Google"),
         Tr("Is this PC online?", "Ist dieser PC online?"));

    private static (string, string) GoogleAway() =>
        (Tr("Google does not answer", "Google antwortet nicht"),
         Tr("Often this passes by itself. Try again in a moment.", "Oft geht das von selbst vorbei. Versuch es gleich nochmal."));

    private static (string, string) KeyRefusedByGoogle(string? said) =>
        (Tr("Google refuses this key", "Google lehnt diesen Schlüssel ab"),
         Tr("Copy it again in Google AI Studio, all of it, and paste it here.", "Kopier ihn in Google AI Studio nochmal vollständig und füg ihn hier ein.")
         + (said is null ? "" : "\n" + Tr("Google says: ", "Google sagt: ") + said));
}
