import AppKit
import SwiftUI

// The one window. Dictation works without it. Everything that is searched,
// set or explained lives here.

enum AppSection: String, CaseIterable, Identifiable {
    case home, dictionary, connection, settings, help
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home:       return tr("Home", "Übersicht")
        case .dictionary: return tr("Dictionary", "Wörterbuch")
        case .connection: return tr("Connection", "Verbindung")
        case .settings:   return tr("Settings", "Einstellungen")
        case .help:       return tr("Help", "Hilfe")
        }
    }

    var symbol: String {
        switch self {
        case .home:       return "waveform"
        case .dictionary: return "character.book.closed"
        case .connection: return "point.3.connected.trianglepath.dotted"
        case .settings:   return "slider.horizontal.3"
        case .help:       return "questionmark.circle"
        }
    }
}

@MainActor
final class Navigation: ObservableObject {
    static let shared = Navigation()
    @Published var section = AppSection.home
    @Published var isSettingUp = false
    @Published var step = SetupStep.welcome
}

@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()

    private var window: NSWindow?

    func open(_ section: AppSection? = nil) {
        let navigation = Navigation.shared
        if let section {
            navigation.section = section
            // The setup has a page for the connection. For anything else it
            // makes room.
            if navigation.isSettingUp {
                if section == .connection { navigation.step = .connection } else { navigation.isSettingUp = false }
            }
        }
        let window = window ?? make()
        self.window = window
        SystemStatus.shared.watch(true)
        // An app without a Dock icon has to ask for the front.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func startSetup(at step: SetupStep? = nil) {
        let navigation = Navigation.shared
        if let step { navigation.step = step }
        else if !Preferences.shared.hasConnection { navigation.step = .connection }
        else if !navigation.isSettingUp { navigation.step = .welcome }
        navigation.isSettingUp = true
        open()
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 660),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "OpenWhisper"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 820, height: 580)
        window.contentView = NSHostingView(rootView: RootView().withModels())
        window.center()
        window.setFrameAutosaveName("OpenWhisperMain2")
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        SystemStatus.shared.watch(false)
        // Closed in the middle: the next click leads to the app itself, and
        // the setup comes back at the next start.
        if Navigation.shared.isSettingUp {
            Navigation.shared.isSettingUp = false
            if Preferences.shared.isVerified, SystemStatus.shared.allGranted { Preferences.shared.setupDone = true }
        }
        // The views go as well: a closed window should not cost memory.
        DispatchQueue.main.async { self.window?.delegate = nil; self.window?.contentView = nil; self.window = nil }
    }
}

extension View {
    @MainActor
    func withModels() -> some View {
        environmentObject(Preferences.shared)
            .environmentObject(Dictation.shared)
            .environmentObject(History.shared)
            .environmentObject(SystemStatus.shared)
            .environmentObject(Navigation.shared)
            .environmentObject(ConnectionModel.shared)
    }
}

// ---------------------------------------------------------------- Root

struct RootView: View {
    @EnvironmentObject var navigation: Navigation

    var body: some View {
        ZStack {
            if navigation.isSettingUp {
                SetupFlow().transition(.opacity)
            } else {
                HStack(spacing: 0) {
                    Sidebar()
                    page
                        .id(navigation.section)
                        .transition(.opacity)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Tone.page)
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.soft, value: navigation.isSettingUp)
        .animation(.easeOut(duration: 0.16), value: navigation.section)
        .frame(minWidth: 820, minHeight: 560)
        .ignoresSafeArea()
        .tint(Theme.violet)
    }

    @ViewBuilder
    private var page: some View {
        switch navigation.section {
        case .home:       HomePage()
        case .dictionary: DictionaryPage()
        case .connection: ConnectionPage()
        case .settings:   SettingsPage()
        case .help:       HelpPage()
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var navigation: Navigation
    @EnvironmentObject var preferences: Preferences
    @EnvironmentObject var status: SystemStatus
    @Namespace private var space

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Image(nsImage: Demo.icon ?? NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
                Text("OpenWhisper").font(.system(size: 14.5, weight: .bold))
            }
            .padding(.leading, 6)
            .padding(.bottom, 16)

            ForEach(AppSection.allCases) { section in
                SidebarRow(section: section, isSelected: navigation.section == section,
                           needsAttention: needsAttention(section), space: space) {
                    withAnimation(Motion.word) { navigation.section = section }
                }
            }
            Spacer()
            HStack(spacing: 8) {
                Circle().fill(isReady ? Theme.mint : .orange).frame(width: 7, height: 7)
                Text(summary).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(.leading, 8)
        }
        .padding(.horizontal, 12)
        .padding(.top, 50)
        .padding(.bottom, 18)
        .frame(width: 204)
        .frame(maxHeight: .infinity)
        .background(Glass(material: .sidebar, dark: false))
        .overlay(alignment: .trailing) { Rectangle().fill(Tone.line.opacity(0.6)).frame(width: 1) }
    }

    private var isReady: Bool { status.allGranted && preferences.hasConnection && !preferences.hotkeyPaused }

    private var summary: String {
        if !preferences.hasConnection { return tr("Not connected yet", "Noch nicht verbunden") }
        if status.microphone != .authorized { return tr("Microphone missing", "Mikrofon fehlt") }
        if status.control != .granted { return tr("Permission missing", "Berechtigung fehlt") }
        if preferences.hotkeyPaused { return tr("Key paused", "Taste pausiert") }
        return tr("Ready", "Bereit")
    }

    private func needsAttention(_ section: AppSection) -> Bool {
        switch section {
        case .connection: return !preferences.hasConnection
        case .home: return !status.allGranted
        default: return false
        }
    }
}

private struct SidebarRow: View {
    var section: AppSection
    var isSelected: Bool
    var needsAttention: Bool
    var space: Namespace.ID
    var action: () -> Void
    @State private var isHot = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.violet : .secondary)
                    .frame(width: 20)
                Text(section.title).font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                Spacer(minLength: 0)
                if needsAttention { Circle().fill(.orange).frame(width: 6, height: 6) }
            }
            .padding(.horizontal, 9)
            .frame(height: 33)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.violet.opacity(0.16))
                        .matchedGeometryEffect(id: "selection", in: space)
                } else if isHot {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHot = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
