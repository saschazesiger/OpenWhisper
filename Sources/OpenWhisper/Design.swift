import SwiftUI

// Shared building blocks. Colours come from the system palettes wherever
// possible, so the interface matches whatever macOS calls a window this
// year; only the brand accent is hard-coded.
//
// The app runs in light appearance only — set once in App.swift — so every
// colour here has exactly one job to do.

/// Violet from the logo capsule.
let accent = Color(red: 0.55, green: 0.47, blue: 0.98)

/// Used while audio is being captured. Recording is the one state that is
/// allowed to shout.
let recordingRed = Color(red: 0.94, green: 0.33, blue: 0.31)

// ---------------------------------------------------------------- Page

/// Every page looks the same from the outside: title, subtitle, scrolling
/// body, identical margins.
struct Page<Content: View>: View {
    var title: String
    var subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 22, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                content
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// ---------------------------------------------------------------- Card

struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

// ---------------------------------------------------------------- Rows

struct StatusRow: View {
    var symbol: String
    var label: String
    var value: String
    var color: Color?
    var busy = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            if busy {
                ProgressView().controlSize(.small)
            } else {
                HStack(spacing: 6) {
                    if let color { Circle().fill(color).frame(width: 7, height: 7) }
                    Text(value)
                        .font(.system(size: 13, weight: .medium))
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }
}

/// A labelled control with an explanation underneath. Used all over the
/// settings page so nothing needs a manual to understand.
struct SettingRow<Control: View>: View {
    var label: String
    var help: String?
    @ViewBuilder var control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(label).font(.system(size: 13))
                Spacer(minLength: 12)
                control
            }
            if let help {
                Text(help)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Switches, not checkboxes: these settings take effect the moment
        // they are flipped, and a switch is what macOS uses to say that.
        .toggleStyle(.switch)
    }
}

// ---------------------------------------------------------------- Bits

struct Dot: View {
    var color: Color
    var text: String
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }
}

struct Pill: View {
    var text: String
    var color: Color = .secondary
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

/// Draws a key the way it is printed on the keyboard.
struct KeyCap: View {
    var text: String
    var size: CGFloat = 12

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .medium, design: .rounded))
            .padding(.horizontal, size * 0.55)
            .padding(.vertical, size * 0.25)
            .background(
                RoundedRectangle(cornerRadius: size * 0.4)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.12), radius: 0.5, y: 0.5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.4)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            )
    }
}

// ---------------------------------------------------------------- Notice

enum NoticeKind { case info, success, warning, error }

struct Notice: Identifiable, Equatable {
    let id = UUID()
    var kind: NoticeKind
    var text: String

    static func == (a: Notice, b: Notice) -> Bool { a.id == b.id }
}

struct NoticeBar: View {
    var notice: Notice

    private var color: Color {
        switch notice.kind {
        case .info:    return .secondary
        case .success: return accent
        case .warning: return .orange
        case .error:   return .red
        }
    }

    private var symbol: String {
        switch notice.kind {
        case .info:    return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error:   return "xmark.octagon.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(notice.text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.35), lineWidth: 1))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// ---------------------------------------------------------------- Helpers

extension Double {
    /// Money as OpenRouter reports it: fractions of a cent are normal here,
    /// so a plain currency formatter would round everything to $0.00.
    var asCost: String {
        if self == 0 { return "$0" }
        if self < 0.01 { return String(format: "$%.4f", self) }
        return String(format: "$%.2f", self)
    }
}

extension TimeInterval {
    var asDuration: String {
        let total = Int(rounded())
        return total >= 60
            ? String(format: "%d:%02d min", total / 60, total % 60)
            : "\(total) s"
    }
}
