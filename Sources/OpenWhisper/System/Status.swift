import AppKit
import AVFoundation

/// The permissions, as the window shows them.
///
/// macOS does not say when a permission is granted, so there is no way
/// around looking. Only while the window is open, though. A closed window
/// costs nothing.
@MainActor
final class SystemStatus: ObservableObject {
    static let shared = SystemStatus()

    @Published private(set) var control = Permissions.Control.missing
    @Published private(set) var microphone = AVAuthorizationStatus.notDetermined

    private var timer: Timer?

    private init() { refresh() }

    var allGranted: Bool { control == .granted && microphone == .authorized }

    func watch(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        refresh()
        guard on else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// A moment for the screenshots.
    func pose(control: Permissions.Control, microphone: AVAuthorizationStatus) {
        guard Demo.isOn else { return }
        self.control = control
        self.microphone = microphone
    }

    func refresh() {
        // Only real changes are published. A redraw every second would get
        // in the way of typing.
        let control = Permissions.control
        if control != self.control { self.control = control; Log.write("control -> \(control)") }
        let microphone = Permissions.microphone
        if microphone != self.microphone { self.microphone = microphone; Log.write("microphone -> \(microphone.rawValue)") }
        if !Demo.isOn, timer != nil { HotkeyMonitor.shared.look() }
    }
}
