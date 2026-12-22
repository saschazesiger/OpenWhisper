import AppKit

// Uses the finished app the way a person does: presses the key, clicks the
// bar, and looks at what arrives in a text field. Started by tests/e2e.sh,
// which provides the app, a stand-in for Google and a voice.

@main
enum EndToEnd {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = Tester()
        application.delegate = delegate
        application.run()
    }
}

/// Notices clicks that the bar's windows let through.
private final class Paper: NSTextView {
    var clicks: [NSPoint] = []
    override func mouseDown(with event: NSEvent) { clicks.append(NSEvent.mouseLocation) }
}

@MainActor
final class Tester: NSObject, NSApplicationDelegate {
    private let expected = "Ich wollte kurz fragen, ob wir uns morgen um zehn Uhr treffen können."
    private let app = pid_t(ProcessInfo.processInfo.environment["APP_PID"] ?? "") ?? 0
    private let voice = ProcessInfo.processInfo.environment["VOICE"] ?? ""
    private var failures = 0
    private var checks = 0
    private var window: NSWindow!
    private var paper: Paper!
    private var player: Process?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screen = NSScreen.screens[0]
        window = NSWindow(contentRect: screen.visibleFrame, styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Test"
        window.setFrame(screen.visibleFrame, display: true)
        paper = Paper(frame: window.contentView!.bounds)
        paper.isRichText = false
        paper.isAutomaticSpellingCorrectionEnabled = false
        paper.isAutomaticTextReplacementEnabled = false
        paper.font = .systemFont(ofSize: 24)
        paper.textContainerInset = NSSize(width: 40, height: 40)
        window.contentView = paper
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(paper)
        NSApp.mainMenu = Self.menu()
        NSApp.activate(ignoringOtherApps: true)
        Task {
            await run()
            print("\n\(checks - failures)/\(checks) checks passed")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// Without an Edit menu nobody would answer to Command-V.
    private static func menu() -> NSMenu {
        let main = NSMenu(), edit = NSMenu(title: "Edit"), item = NSMenuItem()
        main.addItem(NSMenuItem())
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        item.submenu = edit
        main.addItem(item)
        return main
    }

    // ------------------------------------------------------------ the test

    private func run() async {
        await wait(1.5)
        check(NSApp.isActive && window.isKeyWindow, "the test window has the keyboard")
        let bar = NSPoint(x: NSScreen.screens[0].visibleFrame.midX, y: NSScreen.screens[0].visibleFrame.minY + 13)

        section("Hold the key")
        paste("Vorher")
        speak()
        key(true)
        await wait(3.2)
        // On the card, but not on the bar.
        click(NSPoint(x: bar.x, y: bar.y + 80))
        await wait(0.8)
        key(false)
        let time = await text(is: expected, within: 4)
        check(time != nil, "the text lands in the field", paper.string)
        times.append(time ?? 9)
        check(paper.clicks.count == 1, "a click on the card reaches the app below", "\(paper.clicks)")
        await wait(1.2)
        check(NSPasteboard.general.string(forType: .string) == "Vorher", "the clipboard is as before",
              NSPasteboard.general.string(forType: .string) ?? "nil")

        section("Two in a row")
        paper.string = ""
        speak()
        for _ in 0..<2 { key(true); await wait(2.6); key(false); await wait(0.12) }
        check(await text(is: expected + " " + expected, within: 5) != nil, "both arrive, in order", paper.string)
        await wait(1.5)
        check(NSPasteboard.general.string(forType: .string) == "Vorher", "the clipboard is still as before",
              NSPasteboard.general.string(forType: .string) ?? "nil")

        section("Hands free")
        paper.string = ""
        speak()
        tap(); await wait(0.12); tap()
        await wait(3)
        check(paper.string.isEmpty, "it goes on without a finger")
        key(true); await wait(0.08); key(false)
        times.append(await text(is: expected, within: 4) ?? 9)
        check(paper.string.contains(expected), "a tap ends it", paper.string)
        await wait(1.8)

        section("With the mouse")
        paper.string = ""
        paper.clicks = []
        speak()
        move(bar)
        await wait(0.7)
        click(bar)
        await wait(3)
        // The tick on the right of the bar.
        click(NSPoint(x: bar.x + 63, y: bar.y + 13))
        times.append(await text(is: expected, within: 4) ?? 9)
        check(paper.string.contains(expected), "the bar starts and the tick ends", paper.string)
        check(paper.clicks.isEmpty, "and keeps its clicks to itself", "\(paper.clicks)")
        check(NSApp.isActive && window.isKeyWindow, "without taking the keyboard away")
        move(NSPoint(x: 300, y: 600))
        await wait(1.8)

        section("Changing one's mind")
        paper.string = ""
        speak()
        key(true); await wait(1.6)
        press(53)
        await wait(0.1); key(false)
        await wait(1.6)
        check(paper.string.isEmpty, "Escape discards", paper.string)
        key(true); await wait(0.1); press(0, .maskCommand); await wait(0.1); key(false)
        await wait(1.5)
        check(paper.string.isEmpty, "a shortcut with the key is no dictation", paper.string)

        section("Resources")
        await wait(2)
        let before = usage()
        await wait(6)
        let idle = (usage().cpu - before.cpu) / 6 * 100
        print(String(format: "        idle: %.2f %% of one core, %.0f MB", idle, usage().memory))
        check(idle < 1, "idle costs next to nothing", "\(idle)")
        speak()
        key(true)
        await wait(1)
        let start = usage()
        await wait(3)
        let busy = (usage().cpu - start.cpu) / 3 * 100
        key(false)
        print(String(format: "        dictating: %.0f %% of one core", busy))
        check(usage().memory < 200, "memory stays small", "\(usage().memory)")
        await wait(1.8)
        await misfortunes()
        player?.terminate()
    }

    /// Nothing that was said may be lost, whatever happens.
    private func misfortunes() async {
        section("The screen locks")
        paper.string = ""
        speak()
        tap(); await wait(0.12); tap()
        await wait(3)
        DistributedNotificationCenter.default().postNotificationName(.init("com.apple.screenIsLocked"), object: nil, userInfo: nil, deliverImmediately: true)
        times.append(await text(is: expected, within: 4) ?? 9)
        check(paper.string.contains(expected), "nobody is recorded who has left", paper.string)
        await wait(1.8)

        // One dictation alone says little on a shared machine that draws
        // without a graphics card.
        section("From the end of speaking to the text")
        print("        " + times.map { String(format: "%.0f", $0 * 1_000) }.joined(separator: ", ")
            + " ms after release, 300 of them spent by the stand-in for Gemini")
        let sorted = times.sorted()
        check((sorted[1] + sorted[2]) / 2 < 1.0, "quickly")
        check(sorted[3] < 2.0, "and never slowly")

        section("Google is gone")
        paper.string = ""
        kill(google, SIGKILL)
        speak()
        key(true); await wait(3); key(false)
        let again = await button("Nochmal senden", within: 8)
        check(again != nil, "the bar says so and offers to try again")
        check(unsent.count == 1, "the recording is on the disk", "\(unsent)")
        restartGoogle()
        await wait(1)
        if let again { AXUIElementPerformAction(again, kAXPressAction as CFString) }
        check(await text(is: expected, within: 6) != nil, "and the second try brings the text", paper.string)
        check(unsent.isEmpty, "after which the recording is deleted", "\(unsent)")
        await wait(1.8)

        section("The sound system crashes")
        paper.string = ""
        speak()
        key(true); await wait(3)
        let sound = try? Process.run(URL(fileURLWithPath: "/usr/bin/sudo"), arguments: ["-n", "killall", "coreaudiod"])
        sound?.waitUntilExit()
        await wait(1.2)
        key(false)
        check(await text(is: expected, within: 8) != nil, "what was said until then arrives", paper.string)
        await wait(4)

        section("The app is quit in the middle of a sentence")
        paper.string = ""
        check(kill(app, 0) == 0, "it is still running")
        let before = unsent.count
        speak()
        key(true); await wait(3)
        NSRunningApplication(processIdentifier: app)?.terminate()
        await wait(2)
        key(false)
        check(NSRunningApplication(processIdentifier: app) == nil, "it quits")
        check(unsent.count == before + 1, "and leaves the recording behind", "\(unsent)")
    }

    private var times: [Double] = []

    private var unsent: [String] {
        let folder = (ProcessInfo.processInfo.environment["DATA"] ?? "") + "/Unsent"
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".pcm") }
    }

    private lazy var google = pid_t(ProcessInfo.processInfo.environment["GOOGLE_PID"] ?? "") ?? 0

    private func restartGoogle() {
        let process = try? Process.run(URL(fileURLWithPath: "/usr/bin/env"),
                                       arguments: ["python3", "-B", "litellm/mock_gemini.py", "--port", "9931"])
        google = process?.processIdentifier ?? 0
    }

    /// Finds a button of the bar the way VoiceOver does.
    private func button(_ label: String, within limit: Double) async -> AXUIElement? {
        let start = Date()
        while Date().timeIntervalSince(start) < limit {
            if let found = search(AXUIElementCreateApplication(app), label, depth: 0) { return found }
            await wait(0.1)
        }
        return nil
    }

    private func search(_ element: AXUIElement, _ label: String, depth: Int) -> AXUIElement? {
        func value(_ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
        }
        if value(kAXDescriptionAttribute) as? String == label || value(kAXTitleAttribute) as? String == label { return element }
        guard depth < 5 else { return nil }
        let names = depth == 0 ? [kAXWindowsAttribute, kAXChildrenAttribute] : [kAXChildrenAttribute]
        for name in names {
            for child in value(name) as? [AXUIElement] ?? [] {
                if let found = search(child, label, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    // ------------------------------------------------------------ hands

    private func key(_ down: Bool) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 54, keyDown: down)!
        event.type = .flagsChanged
        event.flags = down ? CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10) : []
        event.post(tap: .cghidEventTap)
    }

    private func tap() {
        key(true)
        usleep(70_000)
        key(false)
    }

    private func press(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }

    private func flipped(_ point: NSPoint) -> CGPoint { CGPoint(x: point.x, y: NSScreen.screens[0].frame.maxY - point.y) }

    private func move(_ point: NSPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: flipped(point), mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private func click(_ point: NSPoint) {
        move(point)
        usleep(60_000)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: flipped(point), mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(40_000)
        }
    }

    private func speak() {
        player?.terminate()
        guard !voice.isEmpty else { return }
        player = try? Process.run(URL(fileURLWithPath: "/usr/bin/afplay"), arguments: [voice])
    }

    private func paste(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // ------------------------------------------------------------ eyes

    private func text(is wanted: String, within limit: Double) async -> Double? {
        let start = Date()
        while Date().timeIntervalSince(start) < limit {
            if paper.string.trimmingCharacters(in: .whitespacesAndNewlines) == wanted { return Date().timeIntervalSince(start) }
            await wait(0.005)
        }
        return nil
    }

    private func usage() -> (cpu: Double, memory: Double) {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(app, RUSAGE_INFO_V4, $0) }
        }
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        return (ticks * Double(base.numer) / Double(base.denom) / 1e9, Double(info.ri_phys_footprint) / 1_048_576)
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
    private func section(_ title: String) { print("\n\(title)") }
    private func check(_ condition: Bool, _ what: String, _ detail: String = "") {
        checks += 1
        if !condition { failures += 1 }
        print(condition ? "  ok    \(what)" : "  FAIL  \(what)  [\(detail)]")
        fflush(stdout)
    }
}
