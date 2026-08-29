import AppKit
import AVFoundation
import CoreGraphics
import ApplicationServices
import ServiceManagement

// Everything the app needs from macOS itself: two permissions, the
// clipboard, a synthetic paste, sounds, and the login item.

// ---------------------------------------------------------------- Permissions

enum Permissions {
    // ---- Accessibility (needed for the hotkey and for pasting)

    static var hasAccessibility: Bool { Demo.isOn || AXIsProcessTrusted() }

    /// Shows the system's own "OpenWhisper would like to control this
    /// computer" sheet. macOS only shows it once per app version; after
    /// that the settings pane is the only way in, which is why every call
    /// site also offers `openAccessibilitySettings`.
    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    // ---- Input monitoring (the other half of a keyboard tap)

    /// Listening to keys has its own permission since Catalina. Being
    /// trusted for Accessibility normally covers it, but when the two
    /// disagree the app should be able to say which one is missing.
    static var canListenToEvents: Bool { CGPreflightListenEventAccess() }

    @discardableResult
    static func requestListenAccess() -> Bool { CGRequestListenEventAccess() }

    static func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    // ---- Microphone

    static var microphone: AVAuthorizationStatus {
        Demo.isOn ? .authorized : AVCaptureDevice.authorizationStatus(for: .audio)
    }

    enum MicrophoneAnswer {
        case granted
        case refused
        /// The request never reached the user. Carries the explanation.
        case blocked(String)
    }

    /// Asks for the microphone and tells the three outcomes apart.
    ///
    /// The third one is the interesting one: a build signed with the
    /// hardened runtime but without com.apple.security.device.audio-input
    /// is refused by the runtime itself, instantly and silently. No dialog
    /// appears, and the app never shows up under Privacy & Security →
    /// Microphone, because that list only ever gets entries from real
    /// requests — so there is nothing to switch on and no plus button to
    /// press. It looks exactly like a broken permission and is really a
    /// broken build, so it is worth naming.
    static func askForMicrophone() async -> MicrophoneAnswer {
        if await AVCaptureDevice.requestAccess(for: .audio) { return .granted }
        guard microphone == .notDetermined else { return .refused }
        return .blocked(
            "macOS refused the request before it reached you, so no dialog appeared and "
            + "OpenWhisper cannot appear in the Microphone list. This copy is missing the "
            + "microphone entitlement — rebuild it with ./build.sh, or download the current "
            + "release.")
    }

    static func requestMicrophone() async -> Bool {
        if case .granted = await askForMicrophone() { return true }
        return false
    }

    static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    // ---- Keyboard (for the Fn key setting)

    static func openKeyboardSettings() {
        open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}

// ---------------------------------------------------------------- Clipboard

enum Clipboard {
    static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    static var current: String? { NSPasteboard.general.string(forType: .string) }

    /// Types Command-V into whatever is in front.
    ///
    /// The wait matters: the user may still be lifting the hotkey when the
    /// transcript arrives, and a synthetic V that lands while Option is
    /// physically down becomes Option-Command-V — which pastes as plain text
    /// in some apps and does nothing in others.
    static func paste() {
        waitForModifiersToClear()

        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let v: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private static func waitForModifiersToClear() {
        let interesting: UInt64 = CGEventFlags.maskCommand.rawValue
            | CGEventFlags.maskAlternate.rawValue
            | CGEventFlags.maskControl.rawValue
            | CGEventFlags.maskShift.rawValue
            | CGEventFlags.maskSecondaryFn.rawValue

        // Half a second at most: if a key really is stuck, pasting late is
        // better than not pasting at all.
        for _ in 0..<25 {
            let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
            if flags & interesting == 0 { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        Thread.sleep(forTimeInterval: 0.03)
    }
}

// ---------------------------------------------------------------- Sound

@MainActor
enum Sounds {
    /// Short, quiet, and different enough from each other to tell apart
    /// without looking at the screen.
    static func start() { play("Tink", volume: 0.35) }
    static func stop() { play("Pop", volume: 0.30) }
    static func failure() { play("Basso", volume: 0.35) }

    private static func play(_ name: String, volume: Float) {
        guard Preferences.shared.playSounds, let sound = NSSound(named: name) else { return }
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
