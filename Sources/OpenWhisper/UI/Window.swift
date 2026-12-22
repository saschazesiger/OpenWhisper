import AppKit
import SwiftUI

// The one window. Dictation works without it. What was said and what can be
// set live here, and during the setup nothing else.

enum AppSection: String, CaseIterable, Identifiable {
    case history, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .history:  return tr("History", "Verlauf")
        case .settings: return tr("Settings", "Einstellungen")
        }
    }
}

@MainActor
final class Navigation: ObservableObject {
    static let shared = Navigation()
    @Published var section = AppSection.history
    @Published var isSettingUp = false
    @Published var step = SetupStep.connect
    /// The connection form, opened from the settings.
    @Published var isConnecting = false {
        // Every way out of the form ends here, also closing the window.
        didSet { if !isConnecting { ConnectionModel.shared.leave() } }
    }
    /// Only a wish, until the setup is done. Kept here, because its last
    /// step is built anew after every "Back".
    @Published var startsAtLogin = true
}

@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()

    static let size = NSSize(width: 640, height: 600)

    private var window: NSWindow?

    func open(_ section: AppSection? = nil) {
        let navigation = Navigation.shared
        if let section {
            navigation.section = section
            navigation.isSettingUp = false
            navigation.isConnecting = false
        }
        show()
    }

    /// The connection form: as a step of the setup, or on its own once that
    /// is done.
    func connect(checking: Bool = false) {
        let navigation = Navigation.shared
        guard Preferences.shared.setupDone else {
            startSetup(at: .connect)
            if checking { ConnectionModel.shared.check() }
            return
        }
        ConnectionModel.shared.load()
        navigation.isSettingUp = false
        navigation.section = .settings
        navigation.isConnecting = true
        show()
        if checking { ConnectionModel.shared.check() }
    }

    /// Without a step: at the first one that still has something to do.
    func startSetup(at step: SetupStep? = nil) {
        let navigation = Navigation.shared
        SystemStatus.shared.refresh()
        ConnectionModel.shared.load()
        if let step { navigation.step = step }
        else if !Preferences.shared.hasConnection { navigation.step = .connect }
        else if !SystemStatus.shared.allGranted { navigation.step = .permissions }
        else { navigation.step = .tryout }
        navigation.isConnecting = false
        navigation.isSettingUp = true
        show()
    }

    private func show() {
        let window = window ?? make()
        self.window = window
        SystemStatus.shared.watch(true)
        // An app without a Dock icon has to ask for the front.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func make() -> NSWindow {
        let window = Self.makeWindow()
        window.center()
        window.setFrameAutosaveName("OpenWhisperMain3")
        window.delegate = self
        return window
    }

    /// Also for the screenshots.
    static func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "OpenWhisper"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 560, height: 480)
        let content = NSHostingView(rootView: RootView().withModels())
        // The window decides how large it is, not the text in it.
        content.sizingOptions = []
        window.contentView = content
        window.setContentSize(size)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        SystemStatus.shared.watch(false)
        let navigation = Navigation.shared
        navigation.isConnecting = false
        // Closed in the middle: the next click leads to the app itself, and
        // the setup comes back at the next start.
        if navigation.isSettingUp {
            navigation.isSettingUp = false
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
        Group {
            if navigation.isSettingUp {
                SetupFlow()
            } else if navigation.isConnecting {
                ConnectPage()
            } else {
                VStack(spacing: 0) {
                    tabs
                    switch navigation.section {
                    case .history: HistoryPage()
                    case .settings: SettingsPage()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
        .animation(Motion.fade, value: navigation.isSettingUp)
        .animation(Motion.fade, value: navigation.isConnecting)
    }

    private var tabs: some View {
        Picker("", selection: $navigation.section) {
            ForEach(AppSection.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .fixedSize()
        .padding(.top, 6)
        .padding(.bottom, 8)
        .accessibilityLabel(tr("Section", "Bereich"))
    }
}
