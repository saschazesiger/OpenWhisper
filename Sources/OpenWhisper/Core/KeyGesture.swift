import Foundation

// What the push-to-talk key means, separated from the keyboard itself.
//
//   hold, speak, let go           one dictation
//   tap twice                     hands-free, until the next tap
//   Escape                        throw it away
//   key + another key             it was a shortcut, not a dictation
//
// Time is passed in, so all of it can be tested without waiting.

struct KeyGesture {
    enum Action: Equatable {
        case none
        /// Open the microphone.
        case start
        /// Keep going without the key.
        case lock
        /// Done speaking, insert the text.
        case finish
        /// Short tap. Wait `doubleTap` seconds, then call `expire`.
        case wait
        /// A single tap, too short to be speech.
        case tooShort
        /// It was a shortcut. Close quietly.
        case discard
        /// Cancelled on purpose.
        case cancel
    }

    private enum State: Equatable {
        case idle
        case holding(since: TimeInterval)
        case tapped(at: TimeInterval)
        case locked
        case ending                       // key is still down after finishing
    }

    /// Shorter than this is a tap, not a word.
    static let tap: TimeInterval = 0.28
    static let doubleTap: TimeInterval = 0.32
    /// After this long, another key no longer means "shortcut".
    static let shortcutWindow: TimeInterval = 1.0

    private var state: State = .idle

    var isActive: Bool { state != .idle && state != .ending }

    mutating func down(at now: TimeInterval) -> Action {
        switch state {
        case .idle:
            state = .holding(since: now)
            return .start
        case .tapped:
            state = .locked
            return .lock
        case .locked:
            state = .ending
            return .finish
        case .holding, .ending:
            return .none
        }
    }

    mutating func up(at now: TimeInterval) -> Action {
        switch state {
        case .holding(let since):
            if now - since < Self.tap {
                state = .tapped(at: now)
                return .wait
            }
            state = .idle
            return .finish
        case .ending:
            state = .idle
            return .none
        case .idle, .tapped, .locked:
            return .none
        }
    }

    /// No second tap came.
    mutating func expire(at now: TimeInterval) -> Action {
        guard case .tapped(let at) = state, now - at >= Self.doubleTap * 0.9 else { return .none }
        state = .idle
        return .tooShort
    }

    mutating func otherKey(at now: TimeInterval) -> Action {
        switch state {
        case .holding(let since) where now - since < Self.shortcutWindow:
            state = .ending
            return .discard
        case .tapped:
            state = .idle
            return .discard
        default:
            return .none
        }
    }

    mutating func escape() -> Action {
        switch state {
        case .holding:         state = .ending; return .cancel
        case .tapped, .locked: state = .idle; return .cancel
        case .idle, .ending:   return .none
        }
    }

    /// Hands-free started with the mouse. The key can still end it.
    mutating func lockFromOutside() { state = .locked }

    /// The dictation ended for another reason: a click, the time limit, an
    /// error. `keyDown` keeps a held key from starting the next one.
    mutating func reset(keyDown: Bool) { state = keyDown ? .ending : .idle }
}
