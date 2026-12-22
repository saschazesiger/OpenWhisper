import AppKit
import Carbon.HIToolbox

// Push-to-talk needs both edges of a key press, and it needs them while
// another app is in front. RegisterEventHotKey cannot do either for a bare
// modifier, and it cannot see Fn at all. So everything here runs through a
// CGEventTap.
//
// A tap is a privilege: it only starts once the app is allowed under
// Privacy & Security, and macOS switches it off again if a callback ever
// takes too long. Every key of the whole Mac waits for that callback, so it
// has a thread of its own. Typing stays quick even while this app is busy
// drawing.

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
        case .rightCommand: return tr("Right Command", "Rechte Befehlstaste")
        case .leftCommand:  return tr("Left Command", "Linke Befehlstaste")
        case .rightOption:  return tr("Right Option", "Rechte Wahltaste")
        case .leftOption:   return tr("Left Option", "Linke Wahltaste")
        case .rightControl: return tr("Right Control", "Rechte Controltaste")
        case .leftControl:  return tr("Left Control", "Linke Controltaste")
        case .rightShift:   return tr("Right Shift", "Rechte Umschalttaste")
        case .leftShift:    return tr("Left Shift", "Linke Umschalttaste")
        case .fn:           return tr("Fn (Globe)", "Fn (Weltkugel)")
        }
    }

    /// Keys people use for shortcuts all day long. Pressing one shows
    /// nothing until it is clear that no shortcut follows.
    var isBusyKey: Bool { ![.rightCommand, .rightOption, .rightControl, .fn].contains(self) }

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
        case .rightCommand, .rightOption, .rightControl, .rightShift: return tr("right", "rechts")
        case .leftCommand, .leftOption, .leftControl, .leftShift:     return tr("left", "links")
        case .fn:                                                     return ""
        }
    }

    /// Every keycode a modifier key can have. Anything else arriving as a
    /// flagsChanged event is not a modifier being pressed. See the Fn note in
    /// `isOurModifier`.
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

    var isUsable: Bool { kind == .modifier ? modifier != nil : keyCode != nil }

    var usesFn: Bool { kind == .modifier && modifier == .fn }

    /// How the combination is printed, e.g. "⌥ Space" or "⌘ right".
    var label: String {
        switch kind {
        case .modifier:
            guard let modifier else { return "?" }
            return modifier.side.isEmpty
                ? modifier.symbol
                : "\(modifier.symbol) \(modifier.side)"
        case .key:
            guard let keyCode else { return "?" }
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

    /// Longer wording, for sentences.
    var spokenLabel: String {
        switch kind {
        case .modifier: return modifier?.label ?? "?"
        case .key:      return label
        }
    }
}

/// Names for the non-modifier keys, by keycode, and the way back.
enum KeyNames {
    private static let special: [UInt16: String] = [
        36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Escape", 71: "Clear", 76: "Enter",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 105: "F13", 106: "F16",
        107: "F14", 109: "F10", 111: "F12", 113: "F15", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        114: "Help", 115: "Home", 116: "Page Up", 117: "Forward Delete", 118: "F4",
        119: "End", 120: "F2", 121: "Page Down", 122: "F1", 123: "\u{2190}",
        124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}",
    ]

    /// Letters depend on the keyboard layout: on a German keyboard the key
    /// between T and U is a Z.
    static func name(for code: UInt16) -> String {
        special[code] ?? character(for: code)?.uppercased() ?? "Key \(code)"
    }

    static func code(for character: String) -> CGKeyCode? {
        (0..<UInt16(51)).first { Self.character(for: $0) == character }
    }

    private static func character(for code: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length)
        return text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).isEmpty ? nil : text
    }
}

// ---------------------------------------------------------------- Listener

/// The part that runs on the keyboard thread. It decides at once whether a
/// key belongs to this app, and passes on what it means.
final class KeyListener: @unchecked Sendable {
    /// Marks the app's own Command-V, so it is not taken for a shortcut.
    static let ownMark: Int64 = 0x4F57_4B59

    /// Called on the main thread.
    var onAction: (@MainActor (KeyGesture.Action) -> Void)?

    private let lock = NSLock()
    private var gesture = KeyGesture()
    private var hotkey = Hotkey.rightCommand
    private var paused = false
    private var isKeyDown = false
    /// True when the matching key-down was swallowed. Letting only the
    /// key-up through would confuse the app in front.
    private var swallowed = false
    private var timeouts = 0
    private var recent: [TimeInterval] = []
    private var tap: CFMachPort?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var timeoutRecoveries: Int { lock.lock(); defer { lock.unlock() }; return timeouts }
    /// A dictation is being spoken, with the key or hands-free.
    var isActive: Bool { lock.lock(); defer { lock.unlock() }; return gesture.isActive }
    var isHeld: Bool { lock.lock(); defer { lock.unlock() }; return isKeyDown }

    func use(_ hotkey: Hotkey, paused: Bool) {
        lock.lock(); defer { lock.unlock() }
        self.hotkey = hotkey
        self.paused = paused
        isKeyDown = false
        swallowed = false
        gesture = KeyGesture()
    }

    func attach(_ tap: CFMachPort?) { lock.lock(); self.tap = tap; lock.unlock() }

    /// Hands-free began with a click.
    func lockFromOutside() { lock.lock(); gesture.lockFromOutside(); lock.unlock() }
    /// The dictation ended without the key.
    func reset() { lock.lock(); gesture.reset(keyDown: isKeyDown); lock.unlock() }

    /// The double-tap window has passed.
    func expire() { lock.lock(); let action = gesture.expire(at: now); lock.unlock(); report(action) }

    /// A key-up can go missing: while the tap was off, or when a full-screen
    /// game grabs the keyboard. Compares with what the keyboard really does.
    func compareWithKeyboard() {
        lock.lock()
        var action = KeyGesture.Action.none
        if isKeyDown, !isPhysicallyDown {
            isKeyDown = false
            swallowed = false
            action = gesture.up(at: now)
        }
        lock.unlock()
        report(action)
    }

    private var isPhysicallyDown: Bool {
        switch hotkey.kind {
        case .modifier:
            guard let modifier = hotkey.modifier else { return false }
            return CGEventSource.flagsState(.combinedSessionState).rawValue & modifier.mask != 0
        case .key:
            guard let code = hotkey.keyCode else { return false }
            return CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(code))
        }
    }

    private func report(_ action: KeyGesture.Action) {
        guard action != .none else { return }
        let asked = now
        DispatchQueue.main.async {
            let waited = (self.now - asked) * 1_000
            if waited > 50 { Log.write(String(format: "the main thread was busy for %.0f ms", waited)) }
            MainActor.assumeIsolated { self.onAction?(action) }
        }
    }

    // ------------------------------------------------------------ events

    /// Returns true when the key is for this app only.
    func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Not fatal, as long as it is switched on again. Otherwise the
            // key silently stops working. But not without the permission: a
            // tap that may no longer answer holds up every key and click of
            // the whole Mac. Nor again and again, for the same reason.
            let isTrusted = AXIsProcessTrusted()
            lock.lock()
            if type == .tapDisabledByTimeout {
                timeouts += 1
                recent = recent.filter { now - $0 < 10 } + [now]
            }
            if let tap, isTrusted, recent.count < 4 { CGEvent.tapEnable(tap: tap, enable: true) }
            lock.unlock()
            compareWithKeyboard()
            return false
        }
        lock.lock()
        var actions: [KeyGesture.Action] = []
        let swallow = paused || event.getIntegerValueField(.eventSourceUserData) == Self.ownMark
            ? false : decide(type: type, event: event, actions: &actions)
        lock.unlock()
        actions.forEach(report)
        return swallow
    }

    private func decide(type: CGEventType, event: CGEvent, actions: inout [KeyGesture.Action]) -> Bool {
        if type == .leftMouseDown {
            // Command-click is a shortcut as well.
            if hotkey.kind == .modifier { actions.append(gesture.otherKey(at: now)) }
            return false
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)

        if type == .keyDown, code == 53, gesture.isActive {
            actions.append(gesture.escape())
            return true
        }

        switch hotkey.kind {
        case .modifier:
            guard let modifier = hotkey.modifier else { return false }
            if type == .flagsChanged {
                if isOurModifier(modifier, code: code) {
                    let down = event.flags.rawValue & modifier.mask != 0
                    if down != isKeyDown {
                        isKeyDown = down
                        actions.append(down ? gesture.down(at: now) : gesture.up(at: now))
                    }
                } else if isKeyDown {
                    actions.append(gesture.otherKey(at: now))
                }
            } else if type == .keyDown {
                actions.append(gesture.otherKey(at: now))
            }
            // Never swallowed: another app would believe Command is stuck.
            return false

        case .key:
            guard let wanted = hotkey.keyCode, code == Int64(wanted), type != .flagsChanged else { return false }
            if type == .keyDown {
                let relevant: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
                let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                if isRepeat { return swallowed }
                guard event.flags.intersection(relevant) == CGEventFlags(rawValue: hotkey.flags) else { return false }
                isKeyDown = true
                swallowed = true
                actions.append(gesture.down(at: now))
                return true
            }
            guard type == .keyUp, swallowed else { return false }
            swallowed = false
            isKeyDown = false
            actions.append(gesture.up(at: now))
            return true
        }
    }

    /// Two traps live here. The Fn flag is also set by arrow keys and the
    /// F-row, so the flag alone would start a dictation with every arrow
    /// key: the key code has to match. And some keyboards send no key code
    /// at all for Fn, which arrives as 0. That is the "A" key, which never
    /// produces this kind of event, so accepting it is safe.
    private func isOurModifier(_ modifier: ModifierKey, code: Int64) -> Bool {
        code == modifier.keyCode || (modifier == .fn && code == 0)
    }
}

// ---------------------------------------------------------------- Monitor

/// Creates the tap, keeps it alive, and tells the rest of the app about it.
@MainActor
final class HotkeyMonitor {
    static let shared = HotkeyMonitor()

    let listener = KeyListener()
    /// Set when macOS refused the tap, so the interface can explain why.
    private(set) var lastError: String?

    private var tap: CFMachPort?
    private var watchdog: Timer?
    private var thread: KeyboardThread?

    private init() {
        NotificationCenter.default.addObserver(forName: .hotkeyChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        // Sleep can leave a tap behind that looks fine and hears nothing.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuild() }
            }
    }

    var isRunning: Bool {
        if Demo.isOn { return true }
        guard let tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func start() {
        reload()
        watchdog?.invalidate()
        // Repairs three things: a tap macOS switched off, a tap that had no
        // permission yet, and a key-up that never came.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.6
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func reload() {
        listener.use(Preferences.shared.hotkey, paused: Preferences.shared.hotkeyPaused)
        Dictation.shared.keyWasReconfigured()
        rebuild()
    }

    /// While a new key is being chosen, the old one has a rest.
    func pauseForRecording(_ on: Bool) { listener.use(Preferences.shared.hotkey, paused: on || Preferences.shared.hotkeyPaused) }

    /// Called every second while the window is open, so that a permission
    /// just given or taken away works at once.
    func look() { check() }

    private func rebuild() {
        teardown()
        lastError = nil
        if !Preferences.shared.hotkeyPaused { install() }
    }

    private func teardown() {
        thread?.stop()
        thread = nil
        listener.attach(nil)
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        tap = nil
    }

    private func install() {
        guard Permissions.hasAccessibility || Permissions.canListenToEvents else {
            lastError = "no permission"
            return
        }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp, .leftMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }

        // Not "listen only": Escape and a plain hotkey must not also reach
        // the app in front.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, reference in
                guard let reference else { return Unmanaged.passUnretained(event) }
                let listener = Unmanaged<KeyListener>.fromOpaque(reference).takeUnretainedValue()
                return listener.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(listener).toOpaque()
        ) else {
            if lastError != "refused" { Log.write("macOS refused the key tap although the app looks trusted") }
            lastError = "refused"
            return
        }
        self.tap = tap
        listener.attach(tap)
        thread = KeyboardThread(tap)
        CGEvent.tapEnable(tap: tap, enable: true)
        lastError = nil
        Log.write("listening for \(Preferences.shared.hotkey.label)")
    }

    private func check() {
        guard !Preferences.shared.hotkeyPaused else { return }
        guard let tap else {
            install()
            return
        }
        guard Permissions.hasAccessibility || Permissions.canListenToEvents else {
            Log.write("the permission for the keyboard is gone")
            teardown()
            lastError = "no permission"
            return
        }
        if !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
            // Still off means the permission is gone or was replaced.
            if !CGEvent.tapIsEnabled(tap: tap) { rebuild() }
        }
        listener.compareWithKeyboard()
    }
}

/// A run loop of its own for the key tap.
private final class KeyboardThread: @unchecked Sendable {
    private var loop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    init(_ tap: CFMachPort) {
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let thread = Thread { [self] in
            loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "openwhisper.keyboard"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
    }

    func stop() {
        guard let loop else { return }
        CFRunLoopStop(loop)
        self.loop = nil
    }
}
