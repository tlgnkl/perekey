// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import OSLog

/// Where the caret hint goes. Pure geometry in AppKit screen coordinates
/// (origin bottom-left), so the flip and clamp rules are unit-testable.
public enum HintPlacement {
    /// Gap between the caret and the hint.
    public static let gap: CGFloat = 6
    /// Margin kept to the edge of the visible frame.
    public static let margin: CGFloat = 8

    /// Which rule decided a placement, for the log.
    public enum Rule: String, Sendable {
        /// Next to the trusted caret, on the preferred side.
        case caret
        /// Next to the field, the caret being unknown or not trusted.
        case field
        /// On the other side of the caret or the field, for want of room.
        case flipped
        /// Neither side fits within the margin: past the margin.
        case fallback
    }

    /// The side of the line tried first.
    public enum Side: Sendable {
        case above, below
    }

    public struct Placement: Equatable, Sendable {
        public var origin: CGPoint
        public var rule: Rule
    }

    /// Caret rectangles may lie up to this far outside the field and still count.
    public static let fieldTolerance: CGFloat = 2

    /// The tallest field, as a share of the visible frame, whose edge still says
    /// where the user types. At the edge of a taller one the hint would be as
    /// far from the text as in a corner of the screen.
    public static let fieldShare: CGFloat = 0.5

    /// For the dictation HUD, which must show somewhere: just below the caret,
    /// flipped above when it would leave the visible frame at the bottom, and
    /// clamped to the frame when it is too tall for either side.
    public static func origin(size: CGSize, caret: CGRect, visible: CGRect) -> CGPoint {
        if let placement = place(size: size, anchor: CaretAnchor(caret: caret, field: nil), visible: visible,
                                 prefer: .below) { return placement.origin }
        let below = caret.minY - gap - size.height
        let y = below < visible.minY + margin ? caret.maxY + gap : below
        return clamp(CGPoint(x: caret.minX - 10, y: y), size: size, visible: visible)
    }

    /// The point that says which screen the hint belongs on: a caret `place`
    /// does not trust must not send it to another one.
    public static func screenPoint(of anchor: CaretAnchor) -> CGPoint? {
        (trustedCaret(of: anchor) ?? anchor.field).map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    /// The caret, if it lies in the field or there is no field to check it by.
    private static func trustedCaret(of anchor: CaretAnchor) -> CGRect? {
        guard let caret = anchor.caret, let field = anchor.field else { return anchor.caret }
        return field.insetBy(dx: -fieldTolerance, dy: -fieldTolerance).contains(caret) ? caret : nil
    }

    /// Where a hint of `size` goes for `anchor`, or nil when it has no place
    /// that is both near the text and off it: then there is no hint.
    ///
    /// Above the line by default: the text the user is about to type goes to
    /// the right and down, so a hint below would be in its way.
    ///
    /// An app may report a caret that is wrong (shifted a line, or outside the
    /// window), so a caret not inside the field frame (give or take
    /// `fieldTolerance`) is not trusted; the hint then anchors to the field, as
    /// it does when the app reports no caret at all. A caret without a field
    /// frame is trusted.
    ///
    /// The bubble never covers the keep-clear rect: the trusted caret's line,
    /// or the whole field when the caret is not trusted. The order is: the
    /// preferred side, then the other, both within the margin; then, past the
    /// margin but inside the visible frame, the side with more room first.
    public static func place(size: CGSize, anchor: CaretAnchor, visible: CGRect, prefer: Side = .above) -> Placement? {
        let caret = trustedCaret(of: anchor)
        guard let keepClear = caret ?? anchor.field else { return nil }
        if caret == nil {
            // A made-up frame (empty, or off this screen) says nothing either.
            guard keepClear.width > 1, keepClear.height > 1, keepClear.intersects(visible),
                  keepClear.height <= visible.height * fieldShare else { return nil }
        }
        var x = keepClear.minX
        if let caret {
            x = caret.minX - 10
        } else if let reported = anchor.caret, reported.minX >= keepClear.minX, reported.minX <= keepClear.maxX {
            x = reported.minX - 10
        }
        x = clamp(CGPoint(x: x, y: visible.minY), size: size, visible: visible).x
        let below = keepClear.minY - gap - size.height
        let above = keepClear.maxY + gap

        func clear(_ y: CGFloat, margin: CGFloat) -> Bool {
            y >= visible.minY + margin && y <= visible.maxY - size.height - margin
                && !CGRect(x: x, y: y, width: size.width, height: size.height).intersects(keepClear)
        }

        let (first, second) = prefer == .above ? (above, below) : (below, above)
        if clear(first, margin: margin) {
            return Placement(origin: CGPoint(x: x, y: first), rule: caret == nil ? .field : .caret)
        }
        if clear(second, margin: margin) { return Placement(origin: CGPoint(x: x, y: second), rule: .flipped) }
        // Past the margin: the side with more room first.
        let belowRoom = keepClear.minY - visible.minY
        let aboveRoom = visible.maxY - keepClear.maxY
        let sides = belowRoom >= aboveRoom ? [below, above] : [above, below]
        for y in sides where clear(y, margin: 0) {
            return Placement(origin: CGPoint(x: x, y: y), rule: .fallback)
        }
        return nil
    }

    /// One debug line per hint. Numbers and the app only, never text. No
    /// `placement`: the hint did not show.
    public static func log(bundleID: String?, anchor: CaretAnchor?, visible: CGRect?, placement: Placement?) {
        let app = bundleID ?? "?"
        func rect(_ r: CGRect?) -> String {
            guard let r else { return "none" }
            return "\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))"
        }
        let origin = placement?.origin ?? .zero
        let rule = placement?.rule.rawValue ?? "none, not shown"
        let caret = rect(anchor?.caret), field = rect(anchor?.field), frame = rect(visible)
        logger.debug("Hint in \(app, privacy: .public): caret \(caret, privacy: .public), field \(field, privacy: .public), visible \(frame, privacy: .public), rule \(rule, privacy: .public), origin \(Int(origin.x), privacy: .public),\(Int(origin.y), privacy: .public)")
    }

    private static let logger = Logger(subsystem: "app.perekey", category: "hint")

    /// Without a caret, for the dictation HUD: at the bottom, centred on the
    /// pointer's screen (`visible`), above the Dock.
    public static func bottomCenterOrigin(size: CGSize, visible: CGRect) -> CGPoint {
        clamp(CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 48), size: size, visible: visible)
    }

    public static func clamp(_ origin: CGPoint, size: CGSize, visible: CGRect, margin: CGFloat = margin) -> CGPoint {
        let maxX = max(visible.minX, visible.maxX - size.width - margin)
        let maxY = max(visible.minY, visible.maxY - size.height - margin)
        return CGPoint(
            x: min(max(origin.x, visible.minX + margin), maxX),
            y: min(max(origin.y, visible.minY + margin), maxY)
        )
    }
}
