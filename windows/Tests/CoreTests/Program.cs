using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace OpenWhisper;

// Everything that needs neither Windows nor a server: words, gestures,
// addresses, messages, and how the app takes a server that says no. The same
// scenarios as in tests/CoreTests.swift.
//
//     dotnet run -c Release -f net10.0 --project windows/Tests/CoreTests
//
// With MOCK_SERVER set to an address where LiteLLM is running, the network
// scenarios run as well, and with MOCK_GOOGLE=1 the same without a server in
// between, against OPENWHISPER_GEMINI_BASE. See tests/network.sh.

internal static partial class CoreTests
{
    private static int failures;
    private static int checks;

    private static void Check(bool condition, string description, string detail = "")
    {
        checks++;
        if (!condition) failures++;
        Console.WriteLine(condition ? "  ok    " + description
            : "  FAIL  " + description + (detail.Length == 0 ? "" : "  [" + detail + "]"));
    }

    private static void Section(string title) => Console.WriteLine("\n" + title);

    private static async Task<int> Main()
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        if (Environment.GetEnvironmentVariable("NETWORK_ONLY") is null)
        {
            Logic();
            await Refusals();
        }
        var key = Environment.GetEnvironmentVariable("MOCK_KEY");
        if (Environment.GetEnvironmentVariable("MOCK_GOOGLE") == "1") await Network(new Target.Google(key ?? "test"));
        else if (Environment.GetEnvironmentVariable("MOCK_SERVER") is { } address)
        {
            if (ServerAddress.Parse(address) is { } server) await Network(new Target.Server(server, key ?? "sk-test"));
            else Check(false, "the address of the server");
        }
        Console.WriteLine($"\n{checks - failures}/{checks} checks passed");
        return failures == 0 ? 0 : 1;
    }

    private static void Logic()
    {
        SplitWords();
        CharactersOfAllKinds();
        TidyUp();
        Trust();
        AddressesAtHome();
        Gestures();
        Addresses();
        JsonText();
        Messages();
        Targets();
        YourWords();
        CollectTurn();
        Card();
        Waves();
        Languages();
        History();
        FilesInUse();
        Queue();
    }

    private static bool Same<T>(IEnumerable<T> a, params T[] b) => a.SequenceEqual(b);

    // ------------------------------------------------------------ words

    private static void SplitWords()
    {
        Section("Word identity");
        Check(Same(Words.Split("  a  b\nc\n\n\nd ").Select(piece => piece.Breaks), 0, 0, 1, 2), "line breaks are kept, at most one empty line");
        Check(Same(Words.Split("a\r\nb").Select(piece => piece.Breaks), 0, 1), "a Windows line break is one");
        var chinese = Words.Split("我们明天见。 OK 好的");
        Check(Same(chinese.Select(piece => piece.Text), "我", "们", "明", "天", "见。", "OK", "好", "的"), "Chinese is split into characters", string.Join("|", chinese));
        Check(Same(chinese.Select(piece => piece.IsGlued), false, true, true, true, true, false, false, true), "which stay together");
        Check(Tidy.Preview("谢谢你") == "谢谢你" && Tidy.FillersRemoved("我们明天见。 OK 好的") == "我们明天见。 OK 好的", "and are put together again unchanged");
        Check(Tidy.Preview("um could you", english: true) == "could you" && Tidy.Preview("um zehn Uhr") == "um zehn Uhr", "“um” is a filler in English only");
        Check(Words.Key("große") == Words.Key("grosse") && Words.Key("GROẞE") == "grosse", "ß and ss are the same");
        Check(Words.Key("Ma\u0308rz,") == Words.Key("märz"), "an umlaut in two parts is the same letter");
        Check(Words.Split("").Count == 0 && Words.Split(" \n ").Count == 0, "empty text has no words");

        var tracker = new WordTracker();
        tracker.Update("kannst du bitte");
        var first = tracker.Words.Select(word => word.Id).ToArray();
        tracker.Update("Kannst du bitte das Meeting");
        Check(Same(tracker.Words.Take(3).Select(word => word.Id), first), "growing text keeps its words");
        Check(tracker.Words[0].Text == "Kannst", "a changed capital letter is still the same word");
        Check(tracker.Words.Select(word => word.Id).Distinct().Count() == 5, "every word has its own id");

        tracker.Update("ähm also wir treffen uns am Dienstag nein am Mittwoch um zwei");
        Dictionary<string, int> Ids() => tracker.Words.GroupBy(word => Words.Key(word.Text)).ToDictionary(group => group.Key, group => group.First().Id);
        var ids = Ids();
        tracker.Update("Wir treffen uns am Mittwoch um 14 Uhr.");
        var after = Ids();
        Check(after["treffen"] == ids["treffen"] && after["mittwoch"] == ids["mittwoch"] && after["um"] == ids["um"], "cleaned text keeps the words that stayed");
        Check(!ids.ContainsValue(after["14"]), "a new word gets a new id");
        tracker.Update("");
        Check(tracker.Words.Count == 0, "and can be emptied");

        // Ten minutes of speech must not make the card slow.
        var @long = new WordTracker();
        var text = string.Join(" ", Enumerable.Range(0, 1_600).Select(index => "wort" + index));
        @long.Update(text);
        var watch = Stopwatch.StartNew();
        for (var index = 0; index < 50; index++) @long.Update(text + " neu" + index);
        var each = watch.Elapsed.TotalMilliseconds / 50;
        Check(each < 20, $"1,600 words update fast ({each:0.0} ms)");
        watch.Restart();
        @long.Update(string.Join(" ", Enumerable.Range(0, 1_600).Select(index => "wort" + index * 7 % 1_600)));
        Check(watch.ElapsedMilliseconds < 1_500, $"even a completely different text is no problem ({watch.ElapsedMilliseconds} ms)");
        Check(@long.Words.Count == 1_600, "and arrives complete");
        watch.Restart();
        var a = Enumerable.Range(0, 630).Select(index => "a" + index).ToList();
        Check(Difference.Matches(a, Enumerable.Range(0, 630).Select(index => "b" + index).ToList()).Count == 0 && watch.ElapsedMilliseconds < 500,
            $"nor one that shares nothing ({watch.ElapsedMilliseconds} ms)");

        // Against the textbook, on small texts made up at random.
        var random = new Random(7);
        var isRight = true;
        for (var round = 0; round < 3_000; round++)
        {
            List<string> Make() => Enumerable.Range(0, random.Next(12)).Select(_ => ((char)('a' + random.Next(4))).ToString()).ToList();
            var (old, now) = (Make(), Make());
            var matches = Difference.Matches(old, now);
            isRight &= matches.Count == Longest(old, now) && matches.All(pair => old[pair.Old] == now[pair.New])
                && matches.Zip(matches.Skip(1), (one, next) => one.Old < next.Old && one.New < next.New).All(ordered => ordered);
        }
        Check(isRight, "as many words as possible keep their identity");
    }

    /// The length of the longest common subsequence, the slow and sure way.
    private static int Longest(List<string> a, List<string> b)
    {
        var table = new int[a.Count + 1, b.Count + 1];
        for (var i = 1; i <= a.Count; i++)
            for (var j = 1; j <= b.Count; j++)
                table[i, j] = a[i - 1] == b[j - 1] ? table[i - 1, j - 1] + 1 : Math.Max(table[i - 1, j], table[i, j - 1]);
        return table[a.Count, b.Count];
    }

    private static void CharactersOfAllKinds()
    {
        Section("Characters");
        foreach (var (text, count) in new[]
        {
            ("Zürich", 6), ("Zu\u0308rich", 6), ("a\r\nb", 3), ("👩🏽‍💻", 1), ("🇨🇭🇩🇪", 2), ("❤️", 1), ("กำ", 1), ("한국어", 3), ("\u1112\u1161\u11AB", 1), ("हिन्दी", 3), ("\uD83D", 1), ("", 0),
        })
        {
            // Hindi: how many depends on the version of the rules.
            var counted = Characters.Count(text);
            Check(counted == count || (count == 3 && text[0] == 'ह' && counted is 2 or 4), $"{text} has {count}", counted.ToString());
        }
        Check(Characters.Prefix("Zu\u0308rich", 2) == "Zu\u0308" && Characters.Prefix("ab", 5) == "ab", "none is cut in half");
    }

    private static void TidyUp()
    {
        Section("Live clean-up");
        Check(Tidy.Preview("Ähm, kannst du bitte äh das Meeting") == "Kannst du bitte das Meeting", "filler sounds go",
            Tidy.Preview("Ähm, kannst du bitte äh das Meeting"));
        Check(Tidy.Preview("mit mit Sandra") == "mit Sandra", "stutters go");
        Check(Tidy.Preview("Die Leute, die die Tür öffnen") == "Die Leute, die Tür öffnen", "in the preview only");
        Check(Tidy.Preview("Das, das weiss ich") == "Das, das weiss ich", "grammar stays");
        Check(Tidy.Preview("um acht Uhr um die Ecke") == "um acht Uhr um die Ecke", "German \"um\" is a word");
        Check(Tidy.FillersRemoved("die die Tür ähm\n\nneu") == "die die Tür\n\nneu", "wording is untouched", Tidy.FillersRemoved("die die Tür ähm\n\nneu"));
        Check(Tidy.Preview("ähm") == "", "nothing but fillers is nothing");
        Check(Tidy.Preview("20 20") == "20 20", "numbers may repeat");
    }

    private static void Trust()
    {
        Section("Trust in the cleaned text");
        const string @long = "ähm also kannst du bitte das Meeting mit Sandra auf Dienstag nein auf Mittwoch um vierzehn Uhr verschieben und ihr sagen dass das Budget steht";
        Check(Plausibility.Check(@long, "Kannst du bitte das Meeting mit Sandra auf Mittwoch um 14 Uhr verschieben und ihr sagen, dass das Budget steht?") is null, "a good result is trusted");
        Check(Plausibility.Check(@long, "") == Doubt.Empty, "nothing at all is not");
        Check(Plausibility.Check(@long, "Kannst du bitte.") == Doubt.Shrunk, "nor is a fragment");
        Check(Plausibility.Check(@long, "Kannst du bitte das Meeting mit Sandra auf Mittwoch um 14 Uhr abhalten") == Doubt.EndMissing, "nor is a text without its end");
        Check(Plausibility.Check("lösch bitte die alte Datei auf dem Server", "Die alte Datei auf dem Server.") == Doubt.Obeyed, "a command that was carried out is noticed");
        Check(Plausibility.Check("lösch bitte die alte Datei auf dem Server", "Lösch bitte die alte Datei auf dem Server.") is null, "a command that was written down is fine");
        Check(Plausibility.Check("ich habe die Datei gelöscht", "Ich habe die Datei gelöscht.") is null, "the past tense is no command");
        Check(Plausibility.Check("ja", "Ja.") is null, "short answers pass");
        Check(Plausibility.Check("", "") is null, "silence is silence");
        Check(Plausibility.Check("ähm äh", "") is null, "clearing your throat is too");
        Check(Plausibility.Check("wir treffen uns am Montag ach nein quatsch am Dienstag", "Wir treffen uns am Dienstag.") is null, "a self-correction is not a loss");

        // Numbers are said in one way and written in another.
        foreach (var (heard, cleaned) in new[]
        {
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
        })
        {
            var doubt = Plausibility.Check(heard, cleaned);
            Check(doubt is null, "right: " + cleaned.Substring(0, Math.Min(52, cleaned.Length)).Replace('\n', ' '), doubt?.ToString() ?? "");
        }
        const string first = "der neue Lieferant aus Winterthur hat gestern angerufen und möchte die Verpackungen ab nächstem Monat in einer anderen Farbe liefern";
        const string second = "ausserdem hat Frau Keller gekündigt und die Rechnung über zwölftausend Franken ist noch offen bitte überweise das heute noch damit wir nicht gemahnt werden";
        foreach (var (heard, cleaned, name) in new[]
        {
            (first + " " + second, first, "the second half is missing"),
            (first + " " + second, second, "the first half is missing"),
            (first + " " + second + " " + first.Replace("Winterthur", "Olten"), first + ". " + first, "the middle is missing"),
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
        })
        {
            Check(Plausibility.Check(heard, cleaned) is not null, "wrong: " + name);
        }
        Check(new[] { "zweitausendsechsundzwanzig", "einundzwanzigsten", "dreissig", "siebzehn", "zwölften", "seventy", "14", "hundertfünfzig" }.All(Plausibility.IsNumber),
            "number words are recognised");
        var others = new[] { "einladung", "unter", "achtung", "tennis", "zweifel", "forest", "elfenbein", "enten" }.Where(Plausibility.IsNumber).ToArray();
        Check(others.Length == 0, "and not confused with others", string.Join(" ", others));
    }

    // ------------------------------------------------------------ the key

    private static void Gestures()
    {
        Section("The key");
        var key = new KeyGesture();
        Check(key.Down(0) == GestureAction.Start && key.Up(2) == GestureAction.Finish && !key.IsActive, "hold and let go");
        Check(key.Down(3) == GestureAction.Start && key.Down(3.1) == GestureAction.None && key.Up(5) == GestureAction.Finish, "repeated key-downs do nothing");

        key = new KeyGesture();
        Check(key.Down(0) == GestureAction.Start && key.Up(0.1) == GestureAction.Wait, "a tap waits");
        Check(key.Expire(0.45) == GestureAction.TooShort && !key.IsActive, "and ends quietly");
        Check(key.Expire(1) == GestureAction.None, "only once");

        key = new KeyGesture();
        key.Down(0);
        key.Up(0.1);
        Check(key.Down(0.3) == GestureAction.Lock && key.Up(0.4) == GestureAction.None && key.IsActive, "two taps go hands-free");
        Check(key.Expire(0.5) == GestureAction.None, "the old timer does not stop it");
        Check(key.Down(60) == GestureAction.Finish && key.Up(60.1) == GestureAction.None && !key.IsActive, "the next tap ends it");
        Check(key.Down(61) == GestureAction.Start, "and the one after starts again");

        key = new KeyGesture();
        key.Down(0);
        Check(key.OtherKey(0.2) == GestureAction.Discard, "right Ctrl and C is a shortcut");
        Check(key.Up(0.3) == GestureAction.None && key.Down(1) == GestureAction.Start, "letting go of it does nothing");
        Check(key.OtherKey(3) == GestureAction.None, "a key hit late does not end a dictation");
        Check(key.Escape() == GestureAction.Cancel && key.Up(4) == GestureAction.None && !key.IsActive, "Escape cancels");
        Check(key.Escape() == GestureAction.None, "and otherwise belongs to other apps");

        key = new KeyGesture();
        key.LockFromOutside();
        Check(key.IsActive && key.OtherKey(1) == GestureAction.None, "typing is fine when hands-free");
        Check(key.Down(5) == GestureAction.Finish, "the key ends what the mouse began");

        key = new KeyGesture();
        key.Down(0);
        key.Reset(keyDown: true);
        Check(!key.IsActive && key.Down(1) == GestureAction.None && key.Up(2) == GestureAction.None && key.Down(3) == GestureAction.Start,
            "after the time limit the held key does not start over");
    }

    // ------------------------------------------------------------ addresses

    private static void AddressesAtHome()
    {
        Section("At home or on the internet");
        Check(new[] { "fritz.box", "nas.fritz.box:4000", "192.168.1.20:4000" }.All(text => ServerAddress.Parse(text)?.IsEncrypted == false), "http at home");
        Check(new[] { "example.box", "litellm.example.com" }.All(text => ServerAddress.Parse(text)?.IsEncrypted == true), "https everywhere else");
    }

    private static void Addresses()
    {
        Section("Server address");
        static string Text(string input) => ServerAddress.Parse(input)?.Text ?? "nil";
        Check(Text("litellm.example.com") == "https://litellm.example.com", "a domain gets https");
        Check(Text(" https://litellm.example.com/ ") == "https://litellm.example.com", "blanks and slash go");
        Check(Text("192.168.1.20:4000") == "http://192.168.1.20:4000", "a home address gets http", Text("192.168.1.20:4000"));
        Check(Text("localhost:4000/v1") == "http://localhost:4000", "/v1 goes");
        Check(Text("https://ai.example.com/ui/") == "https://ai.example.com" && Text("https://ai.example.com/ui/login?x=1#y") == "https://ai.example.com", "/ui goes");
        Check(Text("https://example.com/litellm/v1/") == "https://example.com/litellm", "a sub-path stays");
        Check(Text("HTTPS://Host.Example.com") != "nil", "capital letters are fine");
        Check(Text("https://user:secret@example.com") == "https://example.com", "a password in the address is dropped");
        Check(new[] { "", "   ", "ftp://x.com", "https://", "a b", "https://host:port", "host:99999", "[::1", "https://a_%zz b" }.All(text => Text(text) == "nil"), "nonsense is refused",
            string.Join(" ", new[] { "", "   ", "ftp://x.com", "https://", "a b", "https://host:port", "host:99999", "[::1" }.Select(Text)));
        Check(ServerAddress.Parse("https://a.com/x")?.WebSocketUrl("/live").AbsoluteUri == "wss://a.com/x/live", "https becomes wss");
        Check(ServerAddress.Parse("http://nas:4000")?.WebSocketUrl("/live").AbsoluteUri == "ws://nas:4000/live", "http becomes ws");
        Check(Text("wss://a.com") == "https://a.com" && Text("ws://a.com") == "http://a.com", "and the other way round");
        Check(Text("100.100.1.1:4000") == "http://100.100.1.1:4000", "Tailscale counts as home");
        Check(ServerAddress.Parse("8.8.8.8")?.IsEncrypted == true, "a public address does not");
        Check(ServerAddress.Parse("nas:4000")?.IsLocal == true && ServerAddress.Parse("mac.local")?.IsLocal == true, "so do short names");
        Check(Text("[::1]:4000") == "http://[::1]:4000" && ServerAddress.Parse("[::1]:4000")?.Host == "::1", "IPv6 works", Text("[::1]:4000"));
        Check(ServerAddress.Parse("a.com/")! == ServerAddress.Parse("https://a.com")!, "two ways to write it are one address");
    }

    // ------------------------------------------------------------ messages

    private static object? At(object? json, params string[] path)
    {
        foreach (var key in path) json = (json as Dictionary<string, object?>)?.TryGetValue(key, out var value) == true ? value : null;
        return json;
    }

    private static void JsonText()
    {
        Section("JSON");
        const string all = "{\"a\":[1,-2.5,1e3,0.1,true,false,null],\"b\":{\"c\":\"\\\"\\\\\\n\\u001f äöü 👍\"},\"d\":[],\"e\":{}}";
        var read = Json.Parse(all);
        Check(Same(((List<object?>)At(read, "a")!).Take(4), 1.0, -2.5, 1000.0, 0.1), "numbers");
        Check(At(read, "b", "c") is "\"\\\n\u001f äöü 👍", "text and escapes");
        Check(Json.Write(read) == all.Replace("1e3", "1000"), "written as it was read", Json.Write(read));
        Check(Json.Parse(" \"\\ud83d\\udc4d \\/ \\ud83d\" \n") is "👍 / \uFFFD", "half a character does no harm");
        Check(Json.Write(new Dictionary<string, object?> { ["n"] = 7, ["l"] = 1_790_000_000_123L, ["w"] = new[] { "x" } }) == "{\"n\":7,\"l\":1790000000123,\"w\":[\"x\"]}", "numbers and lists of every kind");
        var broken = new[] { "", "{", "[1,]", "{\"a\"}", "{a:1}", "01", "1.", "-", "+1", "nul", "\"a", "\"\n\"", "\"\\x\"", "1 2", "[1}", "NaN", "\"\\u12g4\"", new string('[', 100_000) };
        Check(broken.All(text => { try { Json.Parse(text); return false; } catch (FormatException) { return true; } }), "broken text is refused");
    }

    private static void Messages()
    {
        Section("Gemini messages");
        var setup = At(Json.Parse(GeminiLive.Setup(GeminiMode.Smart, new[] { "de-DE" }, new[] { "Müller \"AG\"" })), "setup");
        Check(At(setup, "model") is "models/gemini-transcribe-live-1", "names the model");
        Check(At(setup, "inputAudioTranscription", "mode") is "SMART", "asks for SMART");
        Check(At(setup, "inputAudioTranscription", "languageCodes") is List<object?> { Count: 1 } languages && languages[0] is "de-DE", "passes the language");
        Check(At(setup, "inputAudioTranscription", "customVocabulary") is List<object?> { Count: 1 } words && words[0] is "Müller \"AG\"", "passes the dictionary");
        Check(At(setup, "realtimeInputConfig", "automaticActivityDetection", "disabled") is true, "turns Google's pause detection off");
        var plain = GeminiLive.Setup(GeminiMode.Smart, Array.Empty<string>(), Array.Empty<string>());
        Check(plain == "{\"setup\":{\"generationConfig\":{\"responseModalities\":[\"TEXT\"]},\"inputAudioTranscription\":{\"mode\":\"SMART\"},"
            + "\"model\":\"models/gemini-transcribe-live-1\",\"realtimeInputConfig\":{\"automaticActivityDetection\":{\"disabled\":true}}}}", "leaves out what is not set", plain);

        var audio = Json.Parse(GeminiLive.Audio(new ArraySegment<byte>(new byte[] { 0, 1, 2, 3, 0 }, 1, 3)));
        Check(At(audio, "realtimeInput", "audio", "data") is "AQID", "audio is valid JSON");

        Check(Same(GeminiLive.Events("{\"setupComplete\":{}}"), new GeminiEvent(GeminiEventKind.SetupComplete)), "setup complete");
        Check(Same(GeminiLive.Events("{\"serverContent\":{\"interimInputTranscription\":{\"text\":\"hallo\"}}}"), new GeminiEvent(GeminiEventKind.Interim, "hallo")), "interim text");
        Check(Same(GeminiLive.Events("{\"serverContent\":{\"turnComplete\":true,\"inputTranscription\":{\"text\":\"Hallo.\"}}}"),
            new GeminiEvent(GeminiEventKind.Final, "Hallo."), new GeminiEvent(GeminiEventKind.Complete)), "text comes before completion");
        Check(Same(GeminiLive.Events("{\"serverContent\":{\"inputTranscription\":{}}}"), new GeminiEvent(GeminiEventKind.Final)), "an unset text is an empty text");
        Check(Same(GeminiLive.Events("{\"error\":{\"code\":\"gemini_key_missing\",\"message\":\"no key\"}}"),
            new GeminiEvent(GeminiEventKind.Failure, "gemini_key_missing", "no key")), "errors of the relay");
        Check(Same(GeminiLive.Events("{\"error\":{\"code\":503}}"), new GeminiEvent(GeminiEventKind.Failure, "503", "503")), "errors with a number");
        Check(new[] { "not json", "[]", "{\"usageMetadata\":{}}" }.All(text => GeminiLive.Events(text).Count == 0), "everything else is ignored");
    }

    private static void Targets()
    {
        Section("The way to Gemini");
        var google = new Target.Google("AIzaSecret");
        var own = new Target.Server(ServerAddress.Parse("https://a.com/x")!, "sk-1");
        if (Environment.GetEnvironmentVariable("OPENWHISPER_GEMINI_BASE") is null)
        {
            Check(google.Url.AbsoluteUri == "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent",
                "Google's address", google.Url.AbsoluteUri);
        }
        Check(google.Header == ("x-goog-api-key", "AIzaSecret"), "with Google's header");
        Check(!google.Url.AbsoluteUri.Contains("AIzaSecret"), "and the key never in the address");
        Check(own.Url.AbsoluteUri == "wss://a.com/x/gemini/openwhisper/live?model=gemini-transcribe-live-1", "the server's address");
        Check(own.Header == ("Authorization", "Bearer sk-1"), "with the server's header");
        Check(!$"{google} {own} {new Utterance.Settings(own, GeminiMode.Smart, Array.Empty<string>(), Array.Empty<string>())}".Contains("sk-1"), "a key that is printed by mistake does not show");
        Check(!new Target.Google("AIza\nSecret").IsKeyUsable && !new Target.Google("schlüssel").IsKeyUsable && !new Target.Google("").IsKeyUsable && google.IsKeyUsable, "what cannot be a key is noticed");

        static string Code(LiveError? error) => error is { Kind: LiveErrorKind.Rejected } ? error.Code : "none";
        Check(Code(google.Refusal(429)) == "gemini_quota", "429 is the quota");
        Check(new[] { 400, 401, 403, 404 }.All(status => Code(google.Refusal(status)) == "gemini_refused"), "other 4xx are a refusal");
        Check(new[] { 302, 500, 503 }.All(status => Code(google.Refusal(status)) == "gemini_unreachable"), "the rest is Google's own trouble");
        Check(own.Refusal(403) == LiveError.Refused(403), "a server's status stays a status");
        Check(google.Refusal(407).Kind == LiveErrorKind.Unreachable && own.Refusal(407).Kind == LiveErrorKind.Unreachable, "407 comes from a proxy and says nothing about the key");
        var passing = new[] { ProblemKind.NoAnswer, ProblemKind.HostNotFound, ProblemKind.GeminiUnreachable, ProblemKind.ServerError };
        var lasting = new[] { ProblemKind.GeminiKeyRefused, ProblemKind.KeyRefused, ProblemKind.RelayMissing, ProblemKind.NotLiteLLM };
        Check(passing.All(kind => new ConnectionProblem(kind).IsPassing) && !lasting.Any(kind => new ConnectionProblem(kind).IsPassing), "being offline says nothing about the key either");

        Check(new[] { 1003, 1007, 1008 }.All(code => Code(google.Closing(code, "")) == "gemini_refused"), "refused after connecting");
        Check(new[] { 1002, 1009, 1011, 4000 }.All(code => Code(google.Closing(code, "x")) == "gemini_unreachable"), "broken off by Google");
        Check(new[] { 0, 1000, 1001, 1005, 1006, 1015 }.All(code => google.Closing(code, "x") is null), "a normal end or none says nothing");
        Check(Code(google.Closing(1011, "You exceeded your current Quota")) == "gemini_quota" && Code(google.Closing(1008, "RESOURCE_EXHAUSTED")) == "gemini_quota", "the quota has many codes");
        Check(google.Closing(1007, "API key AIzaSecret not valid")?.Message == "API key *** not valid", "the key is not repeated");
        Check(google.Closing(1011, "")?.Message.Contains("1011") == true, "without a reason there is the code");
        Check(Code(own.Closing(1008, "x")) == "gemini_refused" && own.Closing(1011, "x") is null, "a server's close as before");

        Check(Code(google.Failure("RESOURCE_EXHAUSTED", "x")) == "gemini_quota" && Code(google.Failure("429", "x")) == "gemini_quota", "Google's word for the quota");
        Check(Code(google.Failure("UNAVAILABLE", "x")) == "gemini_unreachable" && Code(google.Failure("503", "x")) == "gemini_unreachable", "for being away");
        Check(google.Failure("UNAUTHENTICATED", "AIzaSecret?") == LiveError.Rejected("gemini_refused", "***?"), "and for the key");
        Check(own.Failure("gemini_key_missing", "x") == LiveError.Rejected("gemini_key_missing", "x"), "the relay's codes stay");
        Check(LiveError.Rejected("gemini_quota", "").IsWorthRetrying && !LiveError.Rejected("gemini_refused", "").IsWorthRetrying
            && LiveError.Refused(503).IsWorthRetrying && !LiveError.Refused(401).IsWorthRetrying, "waiting helps against a quota, not against a wrong key");
        Check(!LiveError.Unreachable("host.example").ForLog.Contains("example") && LiveError.Refused(401).ForLog == "refused, status 401", "the log names no server");
    }

    private static void YourWords()
    {
        Section("Your words");
        Check(Same(Vocabulary.Parse(" Müller AG,Zürich ;\n Q3-Budget,, zürich,"), "Müller AG", "Zürich", "Q3-Budget"), "commas separate, doubles go",
            string.Join("|", Vocabulary.Parse(" Müller AG,Zürich ;\n Q3-Budget,, zürich,")));
        Check(Vocabulary.Parse("  , ").Count == 0, "nothing stays nothing");
        Check(Vocabulary.Parse(new string('a', 81)).Count == 0, "a paragraph is not a word");
        Check(Same(Vocabulary.Parse(Vocabulary.Text(new[] { "OpenWhisper", "Sandra Aebischer" })), "OpenWhisper", "Sandra Aebischer"), "there and back");
    }

    private static void CollectTurn()
    {
        Section("Collecting a turn");
        var smart = new TurnText(GeminiMode.Smart);
        smart.ApplyInterim("ähm hallo");
        smart.ApplyInterim("ähm hallo Welt");
        Check(smart.Preview == "ähm hallo Welt" && !smart.HasFinal, "interim text replaces itself");
        smart.ApplyFinal("Hallo Welt.");
        Check(smart.Finished == "Hallo Welt." && smart.Heard == "ähm hallo Welt", "both versions are kept");
        smart.ApplyFinal("");
        Check(smart.Finished == "Hallo Welt.", "a message without text wipes nothing");
        smart.ApplyFinal("Hallo Welt. Wie geht's?");
        Check(smart.Finished == "Hallo Welt. Wie geht's?", "SMART replaces");

        var words = new TurnText(GeminiMode.Verbatim);
        words.ApplyFinal("Hallo Welt.");
        words.ApplyInterim("wie geht");
        Check(words.Preview == "Hallo Welt. wie geht", "the preview shows both parts");
        words.ApplyFinal("Wie geht's?");
        Check(words.Finished == "Hallo Welt. Wie geht's?", "VERBATIM adds");
        words.ApplyFinal("Hallo Welt. Wie geht's? Gut.");
        Check(words.Finished == "Hallo Welt. Wie geht's? Gut.", "unless the text is repeated");

        var restarted = new TurnText(GeminiMode.Smart);
        restarted.ApplyInterim("das ist ein ziemlich langer erster Satz gewesen");
        restarted.ApplyInterim("und jetzt");
        Check(restarted.Heard == "das ist ein ziemlich langer erster Satz gewesen und jetzt", "a server that starts over loses nothing", restarted.Heard);
    }

    // ------------------------------------------------------------ what is drawn

    private static void Card()
    {
        Section("The live card");
        var metrics = new CardLayout.Metrics(100, 20, 5, 10);
        CardLayout Layout(string text)
        {
            var tracker = new WordTracker();
            tracker.Update(text);
            return CardLayout.Make(tracker.Words, metrics, word => word.Length * 10);
        }
        var two = Layout("aaaa bbbb cc");
        Check(Same(two.Items.Select(item => item.Y), 0, 0, 20) && two.Items[1].X == 45 && two.Height == 40, "words wrap");
        Check(Same(Layout("a\nb\n\nc").Items.Select(item => item.Y), 0, 20, 50), "lines and paragraphs are kept");
        Check(Layout("aaaaaaaaaaaaaaaaaaaaaa").Items[0].Width == 100, "an endless word does not leave the card");
        Check(Layout("").Height == 0, "nothing takes no room");

        var @long = Layout(string.Join(" ", Enumerable.Range(0, 2_000).Select(index => "wort" + index)));
        var shown = @long.Shown(100, 20);
        Check(shown.Count < 20 && shown[shown.Count - 1].Id == @long.Items[@long.Items.Count - 1].Id, "only visible lines are drawn", shown.Count.ToString());
        Check(@long.Scroll(100) == @long.Height - 100 && two.Scroll(100) == 0, "the end stays in view");
        var more = Layout(string.Join(" ", Enumerable.Range(0, 2_001).Select(index => "wort" + index)));
        Check(@long.Items.Zip(more.Items, (a, b) => a.X == b.X && a.Y == b.Y).All(same => same), "new words do not move old ones");
    }

    private static void Waves()
    {
        Section("Waves");
        Check(Meter.Loudness(0) == 0 && Meter.Loudness(1) == 1, "the scale has two ends");
        Check(Meter.Loudness(0.025) > 0.5, "normal speech moves the bars well", Meter.Loudness(0.025).ToString());
        Check(Meter.Loudness(0.0012) < 0.1, "a quiet room does not", Meter.Loudness(0.0012).ToString());
        var meter = new Meter();
        meter.Note(new short[100]);
        Check(meter.IsDead, "pure zeros are a dead microphone");
        meter.Note(Enumerable.Repeat((short)-3_000, 100).ToArray());
        Check(!meter.IsDead && meter.Peak > 0.5, "sound is not");
        var level = meter.Level;
        meter.Reset();
        meter.Note(Enumerable.Range(0, 200).Select(index => index % 2 == 0 ? unchecked((byte)(-3_000 & 0xFF)) : unchecked((byte)(-3_000 >> 8))).ToArray());
        Check(Math.Abs(meter.Level - level) < 1e-9, "bytes measure the same as samples");

        var motion = new WaveMotion(15);
        for (var frame = 0; frame < 60; frame++) motion.Step(0.8, frame / 60.0);
        Check(motion.Heights.All(height => height is >= 0 and <= 1) && motion.Heights[7] > motion.Heights[0], "bars stay in range, highest in the middle");
        for (var frame = 60; frame < 180; frame++) motion.Step(0, frame / 60.0);
        Check(motion.Heights.All(height => height < 0.05), "and come to rest");
        Check(WaveMotion.Thinking(15, 12.3).All(height => height is >= 0 and <= 1), "the waiting wave stays in range");
    }

    private static void Languages()
    {
        Section("Languages");
        Check(SpokenLanguage.OfSystem(new[] { "de-CH", "en" }).Id == "de-DE", "a Swiss computer speaks German");
        Check(SpokenLanguage.OfSystem(new[] { "xx" }).Id == "" && SpokenLanguage.OfSystem(Array.Empty<string>()).Id == "", "an unknown one is automatic");
        Check(SpokenLanguage.OfSystem(new[] { "fil-PH" }).Id == "" && SpokenLanguage.OfSystem(new[] { "kok-IN" }).Id == "", "Filipino is not Finnish, Konkani not Korean");
        Check(SpokenLanguage.OfSystem(new[] { "fi-FI" }).Id == "fi-FI" && SpokenLanguage.OfSystem(new[] { "fi" }).Id == "fi-FI"
            && SpokenLanguage.OfSystem(new[] { "zh-Hant-TW" }).Id == "zh-CN", "with and without a region or a script");
        Check(SpokenLanguage.Find("fr-FR").Name == "Français" && SpokenLanguage.Find("?") == SpokenLanguage.Automatic, "found by its code");
        Check(SpokenLanguage.All.Select(language => language.Id).Distinct().Count() == SpokenLanguage.All.Count, "no duplicates");
    }

    private static void History()
    {
        Section("History");
        var now = new DateTime(2026, 5, 1, 12, 0, 0, DateTimeKind.Utc);
        Entry Said(string text, double hoursAgo) => new(now.AddHours(-hoursAgo), 2, text);
        var old = new[] { Said("b", 2), Said("a", 3) };
        var all = Archive.Merge(new[] { Said("c", 1), old[0] }, old);
        Check(Same(all.Select(entry => entry.Text), "c", "b", "a"), "two halves become one, nothing twice", string.Join(" ", all));
        var full = new Entry(now, 1.5, "Zwei", "äh zwei", "Word");
        Check(Archive.Decode(Archive.Encode(new[] { full })).Single() == full, "written and read again it is the same");
        foreach (var broken in new[] { "", "{}", "[{\"text\":1}]", "[{\"text\":\"a\",\"date\":\"x\",\"duration\":1}]" })
        {
            var isRefused = false;
            try { Archive.Decode(broken); } catch (FormatException) { isRefused = true; }
            Check(isRefused, "not a history: " + broken);
        }

        UnsentTake Kept(double days, double seconds = 10) => new(days + ".pcm", now.AddDays(-days), seconds);
        var takes = new[] { Kept(0.5), Kept(2), Kept(29), Kept(31) };
        Check(Same(Archive.Expired(takes, true, now), takes[3]), "an unsent recording goes after a month");
        Check(Same(Archive.Expired(takes, false, now), takes[1], takes[2], takes[3]), "without a history after a day");
        var large = new[] { Kept(0.1, 9_000), Kept(0.2, 9_000), Kept(0.3) };
        Check(Same(Archive.Expired(large, true, now), large[1], large[2]), "and the oldest first when they take up too much room");
    }

    /// What is on the disk may only be written over once it has been read.
    private static void FilesInUse()
    {
        Section("Files somebody else holds");
        var folder = Path.Combine(Path.GetTempPath(), "OpenWhisper-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        try
        {
            var file = Path.Combine(folder, "a.json");
            var aside = Path.Combine(folder, "aside.json");
            static string Understand(string text) => text == "broken" ? throw new FormatException() : text;
            Check(OwnFile.Load(file, aside, Understand, out _) == FileState.Missing, "a first start has no file");
            File.WriteAllText(file, "möglich");
            Check(OwnFile.Load(file, aside, Understand, out var text) == FileState.Read && text == "möglich", "it is read", text ?? "");
            using (new FileStream(file, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                Check(OwnFile.Load(file, aside, Understand, out text, attempts: 2) == FileState.Held && text is null, "a locked one is known to be unknown");
            Check(File.ReadAllText(file) == "möglich" && !File.Exists(aside), "and stays where it is");
            var other = new FileStream(file, FileMode.Open, FileAccess.ReadWrite, FileShare.None);
            Task.Delay(250).ContinueWith(_ => other.Dispose());
            Check(OwnFile.Load(file, aside, Understand, out text, attempts: 25) == FileState.Read && text == "möglich", "a short lock is waited for");
            File.WriteAllText(file, "broken");
            File.WriteAllText(aside, "from before");
            Check(OwnFile.Load(file, aside, Understand, out _) == FileState.PutAside && !File.Exists(file)
                && File.ReadAllText(aside) == "broken", "a broken one is put aside");
        }
        finally { Directory.Delete(folder, true); }
    }

    private static void Queue()
    {
        Section("One after the other");
        var queue = new SerialQueue();
        var order = new List<int>();
        for (var index = 0; index < 10_000; index++) { var number = index; queue.Post(() => order.Add(number)); }
        Check(queue.Sync(() => order.Count) == 10_000 && order.SequenceEqual(Enumerable.Range(0, 10_000)), "everything in its order");
        Check(queue.Sync(() => queue.Sync(() => 1)) == 1, "asking from the inside does not lock up");
        var rang = 0;
        queue.After(0.02, () => rang += 1);
        queue.After(0.02, () => rang += 10).Dispose();
        System.Threading.Thread.Sleep(300);
        Check(queue.Sync(() => rang) == 1, "a delay can be called off");
    }
}
