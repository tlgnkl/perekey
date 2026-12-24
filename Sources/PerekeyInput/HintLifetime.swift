// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics

/// When the caret hint goes away by itself: `idle` seconds after it came. The
/// pointer over it stops the clock, for `hoverLimit` seconds at most, so a
/// pointer left on the hint never keeps it for good. What the user does
/// elsewhere (a key, a click, a scroll, another app) closes the hint at once;
/// that is the controller's part. Pure state on a clock the caller passes in
/// (seconds, any epoch).
public struct HintLifetime: Equatable, Sendable {
    public static let idle: Double = 3
    /// How much longer the pointer can keep the hint, all visits together.
    public static let hoverLimit: Double = 10

    private let idleSeconds: Double
    private var deadline: Double
    /// When the pointer arrived; nil while it is away.
    private var hoverStart: Double?
    private var hoverLeft = HintLifetime.hoverLimit

    public init(idle: Double = HintLifetime.idle, now: Double) {
        idleSeconds = idle
        deadline = now + idle
    }

    /// A new hint replaced the old one: count from scratch. The pointer stays
    /// where it is, so a hovered hint stays hovered.
    public mutating func restart(at now: Double) {
        deadline = now + idleSeconds
        hoverLeft = Self.hoverLimit
        if hoverStart != nil { hoverStart = now }
    }

    /// Keeps the hint at least `seconds` from now: there is more to read. The
    /// pointer gets its whole limit back.
    public mutating func hold(for seconds: Double, at now: Double) {
        settleHover(at: now)
        deadline = max(deadline, now + seconds)
        hoverLeft = Self.hoverLimit
        if hoverStart != nil { hoverStart = now }
    }

    public mutating func setHovering(_ hovering: Bool, at now: Double) {
        if hovering, hoverStart == nil {
            hoverStart = now
        } else if !hovering, hoverStart != nil {
            settleHover(at: now)
            hoverStart = nil
        }
    }

    public func isExpired(at now: Double) -> Bool {
        now >= deadline + hovered(at: now)
    }

    /// The time the pointer has won since it arrived.
    private func hovered(at now: Double) -> Double {
        guard let hoverStart else { return 0 }
        return min(max(0, now - hoverStart), hoverLeft)
    }

    private mutating func settleHover(at now: Double) {
        let won = hovered(at: now)
        deadline += won
        hoverLeft -= won
    }
}

/// When a hint comes up: once the user stops typing for `quiet` seconds. In
/// fast typing a hint would only flash over the text, and its Undo is dead
/// after the next key anyway. Pure state, on the clock of `HintLifetime`.
public struct HintPause: Equatable, Sendable {
    public static let quiet: Double = 0.3
    /// How long a hint that outlives a key waits for its pause.
    public static let patience: Double = 10

    /// When to show the hint, if nothing is typed until then.
    public private(set) var showAt: Double
    private let giveUpAt: Double
    private let survivesKeys: Bool

    /// What waits: a key drops an ordinary hint and only puts off the others.
    public enum Notice: Sendable {
        /// Says something about the text as it stands: stale after a key.
        case ordinary
        /// The learning question, which comes while the user types on.
        case question
        /// «Remembered “word” · Forget»: the only word about a silent learning.
        case learned
    }

    public init(for notice: Notice, now: Double) {
        self.init(survivesKeys: notice != .ordinary, now: now)
    }

    /// `survivesKeys`: a key puts the hint off instead of dropping it.
    public init(survivesKeys: Bool, now: Double) {
        self.survivesKeys = survivesKeys
        showAt = now + Self.quiet
        giveUpAt = now + Self.patience
    }

    /// A key was pressed. Returns whether the hint still waits.
    public mutating func typed(at now: Double) -> Bool {
        guard survivesKeys, now < giveUpAt else { return false }
        showAt = now + Self.quiet
        return true
    }
}

/// Tells a scroll from the touch of two resting fingers.
public struct HintScroll: Equatable, Sendable {
    /// Points the text must move before the hint counts as out of place.
    public static let threshold: CGFloat = 8
    /// A mouse wheel reports lines, not points.
    public static let lineHeight: CGFloat = 16

    private var travelled: CGFloat = 0

    public init() {}

    /// Returns whether the text has moved away from the hint.
    /// `precise`: the deltas are points (a trackpad), not lines (a wheel).
    public mutating func moved(dx: CGFloat, dy: CGFloat, precise: Bool) -> Bool {
        travelled += (abs(dx) + abs(dy)) * (precise ? 1 : Self.lineHeight)
        return travelled > Self.threshold
    }
}

/// Whether the pointer is on the hint for the user. The pointer counts only
/// after it moved since the hint appeared: macOS hides it while the user types,
/// and a hint that comes up under a pointer left by the caret would otherwise
/// stay until the mouse moves.
public struct HintHover: Equatable, Sendable {
    /// How far the pointer must move to show it went somewhere.
    public static let threshold: CGFloat = 2

    private let start: CGPoint
    private var moved = false

    public init(pointer: CGPoint) {
        start = pointer
    }

    /// `pointer` and `bubble` in the same screen coordinates.
    public mutating func isHovering(pointer: CGPoint, bubble: CGRect) -> Bool {
        if !moved, hypot(pointer.x - start.x, pointer.y - start.y) > Self.threshold { moved = true }
        return moved && bubble.contains(pointer)
    }
}
