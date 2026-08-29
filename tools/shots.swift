import AppKit
import SwiftUI

// Renders the pictures used in the README and in docs/.
//
// It builds the real windows with the fixtures from Demo.swift and copies
// the view hierarchy into a bitmap. No screen recording permission, no
// hand-cropping, and the shots can be regenerated after any UI change:
//
//     ./tools/make-shots.sh
//
// The app runs in light appearance only, so there is one picture per view.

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

private struct Shot {
    var name: String
    var size: NSSize
    var view: AnyView
    /// Window frame with title bar, or just the content.
    var chrome = true
}

@MainActor
final class ShotsDelegate: NSObject, NSApplicationDelegate {
    private let output = URL(fileURLWithPath: CommandLine.arguments.count > 1
                             ? CommandLine.arguments[1]
                             : "docs/screenshots")

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        Task { await run() }
    }

    private func run() async {
        await ModelCatalog.shared.loadIfNeeded()
        await AccountStatus.shared.refresh()

        let selection = SectionSelection()
        let setup = SetupState()

        let window = NSSize(width: 940, height: 640)

        for (name, section) in [("overview", AppSection.overview), ("history", .history),
                                ("openrouter", .openrouter), ("settings", .settings),
                                ("help", .help)] {
            selection.current = section
            setup.active = false
            await capture(Shot(name: name, size: window,
                               view: AnyView(environment(ShotRoot()
                                   .environmentObject(selection)
                                   .environmentObject(setup)))))
        }

        for (name, step) in [("setup-welcome", SetupState.Step.welcome),
                             ("setup-model", .model),
                             ("setup-permissions", .permissions)] {
            setup.active = true
            setup.step = step
            await capture(Shot(name: name, size: window,
                               view: AnyView(environment(RootView()
                                   .environmentObject(selection)
                                   .environmentObject(setup)))))
        }

        await capture(Shot(name: "rewrite", size: NSSize(width: 700, height: 560),
                           view: AnyView(environment(RewriteBackdrop())),
                           chrome: false))

        await capture(Shot(name: "indicator", size: NSSize(width: 420, height: 260),
                           view: AnyView(IndicatorBackdrop()),
                           chrome: false))

        NSApp.terminate(nil)
    }

    private func environment<V: View>(_ view: V) -> some View {
        view
            .environmentObject(Preferences.shared)
            .environmentObject(Dictation.shared)
            .environmentObject(History.shared)
            .environmentObject(ModelCatalog.shared)
            .environmentObject(AccountStatus.shared)
            .environmentObject(SystemStatus.shared)
    }

    // ------------------------------------------------------------ capture

    private func capture(_ shot: Shot) async {
        do {
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: shot.size),
                // Always a real window: a borderless one cannot become key,
                // and controls in a window that is not key are drawn in
                // their grey inactive state. `chrome` only decides whether
                // the title bar ends up in the picture.
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false)
            window.title = "OpenWhisper"
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = NSHostingView(rootView: shot.view)
            // Placed far off any screen: the window has to be on screen for
            // AppKit to lay it out, but nobody needs to watch it happen.
            window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            // Key and active, so buttons and the sidebar selection are drawn
            // in their normal colours rather than the greyed-out inactive
            // ones. The window is far off screen, so nothing is visible.
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.layoutIfNeeded()

            // SwiftUI settles asynchronously — lists, async images, the
            // model list. A beat here is the difference between a finished
            // page and a half-drawn one.
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            window.displayIfNeeded()

            guard let view = (shot.chrome ? window.contentView?.superview : window.contentView)
                    ?? window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { return }
            view.cacheDisplay(in: view.bounds, to: rep)

            if let data = rep.representation(using: .png, properties: [:]) {
                let url = output.appendingPathComponent("\(shot.name).png")
                try? data.write(to: url)
                print("wrote \(url.lastPathComponent) \(rep.pixelsWide)x\(rep.pixelsHigh)")
            }
            window.orderOut(nil)
        }
    }
}

/// The window, minus NavigationSplitView.
///
/// The real split view puts its sidebar behind a translucent backdrop that
/// the window server draws, and that backdrop cannot be copied into a
/// bitmap — it would come out as an empty white column. The sidebar itself
/// is the app's own `Sidebar` view, so what you see in the README is what
/// the app draws; only the blur behind it is missing.
private struct ShotRoot: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var setup: SetupState
    @EnvironmentObject var selection: SectionSelection

    var body: some View {
        content.tint(accent)
    }

    @ViewBuilder
    private var content: some View {
        if setup.active {
            SetupFlow()
        } else {
            HStack(spacing: 0) {
                Sidebar()
                    .frame(width: 206)
                    .background(Color(nsColor: .windowBackgroundColor))
                Divider()
                page
            }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch selection.current {
        case .overview:   OverviewPage()
        case .history:    HistoryPage()
        case .openrouter: OpenRouterPage()
        case .settings:   SettingsPage()
        case .help:       HelpPage()
        }
    }
}

/// The second-pass settings on their own, because the Settings page is
/// taller than one screenshot.
private struct RewriteBackdrop: View {
    var body: some View {
        RewriteCard()
            .padding(24)
            .frame(width: 700)
            .background(Color(nsColor: .windowBackgroundColor))
            .tint(accent)
    }
}

/// The recording badge on a stand-in desktop, so the material has something
/// to blur.
private struct IndicatorBackdrop: View {
    var body: some View {
        ZStack {
            // A stand-in desktop with enough tone for a light, translucent
            // badge to read against — the app itself is light only.
            LinearGradient(colors: [Color(red: 0.78, green: 0.82, blue: 0.99),
                                    Color(red: 0.55, green: 0.58, blue: 0.86)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 14) {
                IndicatorBadge(state: .recording, level: 0.62, elapsed: 7)
                IndicatorBadge(state: .polishing)
                IndicatorBadge(state: .done("23 words inserted"))
            }
        }
        .frame(width: 420, height: 260)
    }
}

