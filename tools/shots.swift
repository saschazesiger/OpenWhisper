import AppKit
import SwiftUI

// Draws the real windows with the data from Demo.swift into pictures. No
// screen recording, no cropping by hand. See tools/make-shots.sh.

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
        let window = NSSize(width: 920, height: 660)

        for dark in [false, true] {
            let suffix = dark ? "-dark" : ""
            navigation.isSettingUp = false
            for section in AppSection.allCases {
                navigation.section = section
                if section == .connection {
                    connection.reached = Set(ConnectionStep.allCases)
                    connection.state = .success(milliseconds: 184)
                }
                await capture(section.rawValue + suffix, window, dark: dark, AnyView(RootView().withModels()))
            }
            navigation.section = .connection
            connection.reached = [.server, .key]
            connection.state = .failure(.relayMissing)
            await capture("connection-problem" + suffix, window, dark: dark, AnyView(RootView().withModels()))
            connection.state = .untested
            connection.reached = []
            await capture("connection-steps" + suffix, NSSize(width: 760, height: 1_500), dark: dark,
                          AnyView(ScrollView { Prerequisites().padding(30) }.background(Tone.page).withModels()))
            navigation.isSettingUp = true
            for step in SetupStep.allCases {
                navigation.step = step
                await capture("setup-\(step)" + suffix, window, dark: dark, AnyView(RootView().withModels()))
            }
        }

        let dictation = Dictation.shared
        let stage = StageModel.shared
        let words = Demo.spoken
        let half = words.split(separator: " ").prefix(12).joined(separator: " ")
        stage.fixedLevel = 0.75
        func pose(_ name: String, _ phase: Dictation.Phase, text: String = "", final: String? = nil,
                  link: Utterance.Link = .live, wait: Double = 1.3) async {
            dictation.pose(phase, text: Tidy.preview(text), final: final, link: link)
            await capture("stage-" + name, NSSize(width: 760, height: 470), dark: false, AnyView(Backdrop()), chrome: false, wait: wait)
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
        await pose("finishing", .finishing, text: words)
        await pose("done", .done(.init(words: 18, app: "Slack", result: .inserted)), text: words, final: Demo.lastText, wait: 0.35)
        await pose("copied", .done(.init(words: 18, app: nil, result: .copied)), text: words, final: Demo.lastText)
        await pose("failed", .failed(.offline))
        await pose("setup", .failed(.notSetUp))
        await pose("short", .failed(.tooShort))
    }

    private func capture(_ name: String, _ size: NSSize, dark: Bool, _ view: AnyView, chrome: Bool = true, wait: Double = 0.7) async {
        if let only, !name.contains(only) { return }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: chrome ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.titled],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: view)
        // Far away from any screen, but key and active, so that the controls
        // are drawn in their normal colours.
        window.setFrameOrigin(NSPoint(x: -6_000, y: -6_000))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
        window.displayIfNeeded()
        guard let content = chrome ? window.contentView?.superview ?? window.contentView : window.contentView else { return }
        // Twice the size, whatever the screen of this machine can do.
        let scale = 2
        guard let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(content.bounds.width) * scale,
                                             pixelsHigh: Int(content.bounds.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return }
        picture.size = content.bounds.size
        content.cacheDisplay(in: content.bounds, to: picture)
        try? picture.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(name).png"))
        print("drew \(name)")
        window.orderOut(nil)
    }
}

/// A desktop to float above.
private struct Backdrop: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [Color(red: 0.97, green: 0.80, blue: 0.72), Color(red: 0.72, green: 0.68, blue: 0.95),
                                    Color(red: 0.36, green: 0.50, blue: 0.86)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.92))
                .frame(width: 620, height: 300).offset(y: -210).shadow(radius: 20)
            StageView()
                .environmentObject(Dictation.shared)
                .environmentObject(Preferences.shared)
                .environmentObject(StageModel.shared)
        }
    }
}
