import AppKit
import AVFoundation

/// Polls the two permissions and the keyboard tap so the interface can show
/// the truth without being reopened.
///
/// macOS sends no notification when Accessibility is granted, so polling is
/// the only way — but it is three cheap calls every couple of seconds, and
/// it turns "quit and relaunch after granting" into "it just goes green".
@MainActor
final class SystemStatus: ObservableObject {
    static let shared = SystemStatus()

    @Published private(set) var accessibility = false
    @Published private(set) var microphone: AVAuthorizationStatus = .notDetermined
    @Published private(set) var hotkeyRunning = false

    private var timer: Timer?

    private init() { refresh() }

    func start() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let accessibility = Permissions.hasAccessibility
        let microphone = Permissions.microphone
        let running = HotkeyMonitor.shared.isRunning
        // Only publish real changes: a redraw every two seconds would fight
        // with typing in the settings fields.
        if accessibility != self.accessibility {
            self.accessibility = accessibility
            Log.write("accessibility -> \(accessibility ? "granted" : "missing")")
        }
        if microphone != self.microphone {
            self.microphone = microphone
            Log.write("microphone -> \(microphone.rawValue)")
        }
        if running != hotkeyRunning {
            hotkeyRunning = running
            Log.write("key tap -> \(running ? "listening" : "not listening")")
        }
    }
}
