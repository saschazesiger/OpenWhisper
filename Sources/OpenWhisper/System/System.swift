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

    /// Without a paid certificate every version is a new app to macOS. The
    /// entry of the old one stays in the list, looks switched on and does not
    /// count. So the new version removes it once, and what remains to be done
    /// is a single switch instead of minus, plus and choosing a file.
    static func forgetOldVersion() {
        guard !Demo.isOn, !AXIsProcessTrusted(), let id = Bundle.main.bundleIdentifier, let build = fingerprint,
              UserDefaults.standard.string(forKey: "permissionsOfBuild") != build else { return }
        UserDefaults.standard.set(build, forKey: "permissionsOfBuild")
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", id]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        reset.terminationHandler = { Log.write("new build, old Accessibility entry removed: \($0.terminationStatus == 0)") }
        do { try reset.run() } catch { Log.write("tccutil did not start") }
    }

    /// What macOS recognises an unsigned app by.
    private static var fingerprint: String? {
        var code: SecCode?
        var file: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, [], &info) == errSecSuccess,
              let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return nil }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    // ---- Microphone

    static var microphone: AVAuthorizationStatus {
        Demo.isOn ? .authorized : AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func requestMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    // ---- Other places in the system settings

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

    /// On a queue of its own: opening the loudspeaker can take a second, and
    /// neither the bar nor the text may wait for a tick.
    private static let queue = DispatchQueue(label: "openwhisper.sounds", qos: .userInitiated)
    nonisolated(unsafe) private static var players: [String: AVAudioPlayer] = [:]

    static func prepare() { queue.async { ["Tink", "Pop", "Basso"].forEach { _ = player($0) } } }

    nonisolated private static func player(_ name: String) -> AVAudioPlayer? {
        if let known = players[name] { return known }
        let player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff"))
        players[name] = player
        return player
    }

    private static func play(_ name: String, volume: Float) {
        guard Preferences.shared.playSounds, !Demo.isOn else { return }
        queue.async {
            guard let player = player(name) else { return }
            player.volume = volume
            player.currentTime = 0
            player.play()
        }
    }
}

// ---------------------------------------------------------------- Login item

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Returns why it did not work, nil on success.
    @discardableResult
    static func set(_ enabled: Bool) -> String? {
        guard !Preferences.isTrial else { return nil }
        // Started from the disk image: the entry would soon point at nothing.
        if enabled, Place.isTemporary {
            return tr("Move OpenWhisper to the Applications folder first.", "Beweg OpenWhisper zuerst in den Programme-Ordner.")
        }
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

// ---------------------------------------------------------------- Place

enum Place {
    /// The disk image itself, or the hidden place from which macOS starts
    /// apps that were just downloaded.
    static let isTemporary: Bool = {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }()
}

// ---------------------------------------------------------------- VoiceOver

/// Says something that is only to be seen otherwise.
@MainActor
func announce(_ text: String) {
    guard NSWorkspace.shared.isVoiceOverEnabled else { return }
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
        .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
    ])
}
