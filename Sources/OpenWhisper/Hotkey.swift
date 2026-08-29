import AppKit
import Carbon.HIToolbox

// Push-to-talk needs both edges of a key press, and it needs them while
// another app is in front. RegisterEventHotKey cannot do either for a bare
// modifier — and it cannot see Fn at all — so everything here runs through
// a CGEventTap.
//
// A tap is a privilege: it only starts once the app is listed under
// Privacy & Security -> Accessibility, and macOS switches it off again if a
// callback ever takes too long. Both cases are handled below.

// ---------------------------------------------------------------- Keys

/// The modifiers that can be held on their own. Left and right are separate
/// entries because holding the right Command while typing with the left
/// hand is what makes push-to-talk comfortable.
enum ModifierKey: String, Codable, CaseIterable, Identifiable {
    case rightCommand, leftCommand
    case rightOption, leftOption
    case rightControl, leftControl
    case rightShift, leftShift
    case fn

    var id: String { rawValue }

    /// The keycode macOS reports in the flagsChanged event for this exact
    /// physical key. This is what tells left from right reliably.
    var keyCode: Int64 {
        switch self {
        case .leftCommand:  return 55
        case .rightCommand: return 54
        case .leftShift:    return 56
        case .rightShift:   return 60
        case .leftOption:   return 58
        case .rightOption:  return 61
        case .leftControl:  return 59
        case .rightControl: return 62
        case .fn:           return 63
        }
    }

    /// Device-dependent flag bit. The public CGEventFlags constants only say
    /// "some Command is down"; these low bits say which one.
    var mask: UInt64 {
        switch self {
        case .leftCommand:  return 0x000008      // NX_DEVICELCMDKEYMASK
        case .rightCommand: return 0x000010      // NX_DEVICERCMDKEYMASK
        case .leftShift:    return 0x000002      // NX_DEVICELSHIFTKEYMASK
        case .rightShift:   return 0x000004      // NX_DEVICERSHIFTKEYMASK
        case .leftOption:   return 0x000020      // NX_DEVICELALTKEYMASK
        case .rightOption:  return 0x000040      // NX_DEVICERALTKEYMASK
        case .leftControl:  return 0x000001      // NX_DEVICELCTLKEYMASK
        case .rightControl: return 0x002000      // NX_DEVICERCTLKEYMASK
        case .fn:           return UInt64(CGEventFlags.maskSecondaryFn.rawValue)
        }
    }

    var label: String {
        switch self {
        case .rightCommand: return "Right Command"
        case .leftCommand:  return "Left Command"
        case .rightOption:  return "Right Option"
        case .leftOption:   return "Left Option"
        case .rightControl: return "Right Control"
        case .leftControl:  return "Left Control"
        case .rightShift:   return "Right Shift"
        case .leftShift:    return "Left Shift"
        case .fn:           return "Fn (Globe)"
        }
    }

    var symbol: String {
        switch self {
        case .rightCommand, .leftCommand: return "\u{2318}"
        case .rightOption, .leftOption:   return "\u{2325}"
        case .rightControl, .leftControl: return "\u{2303}"
        case .rightShift, .leftShift:     return "\u{21E7}"
        case .fn:                         return "fn"
        }
    }

    var side: String {
        switch self {
        case .rightCommand, .rightOption, .rightControl, .rightShift: return "right"
        case .leftCommand, .leftOption, .leftControl, .leftShift:     return "left"
        case .fn:                                                     return ""
        }
    }

    /// Every keycode a modifier key can have. Anything else arriving as a
    /// flagsChanged event is not a modifier being pressed — see the Fn note
    /// in `matchesFlagsChanged`.
    static let allKeyCodes: Set<Int64> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
}

// ---------------------------------------------------------------- Hotkey

struct Hotkey: Codable, Equatable {
    enum Kind: String, Codable { case modifier, key }

    var kind: Kind
    var modifier: ModifierKey?
    var keyCode: UInt16?
    /// Required modifiers for a `key` hotkey, as CGEventFlags raw bits.
    var flags: UInt64

    static let rightCommand = Hotkey(kind: .modifier, modifier: .rightCommand, keyCode: nil, flags: 0)

    var usesFn: Bool { kind == .modifier && modifier == .fn }

    /// How the combination is printed, e.g. "⌥ Space" or "⌘ right".
    var label: String {
        switch kind {
        case .modifier:
            guard let modifier else { return "—" }
            return modifier.side.isEmpty
                ? modifier.symbol
                : "\(modifier.symbol) \(modifier.side)"
        case .key:
            guard let keyCode else { return "—" }
            var parts: [String] = []
            let f = CGEventFlags(rawValue: flags)
            if f.contains(.maskControl)   { parts.append("\u{2303}") }
            if f.contains(.maskAlternate) { parts.append("\u{2325}") }
            if f.contains(.maskShift)     { parts.append("\u{21E7}") }
            if f.contains(.maskCommand)   { parts.append("\u{2318}") }
            parts.append(KeyNames.name(for: keyCode))
            return parts.joined(separator: " ")
        }
    }

    /// Longer wording for sentences like "Hold ⌘ right to dictate".
    var spokenLabel: String {
        switch kind {
        case .modifier: return modifier?.label ?? "—"
        case .key:      return label
        }
    }
}

/// Names for the non-modifier keys, by keycode. Only what a hotkey
/// realistically uses — anything unknown falls back to its number.
enum KeyNames {
    private static let table: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J",
        39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
        50: "`", 36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Escape",
        65: ".", 67: "*", 69: "+", 71: "Clear", 75: "/", 76: "Enter", 78: "-", 81: "=",
        82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8",
        92: "9", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        103: "F11", 105: "F13", 107: "F14", 109: "F10", 111: "F12", 113: "F15",
        114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete", 118: "F4",
        119: "End", 120: "F2", 121: "Page Down", 122: "F1", 123: "\u{2190}",
        124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}",
    ]

    static func name(for code: UInt16) -> String { table[code] ?? "Key \(code)" }
}

// ---------------------------------------------------------------- Monitor

/// Watches the keyboard system-wide and reports the two moments that
/// matter: the key went down, the key came up.
@MainActor
final class HotkeyMonitor {
    static let shared = HotkeyMonitor()

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onCancel: (() -> Void)?

    /// True while the configured key is physically down.
    private(set) var isHeld = false
    /// Set when macOS refused the tap, so the UI can explain why.
    private(set) var lastError: String?
    /// Counts how often macOS switched the tap off on us. Shown in
    /// diagnostics — a rising number means something is stalling the app.
    private(set) var timeoutRecoveries = 0

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var watchdog: Timer?
    private var hotkey = Hotkey.rightCommand
    private var paused = false
    /// True when the matching key-down was consumed. Without this, a key-up
    /// could be swallowed after its key-down went through to another app,
    /// leaving that app with a key it believes is still held.
    private var consumedKeyDown = false

    private init() {
        NotificationCenter.default.addObserver(
            forName: .hotkeyChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        // Sleep can leave the tap in a state where events stop arriving.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuild(reason: "woke from sleep") }
            }
    }

    var isRunning: Bool {
        if Demo.isOn { return true }
        guard let tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    // ------------------------------------------------------------ lifecycle

    func start() {
        reload()
        watchdog?.invalidate()
        // Cheap heartbeat. It repairs three different failures: a tap macOS
        // disabled, a tap that could not be created because permission was
        // still missing, and a key-up that never arrived.
        watchdog = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    func stop() {
        watchdog?.invalidate()
        watchdog = nil
        teardown()
    }

    private func reload() {
        hotkey = Preferences.shared.hotkey
        paused = Preferences.shared.hotkeyPaused
        if isHeld { releaseNow() }
        rebuild(reason: "settings changed")
    }

    private func rebuild(reason: String) {
        teardown()
        guard !paused else { lastError = nil; return }
        install()
    }

    private func teardown() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        source = nil
        tap = nil
    }

    private func install() {
        guard Permissions.hasAccessibility || Permissions.canListenToEvents else {
            lastError = "Accessibility permission is missing."
            Log.write("tap not created: not trusted "
                      + "(accessibility=\(Permissions.hasAccessibility) "
                      + "inputMonitoring=\(Permissions.canListenToEvents))")
            return
        }

        let mask = (1 << CGEventType.flagsChanged.rawValue)
                 | (1 << CGEventType.keyDown.rawValue)
                 | (1 << CGEventType.keyUp.rawValue)

        // A default tap (not listenOnly) so a plain-key hotkey can be
        // swallowed instead of also typing into the frontmost app. Modifier
        // events are always passed through — swallowing those would leave
        // other apps with a stuck Command key.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            lastError = "macOS refused the keyboard tap. Removing and re-adding OpenWhisper "
                      + "under Accessibility usually fixes it."
            Log.write("tap refused by macOS although the app looks trusted")
            return
        }

        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        lastError = nil
        Log.write("key tap installed for \(hotkey.label)")
    }

    private func check() {
        guard !paused else { return }

        if tap == nil {
            // Permission may have been granted since the last attempt.
            if Permissions.hasAccessibility { install() }
            return
        }
        if let tap, !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        // A key-up can go missing: while the tap was off, during a Space
        // switch, or when a full-screen game grabs the keyboard. Without
        // this the app would record until the disk fills up.
        guard isHeld else { return }
        switch hotkey.kind {
        case .modifier:
            if let modifier = hotkey.modifier {
                let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
                if flags & modifier.mask == 0 { releaseNow() }
            }
        case .key:
            if let code = hotkey.keyCode,
               !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(code)) {
                consumedKeyDown = false
                releaseNow()
            }
        }
    }

    // ------------------------------------------------------------ events

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS disables a tap whose callback was too slow, and after some
        // kinds of user input. Neither is fatal as long as it is switched
        // back on — otherwise the hotkey silently stops working, which is
        // the classic "it worked yesterday" bug report.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByTimeout { timeoutRecoveries += 1 }
            Log.write("macOS disabled the tap (\(type == .tapDisabledByTimeout ? "timeout" : "user input")) — re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if isHeld { releaseNow() }
            return Unmanaged.passUnretained(event)
        }

        guard !paused else { return Unmanaged.passUnretained(event) }

        let code = event.getIntegerValueField(.keyboardEventKeycode)

        switch hotkey.kind {
        case .modifier:
            if type == .flagsChanged, let modifier = hotkey.modifier,
               matchesFlagsChanged(modifier: modifier, code: code) {
                let down = event.flags.rawValue & modifier.mask != 0
                if down, !isHeld { pressNow() }
                else if !down, isHeld { releaseNow() }
            }
            // Escape gives a way out that does not need the mouse.
            if type == .keyDown, isHeld, code == 53 { cancelNow() }

        case .key:
            guard let wanted = hotkey.keyCode, code == Int64(wanted) else {
                if type == .keyDown, isHeld, code == 53 { cancelNow() }
                return Unmanaged.passUnretained(event)
            }
            let required = CGEventFlags(rawValue: hotkey.flags)
            let present = event.flags.intersection([.maskCommand, .maskAlternate,
                                                    .maskControl, .maskShift])
            if type == .keyDown {
                guard present == required else { return Unmanaged.passUnretained(event) }
                // Auto-repeat fires many times while a key is held; only the
                // first one starts a recording, and all of them are eaten.
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0, !isHeld { pressNow() }
                consumedKeyDown = true
                return nil
            }
            if type == .keyUp {
                if isHeld { releaseNow() }
                guard consumedKeyDown else { return Unmanaged.passUnretained(event) }
                consumedKeyDown = false
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }

    /// Decides whether a flagsChanged event really is *our* modifier.
    ///
    /// Two traps live here:
    ///
    /// 1. The Fn bit is not only set by the Fn key. On built-in keyboards the
    ///    arrow keys, Home/End and the F-row carry it as well, so code that
    ///    only asks "is the Fn flag set?" starts recording every time the
    ///    user presses an arrow key. Checking the keycode of the event fixes
    ///    that: only keycode 63 is the physical Fn key.
    /// 2. Some third-party keyboards send no keycode at all for Fn. For those
    ///    a keycode of 0 is accepted as well — but only for Fn, and only
    ///    because 0 is the "A" key, which never produces flagsChanged.
    private func matchesFlagsChanged(modifier: ModifierKey, code: Int64) -> Bool {
        if code == modifier.keyCode { return true }
        if modifier == .fn, code == 0 { return true }
        return false
    }

    // ------------------------------------------------------------ edges

    private func pressNow() {
        isHeld = true
        onPress?()
    }

    private func releaseNow() {
        isHeld = false
        onRelease?()
    }

    private func cancelNow() {
        isHeld = false
        onCancel?()
    }
}
