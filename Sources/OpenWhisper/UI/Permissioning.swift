import SwiftUI

// The two permissions, wherever they are asked for: in the setup, and above
// the history when one of them is missing.

struct MicrophonePermission: View {
    @EnvironmentObject var status: SystemStatus

    var body: some View {
        PermissionRow(title: tr("Microphone", "Mikrofon"),
                      text: tr("To hear you while you dictate.", "Damit ich dich höre, während du diktierst."),
                      button: status.microphone == .notDetermined ? tr("Allow", "Erlauben") : tr("Open settings", "Einstellungen öffnen"),
                      isGranted: status.microphone == .authorized) {
            if status.microphone == .notDetermined {
                Task {
                    _ = await Permissions.requestMicrophone()
                    status.refresh()
                }
            } else {
                Permissions.openMicrophoneSettings()
            }
        }
    }
}

struct AccessibilityPermission: View {
    @EnvironmentObject var status: SystemStatus
    @State private var hasAsked = false

    var body: some View {
        PermissionRow(title: tr("Accessibility", "Bedienungshilfen"),
                      text: status.control == .granted ? purpose : purpose + " " + instructions,
                      button: tr("Open settings", "Einstellungen öffnen"),
                      isGranted: status.control == .granted) {
            if !hasAsked { Permissions.requestAccessibility() }
            hasAsked = true
            Permissions.openAccessibilitySettings()
        }
    }

    private var purpose: String {
        tr("So your key works in every app and the text lands at the cursor.",
           "Damit deine Taste in jeder App wirkt und der Text am Cursor landet.")
    }

    /// Since macOS 27.3 the list exists in two strengths, and only the
    /// stronger one is enough.
    private var instructions: String {
        let override = tr("If macOS asks, choose “System & App Protection Override”.",
                          "Fragt macOS nach, wähle «System & App Protection Override».")
        if status.control == .tooWeak {
            let again = tr("OpenWhisper is on the list, but may not press keys. Remove it with the minus button and add it again with plus.",
                           "OpenWhisper steht auf der Liste, darf aber keine Tasten drücken. Entferne es mit Minus und füge es mit Plus wieder hinzu.")
            return Permissions.hasTwoLists ? again + " " + override : again
        }
        if Permissions.hasTwoLists {
            return tr("Press the plus button below the list and choose OpenWhisper.",
                      "Drück unter der Liste auf Plus und wähle OpenWhisper.") + " " + override
        }
        return tr("Switch OpenWhisper on in the list.", "Schalte OpenWhisper in der Liste ein.")
    }
}

private struct PermissionRow: View {
    var title: String
    var text: String
    var button: String
    var isGranted: Bool
    var action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isGranted {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.good)
                    .accessibilityLabel(tr("Allowed", "Erlaubt"))
            } else {
                Button(button, action: action)
                    .accessibilityLabel(title + ": " + button)
            }
        }
        .animation(Motion.fade, value: isGranted)
    }
}
