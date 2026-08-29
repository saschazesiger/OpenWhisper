import AppKit
import SwiftUI

// The one window. A menu bar app does not need it to work, but everything
// that has to be explained, searched or changed lives here.

enum AppSection: String, CaseIterable, Identifiable {
    case overview, history, rewrite, openrouter, settings, help
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview:   return "Overview"
        case .history:    return "History"
        case .rewrite:    return "Rewrite"
        case .openrouter: return "OpenRouter"
        case .settings:   return "Settings"
        case .help:       return "Help"
        }
    }

    var symbol: String {
        switch self {
        case .overview:   return "waveform"
        case .history:    return "clock.arrow.circlepath"
        case .rewrite:    return "wand.and.stars"
        case .openrouter: return "sparkles"
        case .settings:   return "slider.horizontal.3"
        case .help:       return "questionmark.circle"
        }
    }
}

// ---------------------------------------------------------------- Controller

@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()

    private var window: NSWindow?
    private let selection = SectionSelection()

    /// Set while the first-run flow is on screen.
    let setup = SetupState()

    func open(section: AppSection? = nil) {
        if let section { selection.current = section }

        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 940, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false)
            window.title = "OpenWhisper"
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("OpenWhisperMain")
            window.minSize = NSSize(width: 860, height: 560)
            window.contentView = NSHostingView(rootView: RootView()
                .environmentObject(Preferences.shared)
                .environmentObject(Dictation.shared)
                .environmentObject(History.shared)
                .environmentObject(ModelCatalog.shared)
                .environmentObject(AccountStatus.shared)
                .environmentObject(selection)
                .environmentObject(SystemStatus.shared)
                .environmentObject(setup))
            window.delegate = self
            self.window = window
        }

        // An accessory app is never "active" on its own, so ask for focus
        // explicitly — otherwise the window opens behind the editor the user
        // was just typing in.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func startSetup() {
        setup.active = true
        setup.step = .welcome
        open()
    }

    var isOpen: Bool { window?.isVisible ?? false }
}

/// Which page is showing. A tiny object so the menu bar can jump straight to
/// a page without rebuilding the window.
@MainActor
final class SectionSelection: ObservableObject {
    @Published var current: AppSection = .overview
}

// ---------------------------------------------------------------- Root

struct RootView: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var selection: SectionSelection
    @EnvironmentObject var setup: SetupState

    var body: some View {
        Group {
            if setup.active || !preferences.isConfigured {
                SetupFlow()
            } else {
                split
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        // The whole window carries the brand colour instead of the system
        // accent, so a button and the logo are never two different violets.
        .tint(accent)
        .task {
            await ModelCatalog.shared.loadIfNeeded()
            await AccountStatus.shared.refresh()
        }
    }

    private var split: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 196, ideal: 206, max: 240)
        } detail: {
            page
        }
    }

    @ViewBuilder
    private var page: some View {
        switch selection.current {
        case .overview:   OverviewPage()
        case .history:    HistoryPage()
        case .rewrite:    RewritePage()
        case .openrouter: OpenRouterPage()
        case .settings:   SettingsPage()
        case .help:       HelpPage()
        }
    }
}

// ---------------------------------------------------------------- Sidebar

struct Sidebar: View {
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var dictation: Dictation
    @EnvironmentObject var selection: SectionSelection
    @EnvironmentObject var status: SystemStatus

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: Demo.icon ?? NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenWhisper").font(.system(size: 13, weight: .semibold))
                    Text(statusLine)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 12)

            List(AppSection.allCases, selection: Binding(
                get: { selection.current },
                set: { selection.current = $0 ?? .overview })) { section in
                Label(section.title, systemImage: section.symbol).tag(section)
            }
            .listStyle(.sidebar)

            Divider()

            // A permanent health check. Nobody should have to go looking for
            // the reason nothing happens when they press the key.
            VStack(alignment: .leading, spacing: 5) {
                Dot(color: preferences.hotkeyPaused ? .orange
                        : (status.hotkeyRunning ? accent : .red),
                    text: preferences.hotkeyPaused ? "Hotkey paused"
                        : (status.hotkeyRunning ? "Hotkey active" : "Hotkey not listening"))
                Dot(color: status.microphone == .authorized ? accent : .red,
                    text: status.microphone == .authorized ? "Microphone allowed"
                                                           : "Microphone blocked")
                Dot(color: status.accessibility ? accent : .orange,
                    text: status.accessibility ? "Accessibility granted"
                                               : "Accessibility missing")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private var statusLine: String {
        switch dictation.state {
        case .recording:    return "Recording…"
        case .transcribing: return "Transcribing…"
        case .polishing:    return "Rewriting…"
        default:            return "Hold \(preferences.hotkey.label) to dictate"
        }
    }
}
