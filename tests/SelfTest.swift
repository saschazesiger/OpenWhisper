import AppKit
import CoreGraphics
import Foundation

// The parts that need macOS: real key events, the drawing tools, old files.

@MainActor private var failures = 0
@MainActor private var checks = 0

@MainActor
private func check(_ condition: Bool, _ description: String, _ detail: String = "") {
    checks += 1
    if !condition { failures += 1 }
    print(condition ? "  ok    \(description)" : "  FAIL  \(description)  [\(detail)]")
}

@MainActor private func section(_ title: String) { print("\n\(title)") }

@main
enum SelfTest {
    @MainActor
    static func main() async {
        _ = NSApplication.shared
        await listener()
        keys()
        history()
        preferences()
        live()
        texts()
        print("\n\(checks - failures)/\(checks) checks passed")
        exit(failures == 0 ? 0 : 1)
    }

    // ------------------------------------------------------------ keyboard

    @MainActor
    static func listener() async {
        section("Key events")
        final class Heard { var actions: [KeyGesture.Action] = [] }
        let heard = Heard()
        let listener = KeyListener()
        listener.onAction = { heard.actions.append($0) }

        func event(_ code: CGKeyCode, _ type: CGEventType, _ flags: UInt64 = 0, mark: Int64 = 0) -> CGEvent {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: type != .keyUp)!
            event.type = type
            event.flags = CGEventFlags(rawValue: flags)
            event.setIntegerValueField(.eventSourceUserData, value: mark)
            return event
        }
        func settle() async { try? await Task.sleep(nanoseconds: 40_000_000) }
        let right = ModifierKey.rightCommand.mask | CGEventFlags.maskCommand.rawValue
        let left = ModifierKey.leftCommand.mask | CGEventFlags.maskCommand.rawValue

        listener.use(.rightCommand, paused: false)
        check(!listener.handle(type: .flagsChanged, event: event(54, .flagsChanged, right)), "a modifier is never swallowed")
        try? await Task.sleep(nanoseconds: 350_000_000)
        _ = listener.handle(type: .flagsChanged, event: event(54, .flagsChanged))
        await settle()
        check(heard.actions == [.start, .finish], "right Command down and up is one dictation", "\(heard.actions)")

        heard.actions = []
        _ = listener.handle(type: .flagsChanged, event: event(55, .flagsChanged, left))
        _ = listener.handle(type: .flagsChanged, event: event(55, .flagsChanged))
        await settle()
        check(heard.actions.isEmpty, "left Command is another key")

        _ = listener.handle(type: .flagsChanged, event: event(54, .flagsChanged, right))
        check(!listener.handle(type: .keyDown, event: event(8, .keyDown, right)), "Command-C reaches the app")
        _ = listener.handle(type: .flagsChanged, event: event(54, .flagsChanged))
        await settle()
        check(heard.actions == [.start, .discard], "and is no dictation", "\(heard.actions)")

        heard.actions = []
        _ = listener.handle(type: .flagsChanged, event: event(54, .flagsChanged, right))
        _ = listener.handle(type: .keyDown, event: event(9, .keyDown, right, mark: KeyListener.ownMark))
        await settle()
        check(heard.actions == [.start], "the app's own Command-V does not disturb", "\(heard.actions)")
        check(listener.handle(type: .keyDown, event: event(53, .keyDown)), "Escape is swallowed while dictating")
        await settle()
        check(heard.actions == [.start, .cancel], "and cancels")
        _ = listener.handle(type: .flagsChanged, event: event(54, .flagsChanged))
        check(!listener.handle(type: .keyDown, event: event(53, .keyDown)), "otherwise Escape belongs to the app")

        heard.actions = []
        listener.use(Hotkey(kind: .modifier, modifier: .fn, keyCode: nil, flags: 0), paused: false)
        let fn = CGEventFlags.maskSecondaryFn.rawValue
        _ = listener.handle(type: .keyDown, event: event(123, .keyDown, fn))
        await settle()
        check(heard.actions.isEmpty, "an arrow key is not Fn")
        _ = listener.handle(type: .flagsChanged, event: event(63, .flagsChanged, fn))
        await settle()
        check(heard.actions == [.start], "Fn is")

        heard.actions = []
        let option = CGEventFlags.maskAlternate.rawValue
        listener.use(Hotkey(kind: .key, modifier: nil, keyCode: 49, flags: option), paused: false)
        check(!listener.handle(type: .keyDown, event: event(49, .keyDown)), "a plain space is typed")
        check(listener.handle(type: .keyDown, event: event(49, .keyDown, option)), "Option-Space is not")
        let again = event(49, .keyDown, option)
        again.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        check(listener.handle(type: .keyDown, event: again), "nor are its repetitions")
        try? await Task.sleep(nanoseconds: 350_000_000)
        check(listener.handle(type: .keyUp, event: event(49, .keyUp)), "nor its end")
        await settle()
        check(heard.actions == [.start, .finish], "and it dictates", "\(heard.actions)")

        heard.actions = []
        listener.use(.rightCommand, paused: true)
        _ = listener.handle(type: .flagsChanged, event: event(54, .flagsChanged, right))
        await settle()
        check(heard.actions.isEmpty, "a paused key does nothing")
    }

    @MainActor
    static func keys() {
        section("Key names")
        check(KeyNames.name(for: 49) == "Space" && KeyNames.name(for: 105) == "F13", "special keys")
        check(KeyNames.name(for: 0).count == 1, "letters come from the layout", KeyNames.name(for: 0))
        check(KeyNames.code(for: "v") != nil, "the V key is found", "\(String(describing: KeyNames.code(for: "v")))")
        let old = #"{"kind":"modifier","modifier":"rightOption","flags":0}"#
        check((try? JSONDecoder().decode(Hotkey.self, from: Data(old.utf8)))?.modifier == .rightOption, "a key from version 1 still works")
    }

    // ------------------------------------------------------------ data

    @MainActor
    static func history() {
        section("History")
        let old = """
        [{"id":"7E1B9E0C-5B0E-4C0B-9C39-0F7E8C2A4C11","date":"2026-08-29T10:11:12Z","duration":4.2,"model":"google/x",
          "text":"Hallo Welt","cost":0.001,"audioTokens":10,"outputTokens":3,"language":"auto","style":"clean",
          "rawText":"ähm Hallo Welt","rewriteModel":"y","rewriteCost":0.0001},
         {"id":"7E1B9E0C-5B0E-4C0B-9C39-0F7E8C2A4C12","date":"2026-08-29T10:11:13Z","duration":1,"model":"google/x",
          "text":"Zwei","language":"auto","style":"clean"}]
        """
        let entries = History.decode(Data(old.utf8))
        check(entries?.count == 2 && entries?[0].rawText == "ähm Hallo Welt", "a history from version 1 opens")
        check(entries?[0].words == 2, "words are counted")
        check(History.decode(Data("{broken".utf8)) == nil, "a broken file is noticed")
        check(History.shared.search("sandra").count == 1 && History.shared.search("SLACK").count == 1, "search finds text and app")
        let now = Date()
        func take(_ hours: Double, seconds: TimeInterval = 10) -> UnsentTake {
            UnsentTake(url: URL(fileURLWithPath: "/nowhere/\(hours).pcm"), date: now.addingTimeInterval(-hours * 3_600), duration: seconds)
        }
        let takes = [take(1), take(25), take(29 * 24), take(31 * 24)]
        check(History.expired(takes, keepsHistory: true, now: now) == [takes[3]], "an unsent recording is kept for a month")
        check(History.expired(takes, keepsHistory: false, now: now) == Array(takes[1...]), "without a history for a day")
        let large = [take(1, seconds: 10_000), take(2, seconds: 10_000)]
        check(History.expired(large, keepsHistory: true, now: now) == [large[1]], "and the oldest go when there is too much")
        check(History.shared.search("  ").count == History.shared.entries.count, "an empty search shows everything")
    }

    @MainActor
    static func preferences() {
        section("Preferences")
        let preferences = Preferences.shared
        check(preferences.target == .google(key: "demo-not-a-real-key") && preferences.hasConnection, "straight to Google with a key")
        preferences.googleKey = ""
        check(!preferences.hasConnection && preferences.target == nil, "without one there is no connection")
        preferences.googleKey = "demo-not-a-real-key"

        preferences.usesServer = true
        check(preferences.target == .server(ServerAddress("https://litellm.example.com")!, key: "sk-demo-not-a-real-key"), "or through a server")
        preferences.server = "nonsense address"
        check(!preferences.hasConnection && preferences.target == nil, "a broken address is no connection")
        preferences.server = "https://litellm.example.com"

        let form = ConnectionModel.shared
        form.load()
        check(form.usesServer && form.server == preferences.server && form.isConnected, "the form opens with what is in use")
        form.edit(server: "https://other.example.com")
        check(!form.isConnected && preferences.server == "https://litellm.example.com" && preferences.isVerified, "typing changes the form only")
        form.edit(server: "https://litellm.example.com")
        check(form.isConnected, "and going back is no change")
        form.use(server: false)
        check(!form.isConnected && form.googleKey == "demo-not-a-real-key" && preferences.usesServer, "nor does looking at the other way")
        form.edit(googleKey: "short")
        check(form.state == .untested && form.canCheck, "a key can be checked")
        form.edit(googleKey: "  ")
        check(!form.canCheck, "blanks are no key")
        preferences.usesServer = false

        let navigation = Navigation.shared
        form.load()
        form.edit(googleKey: "")
        check(preferences.googleKey == "demo-not-a-real-key", "an empty field alone deletes nothing")
        form.edit(googleKey: "another-key")
        navigation.isConnecting = false
        check(preferences.googleKey == "demo-not-a-real-key" && preferences.isVerified, "nor does leaving with a key that was not checked")
        form.load()
        form.edit(googleKey: "")
        form.use(server: true)
        form.use(server: false)
        check(form.googleKey.isEmpty, "an emptied field stays empty")
        navigation.isConnecting = false
        check(preferences.googleKey.isEmpty && !preferences.isVerified && !preferences.hasConnection, "leaving it empty deletes the key")
        check(!preferences.apiKey.isEmpty, "and only that one")
        preferences.googleKey = "demo-not-a-real-key"
        form.load()
        check(form.state == .untested && form.canCheck, "a stored key that is not verified can be checked")
        preferences.isVerified = true
        check(!Log.snapshot().contains("not-a-real-key") && !Log.snapshot().contains("example.com"), "the diagnostics hold no key and no address")
    }

    // ------------------------------------------------------------ drawing

    @MainActor
    static func live() {
        section("Live text")
        let live = LiveText()
        live.show("ähm kannst du das Meeting auf vierzehn Uhr")
        let before = Dictionary(uniqueKeysWithValues: live.words.map { (Words.key($0.text), $0.id) })
        live.finish("Kannst du das Meeting auf 14 Uhr?")
        check(live.isFinal && live.words.count == 7, "the final text replaces the preview")
        check(live.words[3].id == before["meeting"], "known words stay")
        live.show("late preview")
        check(live.words.count == 7, "a late preview changes nothing")
        live.reset()
        check(live.words.isEmpty && !live.isFinal, "and it can start again")

        check(WordRuler.width("Meeting") > 30 && WordRuler.width("Meeting") == WordRuler.width("Meeting"), "words are measured")
        check(WordRuler.space > 2 && WordRuler.space < 10, "so is the space", "\(WordRuler.space)")
    }

    @MainActor
    static func texts() {
        section("Messages")
        let failures: [Dictation.Failure] = [
            .notSetUp, .microphoneNotAllowed, .microphoneAsked, .noMicrophone, .microphoneFailed("x"), .microphoneMuted,
            .keyRefused, .relayMissing, .offline, .gemini("x"), .googleAway, .quota, .noText, .server(500),
        ]
        for usesServer in [false, true] {
            let texts = failures.map { FailureText($0, usesServer: usesServer) }
            check(texts.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty && !$0.button.isEmpty },
                  "every failure says what to do", usesServer ? "server" : "Google")
        }
        let google: [Dictation.Failure] = [.notSetUp, .offline, .gemini("x"), .googleAway, .quota, .noText]
        check(google.allSatisfy { !(FailureText($0, usesServer: false).title + FailureText($0, usesServer: false).detail).contains("LiteLLM") },
              "without a server nobody hears about LiteLLM")
        check(Dictation.failure(from: LiveError.refused(status: 403)) == .keyRefused, "403 is about the key")
        check(Dictation.failure(from: LiveError.refused(status: 404)) == .relayMissing, "404 is about the extension")
        check(Dictation.failure(from: LiveError.rejected(code: "gemini_quota", message: "x")) == .quota, "a used-up quota has its own words")
        check(Dictation.failure(from: LiveError.rejected(code: "gemini_unreachable", message: "x")) == .googleAway, "Google away is not the same as Google refusing")
        check(Dictation.failure(from: LiveError.timeout) == .offline, "silence is about the network")
        check(Inserter.Field(isKnown: true, before: "a").needsSpace(before: "Hallo"), "a space between two words")
        check(!Inserter.Field(isKnown: true, before: " ").needsSpace(before: "Hallo"), "not after a space")
        check(!Inserter.Field(isKnown: true, before: "(").needsSpace(before: "Hallo"), "not after a bracket")
        check(!Inserter.Field(isKnown: true, before: "a").needsSpace(before: ", und"), "not before a comma")
        check(!Inserter.Field().needsSpace(before: "Hallo"), "not without knowing")
        let problems: [ConnectionProblem] = [.noAnswer(detail: ""), .geminiKeyRefused(detail: "x"), .geminiUnreachable(detail: "x"), .geminiQuota,
                                             .liveFailed(detail: "x")]
        check(problems.allSatisfy { !(ProblemText($0, usesServer: false).title + ProblemText($0, usesServer: false).detail).contains("LiteLLM") },
              "nor in the connection form")
    }
}
