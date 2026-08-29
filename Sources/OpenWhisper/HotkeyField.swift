import AppKit
import SwiftUI

// Picking the key. Two ways in, because neither covers everything:
//
//  · a list of the modifiers that can be held on their own — the natural fit
//    for push-to-talk, and the only way to choose Fn;
//  · a recorder for a normal key combination, for people who would rather
//    hold F13 or Control-Space.

struct HotkeyField: View {
    @EnvironmentObject var preferences: Preferences
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                KeyCap(text: preferences.hotkey.label, size: 15)
                Text(preferences.hotkey.kind == .modifier
                     ? "Hold it down, speak, let go."
                     : "Hold the combination, speak, let go.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            Picker("", selection: Binding(
                get: { preferences.hotkey.kind == .modifier ? preferences.hotkey.modifier : nil },
                set: { newValue in
                    if let newValue {
                        preferences.hotkey = Hotkey(kind: .modifier, modifier: newValue,
                                                    keyCode: nil, flags: 0)
                    }
                })) {
                ForEach(ModifierKey.allCases) { key in
                    Text(key.label).tag(Optional(key))
                }
                if preferences.hotkey.kind == .key {
                    Text(preferences.hotkey.label).tag(Optional<ModifierKey>.none)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 260, alignment: .leading)

            HStack(spacing: 10) {
                Button(isRecording ? "Press a key combination…" : "Use a key combination instead") {
                    isRecording ? stopRecording() : startRecording()
                }
                .buttonStyle(.bordered)
                if isRecording {
                    Text("Escape cancels.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            if preferences.hotkey.usesFn {
                FnWarning()
            }
        }
        .onDisappear { stopRecording() }
    }

    // ------------------------------------------------------------ recorder

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            if event.type == .keyDown {
                if event.keyCode == 53 { stopRecording(); return nil }   // Escape
                let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                    .intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
                preferences.hotkey = Hotkey(kind: .key, modifier: nil,
                                            keyCode: event.keyCode, flags: flags.rawValue)
                stopRecording()
                return nil
            }
            // A bare modifier pressed while recording is treated as the
            // modifier choice, so both paths lead somewhere sensible.
            if event.type == .flagsChanged,
               let key = ModifierKey.allCases.first(where: { $0.keyCode == Int64(event.keyCode) }),
               UInt64(event.modifierFlags.rawValue) & key.mask != 0 {
                preferences.hotkey = Hotkey(kind: .modifier, modifier: key, keyCode: nil, flags: 0)
                stopRecording()
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Fn is special enough to deserve its own paragraph. macOS keeps the key
/// for itself unless it is told not to, and then nothing reaches this app.
struct FnWarning: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Fn needs one system setting").font(.system(size: 12, weight: .semibold))
                    Text("macOS gives the Fn (Globe) key its own job — usually showing the emoji "
                         + "picker or switching keyboard language. Set it to “Do Nothing”, "
                         + "otherwise that panel pops up every time you dictate.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("System Settings → Keyboard → “Press 🌐 key to” → Do Nothing")
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                    Button("Open Keyboard settings") { Permissions.openKeyboardSettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
    }
}
