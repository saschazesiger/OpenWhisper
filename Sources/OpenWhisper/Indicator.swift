import AppKit
import QuartzCore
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

        guard !panel.isVisible else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            return
        }

        // Rises into place rather than appearing. Two tenths of a second is
        // long enough to read as movement and short enough that the badge is
        // already there when the first word is spoken.
        let resting = panel.frame.origin
        panel.alphaValue = 0
        panel.setFrameOrigin(NSPoint(x: resting.x, y: resting.y - 8))
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(resting)
        }
    }

    func hide(after seconds: Double = 0) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let panel = self?.panel else { return }
            let resting = panel.frame.origin
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
                panel.animator().setFrameOrigin(NSPoint(x: resting.x, y: resting.y - 6))
            } completionHandler: {
                panel.orderOut(nil)
                panel.setFrameOrigin(resting)
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func makePanel() -> NSPanel {
        // Roomy on purpose. The pill is 28 points tall, but its shadow
        // reaches roughly 18 points below it and a window cannot draw past
        // its own edge — in a frame that only just fits the pill, the shadow
        // is sliced off along the bottom. The extra space is transparent and
        // ignores the mouse, so it costs nothing.
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 76),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        // The badge is a dark overlay on someone's desktop rather than part
        // of the app's own light interface, so it brings its own appearance.
        // It also makes the system-drawn spinner come out white.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // The window is mostly empty space around a small pill; a window
        // shadow would be drawn from a stale alpha mask and leave ghosts
        // behind as the pill changes size. SwiftUI draws the shadow instead.
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary,
                                    .stationary, .ignoresCycle]
        let hosting = NSHostingView(rootView:
            IndicatorView().environmentObject(Dictation.shared))
        hosting.layer?.masksToBounds = false
        panel.contentView = hosting
        return panel
    }

    /// Bottom centre of whichever screen the pointer is on, clear of the
    /// Dock. Top centre is offered for people who keep the Dock hidden and
    /// look at the menu bar instead.
    ///
    /// Positioned by where the pill should appear rather than by the window
    /// edges: the window is mostly empty margin for the shadow, and how much
    /// margin there is should not move the badge.
    private func place(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }

        let size = panel.frame.size
        let x = frame.midX - size.width / 2
        let centre = Preferences.shared.indicatorPosition == .bottom
            ? frame.minY + 50
            : frame.maxY - 34
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: (centre - size.height / 2).rounded()))
    }
}

// ---------------------------------------------------------------- View

/// Reads the live controller and hands the values to the badge.
struct IndicatorView: View {
    @EnvironmentObject var dictation: Dictation

    var body: some View {
        IndicatorBadge(state: dictation.state, level: dictation.level, elapsed: dictation.elapsed)
            // The panel is wider than the pill so the widest state fits; the
            // pill sits in the middle of it.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The badge itself, driven by plain values so it can also be drawn for the
/// documentation without a live recording.
///
/// Deliberately tiny. It appears over whatever the user is actually doing,
/// so it says the one thing they need — the microphone is open, the text is
/// on its way — and nothing else. The word count and the errors have a
/// window and a menu to live in.
struct IndicatorBadge: View {
    var state: DictationState
    var level: Float = 0
    var elapsed: TimeInterval = 0

    var body: some View {
        content
            .padding(.horizontal, state.isRecording ? 12 : 11)
            // A minimum width so the short states still read as a pill
            // rather than a button.
            .frame(minWidth: 46, minHeight: 28, maxHeight: 28)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule(style: .continuous).fill(Color.black.opacity(0.17)))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
            )
            // Two shadows rather than one: a tight, darker contact shadow
            // that keeps the edge crisp, and a wide soft one underneath for
            // the sense of height. A single large blur reads as a grey
            // smudge with a visible rim.
            .shadow(color: .black.opacity(0.20), radius: 3, y: 1)
            .shadow(color: .black.opacity(0.22), radius: 12, y: 6)
            .animation(.spring(response: 0.3, dampingFraction: 0.82), value: state)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .recording:
            Meter(level: level)
        case .transcribing, .polishing:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.72)
                .frame(width: 16, height: 16)
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(height: 16)
        case .failed(let message):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
            }
            .frame(maxWidth: 240)
        case .idle:
            Image(systemName: "mic.fill")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.8))
                .frame(height: 16)
        }
    }
}

/// Seven bars driven by the live input level — the only thing in the badge
/// while recording. Cosmetic, but it is the difference between "the
/// microphone hears me" and "the microphone is muted", without saying a word
/// twice to find out.
private struct Meter: View {
    var level: Float

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<7, id: \.self) { index in
                Capsule()
                    .fill(Color.white.opacity(0.45 + 0.5 * Double(min(1, level))))
                    .frame(width: 2.5, height: height(index))
            }
        }
        .frame(height: 16, alignment: .center)
        .animation(.easeOut(duration: 0.09), value: level)
    }

    /// The middle bars react more than the outer ones, which reads as a
    /// voice rather than a progress bar. Everything grows from a 3-point
    /// resting height, so quiet speech moves the bars a little instead of
    /// having to clear a threshold before anything happens at all.
    private func height(_ index: Int) -> CGFloat {
        let centred = 1 - abs(Double(index) - 3) / 4.2
        let value = Double(min(1, max(0, level))) * (0.45 + 0.55 * centred)
        return 3 + CGFloat(value * 13)
    }
}
