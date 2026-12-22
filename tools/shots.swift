import AppKit
import SwiftUI

// Opens the real windows with the data from Demo.swift and photographs them.
// Needs the permission for screen recording. See tools/make-shots.sh.

@main
enum Shots {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = ShotsDelegate()
        application.delegate = delegate
        application.run()
    }
}

@MainActor
final class ShotsDelegate: NSObject, NSApplicationDelegate {
    private let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs/screenshots")
    private let only = ProcessInfo.processInfo.environment["SHOTS_ONLY"]

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        Task { await run(); NSApp.terminate(nil) }
    }

    private func run() async {
        let navigation = Navigation.shared
        let connection = ConnectionModel.shared
        let status = SystemStatus.shared
        status.pose(control: .granted, microphone: .authorized)

        for dark in [false, true] {
            func window(_ name: String) async {
                await capture(dark ? name + "-dark" : name, dark: dark, MainWindow.makeWindow())
            }
            navigation.isSettingUp = false
            navigation.isConnecting = false
            navigation.section = .history
            await window("history")
            History.shared.pose([])
            await window("history-empty")
            History.shared.pose(Demo.entries)
            navigation.section = .settings
            await window("settings")
            connection.load()
            navigation.isConnecting = true
            await window("connect")
            navigation.isConnecting = false

            navigation.isSettingUp = true
            navigation.step = .connect
            connection.use(server: false)
            connection.edit(googleKey: "")
            await window("setup-connect")
            connection.load()
            connection.pose(.success, usesServer: false)
            await window("setup-connect-ok")
            connection.pose(.failure(.geminiKeyRefused(detail: "API key not valid. Please pass a valid API key.")), usesServer: false)
            await window("setup-connect-problem")
            connection.pose(.untested, usesServer: true)
            await window("setup-server")
            navigation.step = .permissions
            status.pose(control: .missing, microphone: .authorized)
            await window("setup-permissions")
            status.pose(control: .granted, microphone: .authorized)
            navigation.step = .tryout
            await window("setup-tryout")
        }

        let dictation = Dictation.shared
        let stage = StageModel.shared
        let words = Demo.spoken
        let half = words.split(separator: " ").prefix(12).joined(separator: " ")
        stage.fixedLevel = 0.75
        func pose(_ name: String, _ phase: Dictation.Phase, text: String = "", final: String? = nil,
                  link: Utterance.Link = .live, secondsLeft: Int? = nil) async {
            dictation.pose(phase, text: Tidy.preview(text), final: final, link: link, secondsLeft: secondsLeft)
            let desk = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 470), styleMask: [.borderless],
                                backing: .buffered, defer: false)
            desk.isReleasedWhenClosed = false
            desk.contentView = NSHostingView(rootView: Backdrop())
            await capture("stage-" + name, dark: false, desk, wait: 1.3)
        }
        await pose("idle", .idle)
        stage.isAwake = true
        await pose("hint", .idle)
        stage.isAwake = false
        await pose("start", .listening(handsFree: false), link: .connecting)
        await pose("listening", .listening(handsFree: false), text: half)
        await pose("handsfree", .listening(handsFree: true), text: words)
        await pose("long", .listening(handsFree: true), text: Array(repeating: words, count: 5).joined(separator: " "))
        await pose("offline", .listening(handsFree: false), text: half, link: .interrupted)
        await pose("ending", .listening(handsFree: true), text: words, secondsLeft: 20)
        await pose("finishing", .finishing, text: words)
        await pose("done", .done(.init(words: 18, app: "Slack", result: .inserted)), text: words, final: Demo.lastText)
        await pose("copied", .done(.init(words: 18, app: nil, result: .copied)), text: words, final: Demo.lastText)
        await pose("failed", .failed(.offline))
        await pose("setup", .failed(.notSetUp))
        await pose("short", .failed(.tooShort))
    }

    private func capture(_ name: String, dark: Bool, _ window: NSWindow, wait: Double = 0.7) async {
        if let only, !name.contains(only) { return }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.setFrameOrigin(NSPoint(x: 40, y: 30))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
        let camera = Process()
        camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        camera.arguments = ["-x", "-o", "-l\(window.windowNumber)", output.appendingPathComponent("\(name).png").path]
        try? camera.run()
        // Not waitUntilExit: the animation has to go on meanwhile.
        while camera.isRunning { try? await Task.sleep(nanoseconds: 20_000_000) }
        print("drew \(name)")
        window.orderOut(nil)
    }
}

/// A desktop to float above.
private struct Backdrop: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            Color(white: 0.78)
            VStack(alignment: .leading, spacing: 13) {
                ForEach([0.42, 0.93, 0.88, 0.96, 0.35], id: \.self) { width in
                    Capsule().fill(.black.opacity(width == 0.42 ? 0.16 : 0.07)).frame(width: 540 * width, height: width == 0.42 ? 14 : 9)
                }
                Spacer()
            }
            .padding(18)
            .frame(width: 600, height: 300, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white.opacity(0.94)))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .offset(y: -132)
            StageView()
                .environmentObject(Dictation.shared)
                .environmentObject(Preferences.shared)
                .environmentObject(StageModel.shared)
        }
    }
}
