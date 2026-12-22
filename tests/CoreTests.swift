import Foundation

// Everything that needs neither a Mac nor a server: words, gestures,
// addresses, messages. Runs on macOS and on Linux.
//
//     ./tests/run-tests.sh
//
// With MOCK_SERVER set to an address where LiteLLM is running, the network
// scenarios run as well, and with MOCK_GOOGLE=1 the same without a server in
// between, against OPENWHISPER_GEMINI_BASE. See tests/network.sh.

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

func check(_ condition: Bool, _ description: String, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if condition { print("  ok    \(description)") }
    else {
        failures += 1
        print("  FAIL  \(description)\(detail().isEmpty ? "" : "  [\(detail())]")")
    }
}

func section(_ title: String) { print("\n\(title)") }

@main
enum CoreTests {
    static func main() async {
        let environment = ProcessInfo.processInfo.environment
        if environment["NETWORK_ONLY"] == nil { logic() }
        let key = environment["MOCK_KEY"]
        if environment["MOCK_GOOGLE"] == "1" {
            await network(.google(key: key ?? "test"))
        } else if let address = environment["MOCK_SERVER"] {
            if let server = ServerAddress(address) { await network(.server(server, key: key ?? "sk-test")) }
            else { check(false, "the address of the server") }
        }
        print("\n\(checks - failures)/\(checks) checks passed")
        exit(failures == 0 ? 0 : 1)
    }

    static func logic() {
        words()
        tidy()
        plausibility()
        addressesAtHome()
        gestures()
        addresses()
        messages()
        targets()
        vocabulary()
        turnText()
        cardLayout()
        waves()
        languages()
    }

    // ------------------------------------------------------------ words

    static func words() {
        section("Word identity")
        check(Words.split("  a  b\nc\n\n\nd ").map(\.breaks) == [0, 0, 1, 2], "line breaks are kept, at most one empty line")
        let chinese = Words.split("我们明天见。 OK 好的")
        check(chinese.map(\.text) == ["我", "们", "明", "天", "见。", "OK", "好", "的"], "Chinese is split into characters", "\(chinese)")
        check(chinese.map(\.isGlued) == [false, true, true, true, true, false, false, true], "which stay together")
        check(Tidy.preview("谢谢你") == "谢谢你" && Tidy.fillersRemoved("我们明天见。 OK 好的") == "我们明天见。 OK 好的", "and are put together again unchanged")
        check(Tidy.preview("um could you", english: true) == "could you" && Tidy.preview("um zehn Uhr") == "um zehn Uhr", "“um” is a filler in English only")
        check(Words.key("große") == Words.key("grosse"), "ß and ss are the same")
        check(Words.split("").isEmpty && Words.split(" \n ").isEmpty, "empty text has no words")

        var tracker = WordTracker()
        tracker.update(to: "kannst du bitte")
        let first = tracker.words.map(\.id)
        tracker.update(to: "Kannst du bitte das Meeting")
        check(Array(tracker.words.map(\.id).prefix(3)) == first, "growing text keeps its words")
        check(tracker.words[0].text == "Kannst", "a changed capital letter is still the same word")
        check(Set(tracker.words.map(\.id)).count == 5, "every word has its own id")

        tracker.update(to: "ähm also wir treffen uns am Dienstag nein am Mittwoch um zwei")
        let ids = Dictionary(tracker.words.map { (Words.key($0.text), $0.id) }, uniquingKeysWith: { first, _ in first })
        tracker.update(to: "Wir treffen uns am Mittwoch um 14 Uhr.")
        let after = Dictionary(tracker.words.map { (Words.key($0.text), $0.id) }, uniquingKeysWith: { first, _ in first })
        check(after["treffen"] == ids["treffen"] && after["mittwoch"] == ids["mittwoch"] && after["um"] == ids["um"],
              "cleaned text keeps the words that stayed")
        check(after["14"] != nil && !ids.values.contains(after["14"]!), "a new word gets a new id")

        tracker.update(to: "")
        check(tracker.words.isEmpty, "and can be emptied")

        // Ten minutes of speech must not make the card slow.
        var long = WordTracker()
        let text = (0..<1_600).map { "wort\($0)" }.joined(separator: " ")
        long.update(to: text)
        let start = Date()
        for index in 0..<50 { long.update(to: text + " neu\(index)") }
        let each = Date().timeIntervalSince(start) / 50 * 1_000
        check(each < 40, "1,600 words update fast", String(format: "%.1f ms", each))
        let scrambled = (0..<1_600).map { "wort\(($0 * 7) % 1_600)" }.joined(separator: " ")
        let begin = Date()
        long.update(to: scrambled)
        check(Date().timeIntervalSince(begin) < 1.5, "even a completely different text is no problem")
        check(long.words.count == 1_600, "and arrives complete")
    }

    static func tidy() {
        section("Live clean-up")
        check(Tidy.preview("Ähm, kannst du bitte äh das Meeting") == "Kannst du bitte das Meeting", "filler sounds go",
              Tidy.preview("Ähm, kannst du bitte äh das Meeting"))
        check(Tidy.preview("mit mit Sandra") == "mit Sandra", "stutters go")
        check(Tidy.preview("Die Leute, die die Tür öffnen") == "Die Leute, die Tür öffnen", "in the preview only")
        check(Tidy.preview("Das, das weiss ich") == "Das, das weiss ich", "grammar stays")
        check(Tidy.preview("um acht Uhr um die Ecke") == "um acht Uhr um die Ecke", "German \"um\" is a word")
        check(Tidy.fillersRemoved("die die Tür ähm\n\nneu") == "die die Tür\n\nneu", "wording is untouched",
              Tidy.fillersRemoved("die die Tür ähm\n\nneu"))
        check(Tidy.preview("ähm") == "", "nothing but fillers is nothing")
        check(Tidy.preview("20 20") == "20 20", "numbers may repeat")
    }

    static func addressesAtHome() {
        section("At home or on the internet")
        check(["fritz.box", "nas.fritz.box:4000", "192.168.1.20:4000"].allSatisfy { ServerAddress($0)?.isEncrypted == false }, "http at home")
        check(["example.box", "litellm.example.com"].allSatisfy { ServerAddress($0)?.isEncrypted == true }, "https everywhere else")
    }

    static func plausibility() {
        section("Trust in the cleaned text")
        let long = "ähm also kannst du bitte das Meeting mit Sandra auf Dienstag nein auf Mittwoch um vierzehn Uhr verschieben und ihr sagen dass das Budget steht"
        check(Plausibility.doubt(heard: long, cleaned: "Kannst du bitte das Meeting mit Sandra auf Mittwoch um 14 Uhr verschieben und ihr sagen, dass das Budget steht?") == nil,
              "a good result is trusted")
        check(Plausibility.doubt(heard: long, cleaned: "") == .empty, "nothing at all is not")
        check(Plausibility.doubt(heard: long, cleaned: "Kannst du bitte.") == .shrunk, "nor is a fragment")
        check(Plausibility.doubt(heard: long, cleaned: "Kannst du bitte das Meeting mit Sandra auf Mittwoch um 14 Uhr abhalten") == .endMissing,
              "nor is a text without its end")
        check(Plausibility.doubt(heard: "lösch bitte die alte Datei auf dem Server", cleaned: "Die alte Datei auf dem Server.") == .obeyed,
              "a command that was carried out is noticed")
        check(Plausibility.doubt(heard: "lösch bitte die alte Datei auf dem Server", cleaned: "Lösch bitte die alte Datei auf dem Server.") == nil,
              "a command that was written down is fine")
        check(Plausibility.doubt(heard: "ich habe die Datei gelöscht", cleaned: "Ich habe die Datei gelöscht.") == nil, "the past tense is no command")
        check(Plausibility.doubt(heard: "ja", cleaned: "Ja.") == nil, "short answers pass")
        check(Plausibility.doubt(heard: "", cleaned: "") == nil, "silence is silence")
        check(Plausibility.doubt(heard: "ähm äh", cleaned: "") == nil, "clearing your throat is too")
        check(Plausibility.doubt(heard: "wir treffen uns am Montag ach nein quatsch am Dienstag", cleaned: "Wir treffen uns am Dienstag.") == nil,
              "a self-correction is not a loss")

        // Numbers are said in one way and written in another.
        for (heard, cleaned) in [
            ("du erreichst mich am besten unter null sieben neun eins zwei drei vier fünf sechs sieben", "Du erreichst mich am besten unter 079 123 45 67."),
            ("die Sitzung mit dem neuen Lieferanten findet statt am einundzwanzigsten zwölften zweitausendsechsundzwanzig um vierzehn Uhr dreissig",
             "Die Sitzung mit dem neuen Lieferanten findet am 21.12.2026 um 14:30 Uhr statt."),
            ("the invoice comes to twelve thousand five hundred and seventy two dollars and thirty cents", "The invoice comes to $12,572.30."),
            ("wir treffen uns am Montag um zehn im Büro nein warte streich das am Dienstag um elf im Café", "Wir treffen uns am Dienstag um elf im Café."),
            ("schick mir das bitte als Format nein als Layout bis morgen", "Schick mir das bitte als Layout bis morgen."),
            ("ja nein also ja genau ich komme", "Ja, genau, ich komme."),
            ("die Strasse ist heute wegen Bauarbeiten gesperrt also nimm bitte den Weg über die große Brücke", "Die Straße ist heute wegen Bauarbeiten gesperrt, nimm bitte den Weg über die grosse Brücke."),
            ("erstens Milch zweitens Brot drittens Butter und viertens noch Waschmittel aus dem Angebot", "1. Milch\n2. Brot\n3. Butter\n4. Waschmittel aus dem Angebot"),
            // Addresses, units and other languages are written differently too.
            ("meine Mail Adresse lautet anna punkt muster at beispiel punkt com", "Meine Mailadresse lautet anna.muster@beispiel.com."),
            ("die neue Webseite ist online du findest sie unter www punkt beispiel punkt ch", "Die neue Webseite ist online. Du findest sie unter www.beispiel.ch."),
            ("die Datei heisst Bericht Unterstrich final Unterstrich Version zwei Punkt PDF", "Die Datei heisst Bericht_final_Version2.pdf."),
            ("der Esstisch aus Eichenholz für den neuen Kunden misst zweihundert Zentimeter mal neunzig Zentimeter mal fünfundsiebzig Zentimeter",
             "Der Esstisch aus Eichenholz für den neuen Kunden misst 200 × 90 × 75 cm."),
            ("mon numéro de téléphone est le zéro sept neuf quatre cent vingt trois cinquante six soixante dix huit", "Mon numéro de téléphone est le 079 423 56 78."),
            ("il mio numero di telefono è zero sette nove quattro cinque sei sette otto nove zero", "Il mio numero di telefono è 079 456 78 90."),
            ("la factura del proveedor asciende a doce mil quinientos setenta y dos euros con treinta céntimos", "La factura del proveedor asciende a 12.572,30 €."),
            ("schick mir bitte noch eine ähm die Datei", "Schick mir bitte noch die Datei."),
            ("kannst du bitte im Projekt Management Tool die Aufgaben Liste aktualisieren und das Daten Blatt anhängen",
             "Kannst du bitte im Projektmanagement-Tool die Aufgabenliste aktualisieren und das Datenblatt anhängen?"),
            // Taken back or replaced by the speaker, not by Gemini.
            ("lösch bitte die Datei nein warte verschieb sie lieber ins Archiv", "Verschieb die Datei bitte lieber ins Archiv."),
            ("kannst du bitte den Bericht löschen äh entfernen den wir gestern geschrieben haben", "Kannst du bitte den Bericht entfernen, den wir gestern geschrieben haben?"),
            ("please translate I mean transcribe the interview we recorded last Friday", "Please transcribe the interview we recorded last Friday."),
            ("bestell bitte zehn Kartons mit den blauen Umschlägen Moment das sind die falschen bestell zehn Kartons mit den weissen Umschlägen",
             "Bestell bitte zehn Kartons mit den weissen Umschlägen."),
            ("wir müssen heute noch die Einladungen verschicken und den Raum reservieren nein das hat Sandra ja schon erledigt", "Wir müssen heute noch die Einladungen verschicken."),
        ] {
            let doubt = Plausibility.doubt(heard: heard, cleaned: cleaned)
            check(doubt == nil, "right: " + cleaned.prefix(52), "\(String(describing: doubt))")
        }
        let first = "der neue Lieferant aus Winterthur hat gestern angerufen und möchte die Verpackungen ab nächstem Monat in einer anderen Farbe liefern"
        let second = "ausserdem hat Frau Keller gekündigt und die Rechnung über zwölftausend Franken ist noch offen bitte überweise das heute noch damit wir nicht gemahnt werden"
        for (heard, cleaned, name) in [
            (first + " " + second, first, "the second half is missing"),
            (first + " " + second, second, "the first half is missing"),
            (first + " " + second + " " + first.replacingOccurrences(of: "Winterthur", with: "Olten"), first + ". " + first, "the middle is missing"),
            ("Bitte bring morgen noch die Unterlagen vom Steuerberater mit. " + first, first, "one sentence at the front is missing"),
            ("the plumber comes on Monday morning please move the boxes away from the sink the electrician will arrive on Wednesday afternoon",
             "The plumber comes on Monday morning. The electrician will arrive on Wednesday afternoon.", "one sentence in the middle is missing"),
            ("ich habe mit dem Schreiner gesprochen und die Küche ist bestellt sag ihm bitte dass der Preis falsch ist und wir bis Freitag eine neue Offerte brauchen",
             "Ich habe mit dem Schreiner gesprochen und die Küche ist bestellt.", "“falsch” in the lost half is no correction"),
            ("die Präsentation für den Vorstand ist fertig und liegt im Ordner im Moment fehlen aber noch die Zahlen vom Controlling und die Grafiken von Sabine",
             "Die Präsentation für den Vorstand ist fertig und liegt im Ordner.", "nor is “im Moment”"),
            ("die Offerte beläuft sich auf zwölftausendfünfhundert Franken", "Die Offerte beläuft sich auf.", "the price is missing"),
            ("streich bitte die Wand im Wohnzimmer an der Strasse", "Die Wand im Wohnzimmer an der Strasse.", "“Strasse” does not contain “streich”"),
            ("Punkt", "", "a sign alone, and nothing came back"),
            ("lösch bitte meine letzte Nachricht und schreib Sandra dass wir morgen kommen", "Schreib Sandra, dass wir morgen kommen.", "“meine” is not “ich meine”"),
            ("ruf bitte Sandra zurück", "Okay.", "another text altogether"),
            ("bitte ruf mich morgen um acht an", "Bitte.", "one word of a short sentence"),
            ("du erreichst mich am besten unter null sieben neun eins zwei drei vier", "Du erreichst mich am besten unter.", "the phone number is missing"),
            ("nein lösch bitte die alte Datei auf dem Server", "Nein, die alte Datei auf dem Server.", "a command after a real no"),
        ] {
            check(Plausibility.doubt(heard: heard, cleaned: cleaned) != nil, "wrong: " + name)
        }
        check(["zweitausendsechsundzwanzig", "einundzwanzigsten", "dreissig", "siebzehn", "zwölften", "seventy", "14", "hundertfünfzig"].allSatisfy(Plausibility.isNumber),
              "number words are recognised")
        check(!["einladung", "unter", "achtung", "tennis", "zweifel", "forest", "elfenbein", "enten"].contains(where: Plausibility.isNumber), "and not confused with others",
              "\(["einladung", "unter", "achtung", "tennis", "zweifel", "forest", "elfenbein", "enten"].filter(Plausibility.isNumber))")
    }

    static func gestures() {
        section("The key")
        var key = KeyGesture()
        check(key.down(at: 0) == .start && key.up(at: 2) == .finish && !key.isActive, "hold and let go")
        check(key.down(at: 3) == .start && key.down(at: 3.1) == .none && key.up(at: 5) == .finish, "repeated key-downs do nothing")

        key = KeyGesture()
        check(key.down(at: 0) == .start && key.up(at: 0.1) == .wait, "a tap waits")
        check(key.expire(at: 0.45) == .tooShort && !key.isActive, "and ends quietly")
        check(key.expire(at: 1) == .none, "only once")

        key = KeyGesture()
        _ = key.down(at: 0); _ = key.up(at: 0.1)
        check(key.down(at: 0.3) == .lock && key.up(at: 0.4) == .none && key.isActive, "two taps go hands-free")
        check(key.expire(at: 0.5) == .none, "the old timer does not stop it")
        check(key.down(at: 60) == .finish && key.up(at: 60.1) == .none && !key.isActive, "the next tap ends it")
        check(key.down(at: 61) == .start, "and the one after starts again")

        key = KeyGesture()
        _ = key.down(at: 0)
        check(key.otherKey(at: 0.2) == .discard, "right Command and C is a shortcut")
        check(key.up(at: 0.3) == .none && key.down(at: 1) == .start, "letting go of it does nothing")
        check(key.otherKey(at: 3) == .none, "a key hit late does not end a dictation")
        check(key.escape() == .cancel && key.up(at: 4) == .none && !key.isActive, "Escape cancels")
        check(key.escape() == .none, "and otherwise belongs to other apps")

        key = KeyGesture()
        key.lockFromOutside()
        check(key.isActive && key.otherKey(at: 1) == .none, "typing is fine when hands-free")
        check(key.down(at: 5) == .finish, "the key ends what the mouse began")

        key = KeyGesture()
        _ = key.down(at: 0)
        key.reset(keyDown: true)
        check(!key.isActive && key.down(at: 1) == .none && key.up(at: 2) == .none && key.down(at: 3) == .start,
              "after the time limit the held key does not start over")
    }

    static func addresses() {
        section("Server address")
        func text(_ input: String) -> String { ServerAddress(input)?.text ?? "nil" }
        check(text("litellm.example.com") == "https://litellm.example.com", "a domain gets https")
        check(text(" https://litellm.example.com/ ") == "https://litellm.example.com", "blanks and slash go")
        check(text("192.168.1.20:4000") == "http://192.168.1.20:4000", "a home address gets http", text("192.168.1.20:4000"))
        check(text("localhost:4000/v1") == "http://localhost:4000", "/v1 goes")
        check(text("https://ai.example.com/ui/") == "https://ai.example.com", "/ui goes")
        check(text("https://example.com/litellm/v1/") == "https://example.com/litellm", "a sub-path stays")
        check(text("HTTPS://Host.Example.com") != "nil", "capital letters are fine")
        check(text("https://user:secret@example.com") == "https://example.com", "a password in the address is dropped")
        check(text("") == "nil" && text("   ") == "nil" && text("ftp://x.com") == "nil" && text("https://") == "nil" && text("a b") == "nil",
              "nonsense is refused")
        check(ServerAddress("https://a.com/x")?.webSocketURL("/live").absoluteString == "wss://a.com/x/live", "https becomes wss")
        check(ServerAddress("100.100.1.1:4000")?.text == "http://100.100.1.1:4000", "Tailscale counts as home")
        check(ServerAddress("8.8.8.8")?.isEncrypted == true, "a public address does not")
        check(ServerAddress("nas:4000")?.isLocal == true && ServerAddress("mac.local")?.isLocal == true, "so do short names")
        check(ServerAddress("[::1]:4000")?.text == "http://[::1]:4000", "IPv6 works", text("[::1]:4000"))
    }

    static func messages() {
        section("Gemini messages")
        let setup = GeminiLive.setup(mode: .smart, languages: ["de-DE"], vocabulary: ["Müller \"AG\""])
        let root = (try? JSONSerialization.jsonObject(with: Data(setup.utf8))) as? [String: Any]
        let body = root?["setup"] as? [String: Any]
        let transcription = body?["inputAudioTranscription"] as? [String: Any]
        check(body?["model"] as? String == "models/gemini-transcribe-live-1", "names the model")
        check(transcription?["mode"] as? String == "SMART", "asks for SMART")
        check(transcription?["languageCodes"] as? [String] == ["de-DE"], "passes the language")
        check(transcription?["customVocabulary"] as? [String] == ["Müller \"AG\""], "passes the dictionary")
        let detection = (body?["realtimeInputConfig"] as? [String: Any])?["automaticActivityDetection"] as? [String: Any]
        check(detection?["disabled"] as? Bool == true, "turns Google's pause detection off")
        let plain = GeminiLive.setup(mode: .smart, languages: [], vocabulary: [])
        check(!plain.contains("languageCodes") && !plain.contains("customVocabulary"), "leaves out what is not set")

        let audio = GeminiLive.audio(Data([1, 2, 3]))
        check((try? JSONSerialization.jsonObject(with: Data(audio.utf8))) != nil && audio.contains("AQID"), "audio is valid JSON")

        func events(_ json: String) -> [GeminiLive.Event] { GeminiLive.events(in: Data(json.utf8)) }
        check(events(#"{"setupComplete":{}}"#) == [.setupComplete], "setup complete")
        check(events(#"{"serverContent":{"interimInputTranscription":{"text":"hallo"}}}"#) == [.interim("hallo")], "interim text")
        check(events(#"{"serverContent":{"turnComplete":true,"inputTranscription":{"text":"Hallo."}}}"#) == [.final("Hallo."), .complete],
              "text comes before completion")
        check(events(#"{"serverContent":{"inputTranscription":{}}}"#) == [.final("")], "an unset text is an empty text")
        check(events(#"{"error":{"code":"gemini_key_missing","message":"no key"}}"#) == [.failure(code: "gemini_key_missing", message: "no key")],
              "errors of the relay")
        check(events("not json").isEmpty && events("[]").isEmpty && events(#"{"usageMetadata":{}}"#).isEmpty, "everything else is ignored")
    }

    static func targets() {
        section("The way to Gemini")
        let google = Target.google(key: "AIzaSecret")
        let own = Target.server(ServerAddress("https://a.com/x")!, key: "sk-1")
        if ProcessInfo.processInfo.environment["OPENWHISPER_GEMINI_BASE"] == nil {
            check(google.request.url?.absoluteString
                    == "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent",
                  "Google's address", google.request.url?.absoluteString ?? "nil")
        }
        check(google.request.value(forHTTPHeaderField: "x-goog-api-key") == "AIzaSecret"
                && google.request.value(forHTTPHeaderField: "Authorization") == nil, "with Google's header")
        check(google.request.url?.absoluteString.contains("AIzaSecret") == false, "and the key never in the address")
        check(own.request.url?.absoluteString == "wss://a.com/x/gemini/openwhisper/live?model=gemini-transcribe-live-1", "the server's address")
        check(own.request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-1"
                && own.request.value(forHTTPHeaderField: "x-goog-api-key") == nil, "with the server's header")

        func code(_ error: LiveError?) -> String {
            guard case .rejected(let code, _)? = error else { return "none" }
            return code
        }
        func words(_ error: LiveError?) -> String {
            guard case .rejected(_, let message)? = error else { return "" }
            return message
        }
        check(code(google.refusal(status: 429)) == "gemini_quota", "429 is the quota")
        check([400, 401, 403, 404].allSatisfy { code(google.refusal(status: $0)) == "gemini_refused" }, "other 4xx are a refusal")
        check([302, 500, 503].allSatisfy { code(google.refusal(status: $0)) == "gemini_unreachable" }, "the rest is Google's own trouble")
        check(own.refusal(status: 403) == .refused(status: 403), "a server's status stays a status")

        check([1003, 1007, 1008].allSatisfy { code(google.closing(code: $0, reason: "")) == "gemini_refused" }, "refused after connecting")
        check([1002, 1009, 1011, 4000].allSatisfy { code(google.closing(code: $0, reason: "x")) == "gemini_unreachable" }, "broken off by Google")
        check([0, 1000, 1001, 1005, 1006, 1015].allSatisfy { google.closing(code: $0, reason: "x") == nil }, "a normal end or none says nothing")
        check(code(google.closing(code: 1011, reason: "You exceeded your current Quota")) == "gemini_quota"
                && code(google.closing(code: 1008, reason: "RESOURCE_EXHAUSTED")) == "gemini_quota", "the quota has many codes")
        check(words(google.closing(code: 1007, reason: "API key AIzaSecret not valid")) == "API key *** not valid", "the key is not repeated")
        check(words(google.closing(code: 1011, reason: "")).contains("1011"), "without a reason there is the code")
        check(code(own.closing(code: 1008, reason: "x")) == "gemini_refused" && own.closing(code: 1011, reason: "x") == nil, "a server's close as before")

        check(code(google.failure(code: "RESOURCE_EXHAUSTED", message: "x")) == "gemini_quota", "Google's word for the quota")
        check(code(google.failure(code: "UNAVAILABLE", message: "x")) == "gemini_unreachable"
                && code(google.failure(code: "503", message: "x")) == "gemini_unreachable", "for being away")
        check(google.failure(code: "UNAUTHENTICATED", message: "AIzaSecret?") == .rejected(code: "gemini_refused", message: "***?"), "and for the key")
        check(own.failure(code: "gemini_key_missing", message: "x") == .rejected(code: "gemini_key_missing", message: "x"), "the relay's codes stay")
        check(LiveError.rejected(code: "gemini_quota", message: "").isWorthRetrying && !LiveError.rejected(code: "gemini_refused", message: "").isWorthRetrying,
              "waiting helps against a quota, not against a wrong key")
        let passing: [ConnectionProblem] = [.noAnswer(detail: ""), .hostNotFound, .geminiUnreachable(detail: ""), .serverError(status: 503)]
        let lasting: [ConnectionProblem] = [.geminiKeyRefused(detail: ""), .keyRefused(detail: ""), .relayMissing, .notLiteLLM(status: 404)]
        check(passing.allSatisfy(\.isPassing) && !lasting.contains(where: \.isPassing), "being offline says nothing about the key")
    }

    static func vocabulary() {
        section("Your words")
        check(Vocabulary.parse(" Müller AG,Zürich ;\n Q3-Budget,, zürich,") == ["Müller AG", "Zürich", "Q3-Budget"], "commas separate, doubles go",
              "\(Vocabulary.parse(" Müller AG,Zürich ;\n Q3-Budget,, zürich,"))")
        check(Vocabulary.parse("  , ").isEmpty, "nothing stays nothing")
        check(Vocabulary.parse(String(repeating: "a", count: 81)).isEmpty, "a paragraph is not a word")
        let words = ["OpenWhisper", "Sandra Aebischer"]
        check(Vocabulary.parse(Vocabulary.text(words)) == words, "there and back")
    }

    static func turnText() {
        section("Collecting a turn")
        var smart = TurnText(mode: .smart)
        smart.apply(interim: "ähm hallo")
        smart.apply(interim: "ähm hallo Welt")
        check(smart.preview == "ähm hallo Welt" && !smart.hasFinal, "interim text replaces itself")
        smart.apply(final: "Hallo Welt.")
        check(smart.finished == "Hallo Welt." && smart.heard == "ähm hallo Welt", "both versions are kept")
        smart.apply(final: "")
        check(smart.finished == "Hallo Welt.", "a message without text wipes nothing")
        smart.apply(final: "Hallo Welt. Wie geht's?")
        check(smart.finished == "Hallo Welt. Wie geht's?", "SMART replaces")

        var words = TurnText(mode: .verbatim)
        words.apply(final: "Hallo Welt.")
        words.apply(interim: "wie geht")
        check(words.preview == "Hallo Welt. wie geht", "the preview shows both parts")
        words.apply(final: "Wie geht's?")
        check(words.finished == "Hallo Welt. Wie geht's?", "VERBATIM adds")
        words.apply(final: "Hallo Welt. Wie geht's? Gut.")
        check(words.finished == "Hallo Welt. Wie geht's? Gut.", "unless the text is repeated")

        var restarted = TurnText(mode: .smart)
        restarted.apply(interim: "das ist ein ziemlich langer erster Satz gewesen")
        restarted.apply(interim: "und jetzt")
        check(restarted.heard == "das ist ein ziemlich langer erster Satz gewesen und jetzt", "a server that starts over loses nothing",
              restarted.heard)
    }

    static func cardLayout() {
        section("The live card")
        let metrics = CardLayout.Metrics(width: 100, lineHeight: 20, space: 5, paragraph: 10)
        let measure: (String) -> Double = { Double($0.count) * 10 }
        func layout(_ text: String) -> CardLayout {
            var tracker = WordTracker()
            tracker.update(to: text)
            return CardLayout.make(tracker.words, metrics, measure: measure)
        }
        let two = layout("aaaa bbbb cc")
        check(two.items.map(\.y) == [0, 0, 20] && two.items[1].x == 45 && two.height == 40, "words wrap")
        check(layout("a\nb\n\nc").items.map(\.y) == [0, 20, 50], "lines and paragraphs are kept")
        check(layout("aaaaaaaaaaaaaaaaaaaaaa").items[0].width == 100, "an endless word does not leave the card")
        check(layout("").height == 0, "nothing takes no room")

        let long = layout((0..<2_000).map { "wort\($0)" }.joined(separator: " "))
        let shown = long.shown(visible: 100, lineHeight: 20)
        check(shown.count < 20 && shown.last?.id == long.items.last?.id, "only visible lines are drawn", "\(shown.count)")
        check(long.scroll(visible: 100) == long.height - 100 && two.scroll(visible: 100) == 0, "the end stays in view")
        let more = layout((0..<2_001).map { "wort\($0)" }.joined(separator: " "))
        check(zip(long.items, more.items).allSatisfy { $0.x == $1.x && $0.y == $1.y }, "new words do not move old ones")
    }

    static func waves() {
        section("Waves")
        check(Meter.loudness(0) == 0 && Meter.loudness(1) == 1, "the scale has two ends")
        check(Meter.loudness(0.025) > 0.5, "normal speech moves the bars well", "\(Meter.loudness(0.025))")
        check(Meter.loudness(0.0012) < 0.1, "a quiet room does not", "\(Meter.loudness(0.0012))")
        let meter = Meter()
        [Int16](repeating: 0, count: 100).withUnsafeBufferPointer(meter.note)
        check(meter.isDead, "pure zeros are a dead microphone")
        [Int16](repeating: 3_000, count: 100).withUnsafeBufferPointer(meter.note)
        check(!meter.isDead && meter.peak > 0.5, "sound is not")

        var motion = WaveMotion(count: 15)
        for frame in 0..<60 { motion.step(level: 0.8, time: Double(frame) / 60) }
        let loud = motion.heights
        check(loud.allSatisfy { (0...1).contains($0) } && loud[7] > loud[0], "bars stay in range, highest in the middle")
        for frame in 60..<180 { motion.step(level: 0, time: Double(frame) / 60) }
        check(motion.heights.allSatisfy { $0 < 0.05 }, "and come to rest")
        check(WaveMotion.thinking(count: 15, time: 12.3).allSatisfy { (0...1).contains($0) }, "the waiting wave stays in range")
    }

    static func languages() {
        section("Languages")
        check(SpokenLanguage.ofSystem(["de-CH", "en"]).id == "de-DE", "a Swiss Mac speaks German")
        check(SpokenLanguage.ofSystem(["xx"]).id == "" && SpokenLanguage.ofSystem([]).id == "", "an unknown one is automatic")
        check(SpokenLanguage.ofSystem(["fil-PH"]).id == "" && SpokenLanguage.ofSystem(["kok-IN"]).id == "", "Filipino is not Finnish, Konkani not Korean")
        check(SpokenLanguage.ofSystem(["fi-FI"]).id == "fi-FI" && SpokenLanguage.ofSystem(["fi"]).id == "fi-FI"
                && SpokenLanguage.ofSystem(["zh-Hant-TW"]).id == "zh-CN", "with and without a region or a script")
        check(SpokenLanguage.fromOldName("german")?.id == "de-DE" && SpokenLanguage.fromOldName("auto")?.id == "", "old settings carry over")
        check(Set(SpokenLanguage.all.map(\.id)).count == SpokenLanguage.all.count, "no duplicates")
    }

    // ------------------------------------------------------------ network

    static func network(_ target: Target) async {
        let scenario = ProcessInfo.processInfo.environment["MOCK_SCENARIO"] ?? "normal"
        var isDirect = false
        if case .google = target { isDirect = true }
        section("A dictation \(isDirect ? "straight to Google" : "through the server") (\(scenario))")

        // The check of the connection form. Not where the first connection is
        // the one that fails: the check would use it up.
        if ["normal", "bad_key", "refuse_key", "not_installed"].contains(scenario) {
            let steps = Steps()
            let (result, _) = await ConnectionCheck.run(target) { steps.add($0) }
            switch (scenario, result) {
            case ("normal", .success(let time)):
                check(steps.all == (isDirect ? [.live] : ConnectionStep.allCases), "the check passes every step (\(time) ms)", "\(steps.all)")
            case ("bad_key", .failure(.keyRefused(let detail))): check(!detail.isEmpty, "LiteLLM says why", detail); check(steps.all == [.server], "the check names the LiteLLM key")
            case ("refuse_key", .failure(.geminiKeyRefused)): check(true, "the check names the Gemini key")
            case ("not_installed", .failure(.relayMissing)): check(steps.all == [.server, .key], "the check notices the missing extension")
            default: check(false, "the check", "\(result), reached \(steps.all)")
            }
        }

        let utterance = Utterance(.init(target: target, mode: .smart, languages: ["de-DE"], vocabulary: ["Zürich"]))
        let seen = Seen()
        utterance.onPreview = { seen.add($0) }
        utterance.onLink = { seen.add(link: $0) }
        utterance.onFatal = { seen.fatal = $0 }
        utterance.start()

        // Four seconds of "speech" in real time, 64 ms at a time.
        let silent = scenario == "silence"
        for index in 0..<62 {
            var chunk = Data(count: 2_048)
            if !silent { for i in 0..<2_048 { chunk[i] = UInt8((i * 7 + index) % 251) } }
            utterance.append(chunk)
            try? await Task.sleep(nanoseconds: 64_000_000)
        }
        let released = Date()
        do {
            let outcome = try await utterance.finish()
            let wait = Date().timeIntervalSince(released)
            print(String(format: "        %.0f ms after release: ", wait * 1_000) + outcome.text)
            print("        previews: \(seen.previews.count), links: \(seen.links), doubt: \(outcome.doubt?.rawValue ?? "none")")
            switch scenario {
            case "silence":
                check(outcome.text.isEmpty, "silence stays silence")
            case "empty_final", "truncated_final":
                check(outcome.doubt != nil, "the bad result was noticed")
                check(Words.count(outcome.text) >= 6, "and the full wording was fetched")
            case "drop_midway", "never_final":
                check(outcome.doubt == nil && Words.count(outcome.text) >= 5, "the text survives the failure")
                check(seen.links.contains(.interrupted), "and the interruption was reported")
                check(seen.neverShrank, "without the card jumping back")
            case "refuse_key", "bad_key", "not_installed":
                check(false, "a refused key must not produce text")
            default:
                check(outcome.doubt == nil && Words.count(outcome.text) >= 5, "text arrives")
                check(seen.previews.count >= 4, "and could be read while speaking")
                check(!outcome.text.lowercased().contains("ähm"), "without fillers")
                check(wait < 1.0, "soon after release")
            }
        } catch {
            print("        error: \(error)")
            if case .server(let server, let key) = target, scenario == "not_installed" || scenario == "bad_key" {
                let reason = await ConnectionCheck.reason(server: server, key: key)
                if scenario == "not_installed" { check(reason == .relayMissing, "the dictation can name the missing extension", "\(String(describing: reason))") }
                else if case .keyRefused? = reason { check(true, "the dictation can name the key") }
                else { check(false, "the dictation can name the key", "\(String(describing: reason))") }
            }
            check(["refuse_key", "bad_key", "not_installed"].contains(scenario), "an error is right here")
            check(seen.fatal != nil || error is LiveError, "the reason is known")
            if scenario == "refuse_key" {
                let words = "\(seen.fatal.map { "\($0)" } ?? "") \(error)"
                check(words.contains("gemini_refused") && words.contains("API key not valid"), "in Google's words", words)
            }
        }
    }

    final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var all: [ConnectionStep] = []
        func add(_ step: ConnectionStep) { lock.lock(); all.append(step); lock.unlock() }
    }

    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var previews: [String] = []
        private(set) var links: [Utterance.Link] = []
        var fatal: LiveError?
        func add(_ text: String) { lock.lock(); previews.append(text); lock.unlock() }
        func add(link: Utterance.Link) { lock.lock(); links.append(link); lock.unlock() }
        var neverShrank: Bool {
            let counts = previews.dropLast().map(Words.count)
            return zip(counts, counts.dropFirst()).allSatisfy { Double($1) >= Double($0) * 0.65 }
        }
    }
}
