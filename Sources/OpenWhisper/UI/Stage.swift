import AppKit
import SwiftUI

// What floats above all other windows: the bar, and the card above it.
//
// Two windows, with one job each. The stage is large, transparent and only
// for the eyes: every click passes through it, whatever is animated there.
// The touch panel is invisible and lies exactly over the parts that can be
// clicked. So the drawing may be as generous as it likes, with shadows and
// light, without ever stealing a click from the app below.

/// A part of the bar that can be clicked.
struct TouchZone: Equatable {
    enum Action: String { case toggle, stop, cancel, retry, fix, dismiss, none }
    var action: Action
    var label: String
    /// In the coordinates of the stage, from the top left.
    var frame: CGRect
}

private struct ZonesKey: PreferenceKey {
    static let defaultValue: [TouchZone] = []
    static func reduce(value: inout [TouchZone], nextValue: () -> [TouchZone]) { value += nextValue() }
}

extension View {
    func touch(_ action: TouchZone.Action, _ label: String, grow: CGFloat = 0) -> some View {
        background(GeometryReader { box in
            Color.clear.preference(key: ZonesKey.self, value: [
                TouchZone(action: action, label: label,
                          frame: box.frame(in: .named("stage")).insetBy(dx: -grow, dy: -grow)),
            ])
        })
    }
}

@MainActor
final class StageModel: ObservableObject {
    static let shared = StageModel()
    @Published var hovered: TouchZone.Action?
    @Published var isAwake = false          // the pointer is on the idle bar
    /// Loudness for the screenshots. Nil: the microphone.
    var fixedLevel: Double?
}

@MainActor
final class Stage {
    static let shared = Stage()

    static let size = CGSize(width: 680, height: 440)

    private var panel: NSPanel?
    private var touch: TouchPanel?
    private var zones: [TouchZone] = []
    private var hiding: DispatchWorkItem?
    private var sleeping: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    func install() {
        guard panel == nil else { return }
        let panel = Self.makePanel()
        panel.ignoresMouseEvents = true
        let content = NSHostingView(rootView: StageView { [weak self] in self?.use($0) }
            .environmentObject(Dictation.shared)
            .environmentObject(Preferences.shared)
            .environmentObject(StageModel.shared))
        content.sizingOptions = []
        panel.contentView = content
        panel.setContentSize(Self.size)
        self.panel = panel
        touch = TouchPanel(perform: { [weak self] in self?.perform($0) }, hover: { [weak self] in self?.hover($0) })

        // The bar belongs to the screen people are working on.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.moveToCurrentScreen() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.moveToCurrentScreen() }
            })
        moveToCurrentScreen()
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Self.warmUp() }
    }

    /// Draws the card once where nobody sees it. Whatever macOS prepares for
    /// the very first drawing is then ready when the key goes down.
    private static func warmUp() {
        guard !Dictation.shared.phase.isBusy else { return }
        let view = NSHostingView(rootView: VStack {
            LiveCard(phase: .listening(handsFree: true), link: .live, startedAt: Date())
            WaveBars(source: .voice, count: 9, barWidth: 3.4, gap: 3, height: 34)
        }
        .environmentObject(Preferences.shared)
        .environmentObject(StageModel.shared)
        .environment(\.colorScheme, .dark))
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        if let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: picture) }
    }

    static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .init(origin: .zero, size: Self.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Above every window, but below the Dock: when it comes out of its
        // hiding place, its icons are the ones to be clicked.
        panel.level = level(1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.animationBehavior = .none
        return panel
    }

    fileprivate static func level(_ offset: Int) -> NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 3 + offset)
    }

    func moveToCurrentScreen() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        // Just above the Dock, or at the edge when there is none.
        let area = screen.visibleFrame
        let origin = CGPoint(x: (area.midX - Self.size.width / 2).rounded(), y: area.minY)
        guard panel.frame.origin != origin else { return }
        panel.setFrameOrigin(origin)
        placeTouch()
    }

    // ------------------------------------------------------------ clicks

    private func use(_ zones: [TouchZone]) {
        guard zones != self.zones else { return }
        self.zones = zones
        placeTouch()
    }

    private func placeTouch() {
        guard let panel, let touch else { return }
        guard let first = zones.first else {
            touch.orderOut(nil)
            hover(nil)
            return
        }
        let union = zones.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        // From SwiftUI's top left to AppKit's bottom left.
        touch.setFrame(CGRect(x: panel.frame.minX + union.minX, y: panel.frame.maxY - union.maxY,
                              width: union.width, height: union.height), display: false)
        touch.use(zones.map { zone in
            var zone = zone
            zone.frame = CGRect(x: zone.frame.minX - union.minX, y: union.maxY - zone.frame.maxY,
                                width: zone.frame.width, height: zone.frame.height)
            return zone
        })
        touch.orderFrontRegardless()
    }

    private func perform(_ action: TouchZone.Action) {
        let dictation = Dictation.shared
        switch action {
        case .toggle, .stop: dictation.toggle()
        case .cancel: dictation.cancel()
        case .retry: dictation.retry()
        case .dismiss: dictation.dismiss()
        case .fix: fix()
        case .none: break
        }
    }

    private func fix() {
        guard case .failed(let failure) = Dictation.shared.phase else { return }
        Dictation.shared.dismiss()
        switch failure {
        case .notSetUp: MainWindow.shared.startSetup(at: .connection)
        case .microphoneNotAllowed, .microphoneAsked: Permissions.openMicrophoneSettings()
        case .noMicrophone, .microphoneFailed, .microphoneMuted: Permissions.openSoundSettings()
        case .keyRefused, .relayMissing, .offline, .gemini, .quota, .server, .noText: MainWindow.shared.open(.connection)
        case .nothingHeard, .tooShort: break
        }
    }

    private func hover(_ action: TouchZone.Action?) {
        let model = StageModel.shared
        let wasInside = model.hovered != nil
        if model.hovered != action { model.hovered = action }
        // Only a pointer that was really there can leave.
        if action != nil || wasInside { Dictation.shared.holdMessage(action != nil) }
        sleeping?.cancel()
        if action != nil {
            if !model.isAwake { model.isAwake = true }
        } else if model.isAwake {
            // A moment of patience: the pointer often just slips off.
            let work = DispatchWorkItem { model.isAwake = false }
            sleeping = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
        }
    }
}

// ---------------------------------------------------------------- Touch

private final class TouchPanel: NSPanel {
    private let area: TouchArea

    init(perform: @escaping (TouchZone.Action) -> Void, hover: @escaping (TouchZone.Action?) -> Void) {
        area = TouchArea(perform: perform, hover: hover)
        super.init(contentRect: .init(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = NSColor(white: 0, alpha: 0.004)
        hasShadow = false
        level = Stage.level(2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Said explicitly, a transparent window receives clicks everywhere.
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        contentView = area
    }

    override var canBecomeKey: Bool { false }
    func use(_ zones: [TouchZone]) { area.zones = zones }
}

private final class TouchArea: NSView {
    private let perform: (TouchZone.Action) -> Void
    private let hover: (TouchZone.Action?) -> Void
    private var pressed: TouchZone.Action?

    var zones: [TouchZone] = [] {
        didSet {
            guard zones != oldValue else { return }
            setAccessibilityChildren(zones.filter { $0.action != .none }.map(element))
            // The bar may have changed under a pointer that did not move.
            if let window, window.isVisible {
                let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                hover(bounds.contains(point) ? zone(at: point) ?? TouchZone.Action.none : nil)
            }
        }
    }

    init(perform: @escaping (TouchZone.Action) -> Void, hover: @escaping (TouchZone.Action?) -> Void) {
        self.perform = perform
        self.hover = hover
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel("OpenWhisper")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
                                       owner: self))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func zone(at point: CGPoint) -> TouchZone.Action? {
        // The small ones lie on top of the large ones.
        zones.filter { $0.frame.contains(point) }.min { $0.frame.width < $1.frame.width }?.action
    }

    private func zone(for event: NSEvent) -> TouchZone.Action? { zone(at: convert(event.locationInWindow, from: nil)) }

    override func mouseEntered(with event: NSEvent) { hover(zone(for: event) ?? TouchZone.Action.none) }
    override func mouseMoved(with event: NSEvent) { hover(zone(for: event) ?? TouchZone.Action.none) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    override func mouseDown(with event: NSEvent) { pressed = zone(for: event) }
    override func mouseUp(with event: NSEvent) {
        if let pressed, pressed == zone(for: event) { perform(pressed) }
        pressed = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        MenuBar.shared.fill(menu)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    private func element(for zone: TouchZone) -> NSAccessibilityElement {
        let element = PressElement()
        element.press = { [perform] in perform(zone.action) }
        element.setAccessibilityRole(.button)
        element.setAccessibilityLabel(zone.label)
        element.setAccessibilityParent(self)
        element.setAccessibilityFrameInParentSpace(zone.frame)
        return element
    }
}

private final class PressElement: NSAccessibilityElement {
    var press: (() -> Void)?
    override func accessibilityPerformPress() -> Bool { press?(); return true }
}

// ---------------------------------------------------------------- View

struct StageView: View {
    var onZones: ([TouchZone]) -> Void = { _ in }

    @EnvironmentObject var dictation: Dictation
    @EnvironmentObject var preferences: Preferences
    @Environment(\.wantsCalm) private var isCalm

    var body: some View {
        VStack(spacing: 11) {
            Spacer(minLength: 0)
            if showsCard {
                LiveCard(phase: dictation.phase, link: dictation.link, startedAt: dictation.startedAt)
                    .transition(isCalm ? .opacity : .asymmetric(
                        insertion: .blurIn(scale: 0.72, offset: 34, blur: 10, anchor: .bottom),
                        removal: .blurIn(scale: 0.42, offset: 46, blur: 12, anchor: .bottom)))
            }
            Bar()
        }
        .padding(.bottom, 9)
        .frame(width: Stage.size.width, height: Stage.size.height, alignment: .bottom)
        .animation(isCalm ? Motion.still : Motion.morph, value: showsCard)
        .coordinateSpace(name: "stage")
        .environment(\.isCalm, isCalm)
        .environment(\.colorScheme, .dark)
        .onPreferenceChange(ZonesKey.self) { zones in
            MainActor.assumeIsolated { onZones(zones) }
        }
    }

    private var showsCard: Bool {
        switch dictation.phase {
        case .idle: return false
        case .failed(let failure): return !failure.isHint
        case .done(let receipt): return preferences.showCard || receipt.result == .copied
        case .listening, .finishing: return preferences.showCard
        }
    }
}
