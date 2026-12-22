import SwiftUI

// The two permissions, wherever they are asked for: during setup, and on the
// home page when one of them is missing.

struct Permissioning: View {
    var onlyIfMissing = false
    @EnvironmentObject var status: SystemStatus
    @State private var hasAsked = false

    var body: some View {
        if !onlyIfMissing || !status.allGranted {
            Card(title: onlyIfMissing ? tr("Permission missing", "Berechtigung fehlt") : nil, spacing: 16) {
                if !onlyIfMissing || status.microphone != .authorized { microphone }
                if !onlyIfMissing { Divider() }
                if !onlyIfMissing || status.control != .granted { control }
            }
        }
    }

    private var microphone: some View {
        PermissionRow(symbol: "mic.fill", title: tr("Microphone", "Mikrofon"),
                      text: tr("To hear you while you dictate. Never at any other time.",
                               "Damit ich dich höre, während du diktierst. Sonst nie."),
                      isGranted: status.microphone == .authorized) {
            Button(status.microphone == .notDetermined ? tr("Allow", "Erlauben") : tr("Open settings", "Einstellungen öffnen")) {
                if status.microphone == .notDetermined {
                    Task { _ = await Permissions.requestMicrophone(); status.refresh() }
                } else {
                    Permissions.openMicrophoneSettings()
                }
            }
            .buttonStyle(.main)
        }
    }

    private var control: some View {
        VStack(alignment: .leading, spacing: 11) {
            PermissionRow(symbol: "keyboard.fill", title: tr("Accessibility", "Bedienungshilfen"),
                          text: tr("To notice your key in every app and to insert the text at the cursor.",
                                   "Damit deine Taste in jeder App wirkt und der Text an deinem Cursor landet."),
                          isGranted: status.control == .granted) {
                Button(tr("Open settings", "Einstellungen öffnen")) {
                    if !hasAsked { Permissions.requestAccessibility(); hasAsked = true }
                    Permissions.openAccessibilitySettings()
                }
                .buttonStyle(.main)
            }
            if status.control != .granted {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Text("\(index + 1)").font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.violet).frame(width: 12)
                            Text(step).font(.system(size: 12.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button(tr("Show OpenWhisper in Finder", "OpenWhisper im Finder zeigen")) { Permissions.showAppInFinder() }
                        .buttonStyle(.quiet).padding(.top, 3)
                }
                .padding(.leading, 47)
            }
        }
    }

    private var steps: [String] {
        if status.control == .tooWeak {
            return [
                tr("OpenWhisper is on the list, but macOS does not let it press keys.",
                   "OpenWhisper steht auf der Liste, darf aber keine Tasten drücken."),
                tr("Select it, remove it with the minus button, and add it again with plus.",
                   "Wähle es aus, entferne es mit Minus und füge es mit Plus wieder hinzu."),
                Permissions.hasTwoLists
                    ? tr("If macOS asks for the kind of access, choose “System & App Protection Override”.",
                         "Fragt macOS nach der Art des Zugriffs, wähle «System & App Protection Override» und nicht die reine Bedienungshilfe.")
                    : tr("Switch it on.", "Schalte es ein."),
            ]
        }
        if Permissions.hasTwoLists {
            return [
                tr("Press the plus button below the list and choose OpenWhisper from Applications.",
                   "Drück unter der Liste auf Plus und wähle OpenWhisper aus den Programmen."),
                tr("If macOS asks for the kind of access, choose “System & App Protection Override”.",
                   "Fragt macOS nach der Art des Zugriffs, wähle «System & App Protection Override» und nicht die reine Bedienungshilfe."),
                tr("Come back. This page notices it by itself.", "Komm zurück. Diese Seite merkt es von selbst."),
            ]
        }
        return [
            tr("Find OpenWhisper in the list and switch it on. If it is missing, add it with plus.",
               "Such OpenWhisper in der Liste und schalte es ein. Fehlt es, füg es mit Plus hinzu."),
            tr("Come back. This page notices it by itself.", "Komm zurück. Diese Seite merkt es von selbst."),
        ]
    }
}

private struct PermissionRow<Action: View>: View {
    var symbol: String
    var title: String
    var text: String
    var isGranted: Bool
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: isGranted ? "checkmark" : symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isGranted ? Color.white : Theme.violet)
                .frame(width: 34, height: 34)
                .background(Circle().fill(isGranted ? AnyShapeStyle(Theme.mint) : AnyShapeStyle(Theme.violet.opacity(0.15))))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if isGranted {
                Text(tr("Granted", "Erlaubt")).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
            } else {
                action
            }
        }
        .animation(Motion.morph, value: isGranted)
    }
}
