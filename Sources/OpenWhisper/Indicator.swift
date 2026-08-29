import AppKit
import SwiftUI

// The small badge that appears while dictating.
//
// It must never take focus: the whole point is that the text lands in the
// app the user was already typing in. So it is a non-activating panel that
// ignores the mouse and simply floats above everything.

@MainActor
final class Indicator {
    static let shared = Indicator()

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    private init() {}

    func show() {
        guard Preferences.shared.showIndicator else { return }
        hideWork?.cancel()

        let panel = self.panel ?? makePanel()
        self.panel = panel
        place(panel)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func hide(after seconds: Double = 0) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let panel = self?.panel else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            } completionHandler: {
                panel.orderOut(nil)
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.appearance = NSAppearance(named: .aqua)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary,
                                    .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView:
            IndicatorView().environmentObject(Dictation.shared))
        return panel
    }

    /// Bottom centre of whichever screen the pointer is on, clear of the
    /// Dock. Top centre is offered for people who keep the Dock hidden and
    /// look at the menu bar instead.
    private func place(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }

        let size = panel.frame.size
        let x = frame.midX - size.width / 2
        let y = Preferences.shared.indicatorPosition == .bottom
            ? frame.minY + 28
            : frame.maxY - size.height - 12
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }
}

// ---------------------------------------------------------------- View

/// Reads the live controller and hands the values to the badge.
struct IndicatorView: View {
    @EnvironmentObject var dictation: Dictation

    var body: some View {
        IndicatorBadge(state: dictation.state, level: dictation.level, elapsed: dictation.elapsed)
    }
}

/// The badge itself, driven by plain values so it can also be drawn for the
/// documentation without a live recording.
struct IndicatorBadge: View {
    var state: DictationState
    var level: Float = 0
    var elapsed: TimeInterval = 0

    var body: some View {
        HStack(spacing: 11) {
            icon
            content
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(width: 260, height: 52)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.18), value: state)
    }

    @ViewBuilder
    private var icon: some View {
        switch state {
        case .recording:
            ZStack {
                Circle().fill(recordingRed.opacity(0.20)).frame(width: 26, height: 26)
                Circle().fill(recordingRed).frame(width: 10, height: 10)
            }
        case .transcribing, .polishing:
            ProgressView().controlSize(.small).frame(width: 26)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20)).foregroundStyle(accent).frame(width: 26)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18)).foregroundStyle(.orange).frame(width: 26)
        case .idle:
            Image(systemName: "mic").font(.system(size: 18)).frame(width: 26)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .recording:
            VStack(alignment: .leading, spacing: 5) {
                Meter(level: level)
                Text("Listening · \(Int(elapsed)) s")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        case .transcribing:
            Text("Transcribing…").font(.system(size: 13, weight: .medium))
        case .polishing:
            Text("Rewriting…").font(.system(size: 13, weight: .medium))
        case .done(let message):
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let message):
            Text(message)
                .font(.system(size: 11.5))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        case .idle:
            Text("Ready").font(.system(size: 13, weight: .medium))
        }
    }
}

/// Eleven bars driven by the live input level. Purely cosmetic, but it is
/// the only way to tell "the microphone hears me" from "the microphone is
/// muted" without saying a word twice.
private struct Meter: View {
    var level: Float

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<11, id: \.self) { index in
                Capsule()
                    .fill(recordingRed.opacity(height(index) > 3 ? 0.95 : 0.30))
                    .frame(width: 3, height: height(index))
            }
        }
        .frame(height: 18, alignment: .center)
        .animation(.linear(duration: 0.08), value: level)
    }

    /// Middle bars react more than the outer ones, which reads as a voice
    /// rather than a progress bar.
    private func height(_ index: Int) -> CGFloat {
        let centred = 1 - abs(Double(index) - 5) / 6.5
        let value = Double(level) * (0.45 + centred)
        return max(3, min(18, CGFloat(value * 20)))
    }
}
