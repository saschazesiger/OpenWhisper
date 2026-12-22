import AppKit
import SwiftUI

// Picking the key. A list of the keys that can be held on their own, and a
// recorder for everything else, such as F13 or Control-Space.

struct HotkeyField: View {
    @EnvironmentObject var preferences: Preferences
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var alone: ModifierKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Row(title: tr("Key", "Taste"),
                help: isRecording ? tr("Now press the key or combination. Escape cancels.", "Drück jetzt die Taste oder Kombination. Escape bricht ab.")
                    : tr("Hold it to speak, tap it twice for hands-free.", "Zum Sprechen halten, für freie Hände zweimal tippen.")) {
                HStack(spacing: 10) {
                    Menu {
                        ForEach(ModifierKey.allCases) { key in
                            Button(key.label) { preferences.hotkey = Hotkey(kind: .modifier, modifier: key, keyCode: nil, flags: 0) }
                        }
                        Divider()
                        Button(tr("Another key or combination …", "Andere Taste oder Kombination …")) { startRecording() }
                    } label: { Text(tr("Change", "Ändern")) }
                    .fixedSize()
                    KeyCap(text: isRecording ? "…" : preferences.hotkey.label, size: 14)
                }
            }
            if preferences.hotkey.usesFn { FnWarning() }
        }
        .onDisappear { stopRecording() }
    }

    // ------------------------------------------------------------ recorder

    private func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        // Otherwise the present key would start a dictation here.
        HotkeyMonitor.shared.pauseForRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            if event.type == .keyDown {
                if event.keyCode == 53 { stopRecording(); return nil }   // Escape
                let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                    .intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
                // A bare letter would be gone from the keyboard.
                // Arrow keys carry the function flag too, so the list is spelled out.
                let hasModifier = !flags.isDisjoint(with: [.maskCommand, .maskAlternate, .maskControl])
                guard hasModifier || Self.functionKeys.contains(event.keyCode) else { NSSound.beep(); return nil }
                preferences.hotkey = Hotkey(kind: .key, modifier: nil,
                                            keyCode: event.keyCode, flags: flags.rawValue)
                stopRecording()
                return nil
            }
            // A modifier alone counts when it is let go without another key:
            // until then it may be the beginning of a combination.
            if let key = ModifierKey.allCases.first(where: { $0.keyCode == Int64(event.keyCode) }) {
                if UInt64(event.modifierFlags.rawValue) & key.mask != 0 {
                    alone = key
                } else if alone == key {
                    preferences.hotkey = Hotkey(kind: .modifier, modifier: key, keyCode: nil, flags: 0)
                    stopRecording()
                }
                return nil
            }
            return event
        }
    }

    /// F1 to F20.
    private static let functionKeys: Set<UInt16> = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]

    private func stopRecording() {
        guard isRecording else { return }
        HotkeyMonitor.shared.pauseForRecording(false)
        isRecording = false
        alone = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// macOS keeps the Fn key for itself unless it is told not to.
struct FnWarning: View {
    var body: some View {
        Attention(symbol: "globe", title: tr("Fn needs one system setting", "Fn braucht eine Systemeinstellung"),
                  text: tr("macOS opens emoji or switches the keyboard with this key. Under Keyboard set “Press Globe key to” to “Do Nothing”.",
                           "macOS öffnet mit dieser Taste die Emoji oder wechselt die Tastatur. Stell unter Tastatur «Drücken der Weltkugeltaste» auf «Keine Aktion».")) {
            Button(tr("Open keyboard settings", "Tastatureinstellungen öffnen")) { Permissions.openKeyboardSettings() }.buttonStyle(.quiet)
        }
    }
}
