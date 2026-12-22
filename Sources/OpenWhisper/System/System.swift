import AppKit
import AVFoundation
import CoreGraphics
import ApplicationServices
import ServiceManagement

// What the app needs from macOS itself: two permissions, sounds, and the
// login item.

// ---------------------------------------------------------------- Permissions

enum Permissions {
    // ---- Accessibility (for the key and for inserting text)

    static var hasAccessibility: Bool { Demo.isOn || AXIsProcessTrusted() }

    /// Hearing keys and pressing them are separate rights inside macOS.
    /// Since macOS 27.3 the app can be on the Accessibility list and still
    /// have neither: that list exists in two strengths there.
    static var canListenToEvents: Bool { CGPreflightListenEventAccess() }
    static var canPaste: Bool { !Demo.isOn && hasAccessibility && CGPreflightPostEventAccess() }

    enum Control { case granted, missing, tooWeak }

    /// The whole answer in one word.
    static var control: Control {
        if Demo.isOn { return .granted }
        guard AXIsProcessTrusted() else { return .missing }
        return CGPreflightPostEventAccess() ? .granted : .tooWeak
    }

    static var hasTwoLists: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    /// Shows the system's own request. macOS does so once per version of the
    /// app, and not at all since 27.3. So every place that calls this also
    /// opens the settings.
    static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func showAppInFinder() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }

    // ---- Microphone

    static var microphone: AVAuthorizationStatus {
        Demo.isOn ? .authorized : AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func requestMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    // ---- Keyboard (for the Fn key setting)

    static func openLocalNetworkSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
    }

    static func openSoundSettings() { open("x-apple.systempreferences:com.apple.Sound-Settings.extension") }

    static func openKeyboardSettings() {
        open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}

// ---------------------------------------------------------------- Sound

@MainActor
enum Sounds {
    /// Short, quiet, and different enough from each other to tell apart
    /// without looking at the screen.
    static func start() { play("Tink", volume: 0.30) }
    static func stop() { play("Pop", volume: 0.22) }
    static func failure() { play("Basso", volume: 0.28) }

    /// Loaded once. The first sound would otherwise come late.
    private static var loaded: [String: NSSound] = [:]

    static func prepare() { ["Tink", "Pop", "Basso"].forEach { loaded[$0] = NSSound(named: $0) } }

    private static func play(_ name: String, volume: Float) {
        guard Preferences.shared.playSounds, let sound = loaded[name] ?? NSSound(named: name) else { return }
        sound.stop()
        sound.volume = volume
        sound.play()
    }
}

// ---------------------------------------------------------------- Login item

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Returns the error text if macOS refused, nil on success.
    @discardableResult
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
