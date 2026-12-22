// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing
@testable import PerekeyInput

@Suite struct HintPlacementTests {
    let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let size = CGSize(width: 200, height: 30)

    // MARK: - The dictation HUD: below the caret, always somewhere

    @Test func belowTheCaret() {
        let caret = CGRect(x: 300, y: 400, width: 0, height: 16)
        let origin = HintPlacement.origin(size: size, caret: caret, visible: visible)
        #expect(origin.y == 400 - HintPlacement.gap - 30)
        #expect(origin.x == 290)
    }

    @Test func flipsAboveNearTheBottom() {
        let caret = CGRect(x: 300, y: 20, width: 0, height: 16)
        let origin = HintPlacement.origin(size: size, caret: caret, visible: visible)
        #expect(origin.y == 36 + HintPlacement.gap)
    }

    @Test func clampsToTheRightAndLeftEdges() {
        let right = HintPlacement.origin(size: size, caret: CGRect(x: 990, y: 400, width: 0, height: 16), visible: visible)
        #expect(right.x == 1000 - 200 - HintPlacement.margin)
        let left = HintPlacement.origin(size: size, caret: CGRect(x: 2, y: 400, width: 0, height: 16), visible: visible)
        #expect(left.x == HintPlacement.margin)
    }

    @Test func staysBelowNearTheTop() {
        // Room below the caret: no flip, and the hint stays inside the frame.
        let origin = HintPlacement.origin(size: size, caret: CGRect(x: 300, y: 790, width: 0, height: 16), visible: visible)
        #expect(origin.y == 790 - HintPlacement.gap - 30)
    }

    @Test func tallHintIsClampedInside() {
        // Neither below nor above fits a hint this tall: clamp to the top edge.
        let tall = CGSize(width: 200, height: 780)
        let origin = HintPlacement.origin(size: tall, caret: CGRect(x: 300, y: 400, width: 0, height: 16), visible: visible)
        #expect(origin.y == max(0, 800 - 780 - HintPlacement.margin))
    }

    @Test func convertsAXCoordinates() {
        let rect = CaretLocator.appKitRect(fromAX: CGRect(x: 10, y: 100, width: 2, height: 20), primaryHeight: 900)
        #expect(rect == CGRect(x: 10, y: 780, width: 2, height: 20))
    }

    @Test func oneLineFrameIsACaretAtItsLeftEdge() {
        // xterm.js keeps its input textarea on the cursor cell.
        let caret = CaretLocator.caret(fromLineFrame: CGRect(x: 120, y: 700, width: 8, height: 17))
        #expect(caret == CGRect(x: 120, y: 700, width: 0, height: 17))
        let limit = CaretLocator.caret(fromLineFrame: CGRect(x: 0, y: 0, width: 300, height: CaretLocator.maxLineHeight))
        #expect(limit?.height == CaretLocator.maxLineHeight)
    }

    @Test func tallOrEmptyFrameIsNoCaret() {
        #expect(CaretLocator.caret(fromLineFrame: CGRect(x: 0, y: 0, width: 600, height: 400)) == nil)
        #expect(CaretLocator.caret(fromLineFrame: CGRect(x: 0, y: 0, width: 8, height: 0)) == nil)
        #expect(CaretLocator.caret(fromLineFrame: CGRect(x: CGFloat.nan, y: 0, width: 8, height: 17)) == nil)
    }

    @Test func withoutACaretTheHUDSitsAtTheBottomCentre() {
        let origin = HintPlacement.bottomCenterOrigin(size: size, visible: visible)
        #expect(origin.x == 400)
        #expect(origin.y == 48)
        // A second screen: the centre of its own visible frame.
        let second = CGRect(x: 1000, y: -200, width: 1600, height: 900)
        let other = HintPlacement.bottomCenterOrigin(size: size, visible: second)
        #expect(other.x == 1700 && other.y == -152)
    }

    // MARK: - The hint: above the line, or not at all

    private func overlaps(_ origin: CGPoint, _ rect: CGRect) -> Bool {
        CGRect(origin: origin, size: size).intersects(rect)
    }

    private func place(caret: CGRect?, field: CGRect?, visible: CGRect? = nil) -> HintPlacement.Placement? {
        HintPlacement.place(size: size, anchor: CaretAnchor(caret: caret, field: field), visible: visible ?? self.visible)
    }

    @Test func theHintSitsAboveTheLine() throws {
        let caret = CGRect(x: 300, y: 400, width: 0, height: 16)
        let placement = try #require(place(caret: caret, field: CGRect(x: 100, y: 100, width: 600, height: 600)))
        #expect(placement.origin == CGPoint(x: 290, y: 416 + HintPlacement.gap))
        #expect(placement.rule == .caret)
    }

    @Test func theHintGoesBelowTheTopLineOfTheScreen() throws {
        let caret = CGRect(x: 300, y: 780, width: 0, height: 16)
        let placement = try #require(place(caret: caret, field: nil))
        #expect(placement.origin.y == 780 - HintPlacement.gap - size.height)
        #expect(placement.rule == .flipped)
    }

    @Test func caretOutsideTheFieldAnchorsToTheField() throws {
        // The app reports the caret a line too high.
        let field = CGRect(x: 100, y: 120, width: 600, height: 40)
        let placement = try #require(place(caret: CGRect(x: 300, y: 170, width: 0, height: 16), field: field))
        #expect(placement.rule == .field)
        #expect(placement.origin == CGPoint(x: 290, y: field.maxY + HintPlacement.gap))
        #expect(!overlaps(placement.origin, field))
    }

    @Test func caretOutsideTheFieldSpanTakesTheFieldEdge() throws {
        let field = CGRect(x: 100, y: 400, width: 200, height: 40)
        let placement = try #require(place(caret: CGRect(x: 900, y: 600, width: 0, height: 16), field: field))
        #expect(placement.origin.x == field.minX)
    }

    @Test func caretWithinTheToleranceIsTrusted() throws {
        let field = CGRect(x: 100, y: 400, width: 600, height: 40)
        let placement = try #require(place(caret: CGRect(x: 300, y: 399, width: 0, height: 16), field: field))
        #expect(placement.rule == .caret)
    }

    @Test func withoutACaretTheHintSitsAtTheEdgeOfTheField() throws {
        // A chat's message field, three lines high.
        let field = CGRect(x: 100, y: 10, width: 600, height: 60)
        let placement = try #require(place(caret: nil, field: field))
        #expect(placement.origin == CGPoint(x: 100, y: 70 + HintPlacement.gap))
        #expect(placement.rule == .field)
    }

    @Test func withoutACaretATallFieldGetsNoHint() {
        #expect(place(caret: nil, field: CGRect(x: 100, y: 100, width: 600, height: 500)) == nil)
    }

    @Test func aMadeUpFieldGetsNoHint() {
        // Empty, one point in the corner, beside the screen; a caret elsewhere does not help.
        for field in [CGRect.zero, CGRect(x: 0, y: 799, width: 1, height: 1), CGRect(x: 1200, y: 300, width: 300, height: 40)] {
            #expect(place(caret: nil, field: field) == nil)
            #expect(place(caret: CGRect(x: 300, y: 400, width: 0, height: 16), field: field) == nil)
        }
    }

    @Test func aWrongCaretDoesNotPickTheScreen() {
        let field = CGRect(x: 1200, y: 300, width: 300, height: 40)
        let wrong = CaretAnchor(caret: CGRect(x: 0, y: 0, width: 0, height: 16), field: field)
        #expect(HintPlacement.screenPoint(of: wrong) == CGPoint(x: 1350, y: 320))
        let right = CaretAnchor(caret: CGRect(x: 1210, y: 310, width: 0, height: 16), field: field)
        #expect(HintPlacement.screenPoint(of: right) == CGPoint(x: 1210, y: 318))
    }

    @Test func nothingKnownIsNoHint() {
        #expect(place(caret: nil, field: nil) == nil)
    }

    @Test func noRoomBesideTheLineIsNoHint() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 60)
        #expect(place(caret: CGRect(x: 300, y: 20, width: 0, height: 20), field: nil, visible: visible) == nil)
    }

    @Test func tightSpaceGoesPastTheMarginNotOverTheLine() throws {
        // Above the line the hint fits the frame but not the margin; below it nothing fits.
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 80)
        let caret = CGRect(x: 300, y: 20, width: 0, height: 20)
        let placement = try #require(place(caret: caret, field: nil, visible: visible))
        #expect(!overlaps(placement.origin, caret))
        #expect(placement.rule == .fallback)
        #expect(placement.origin.y == caret.maxY + HintPlacement.gap)
    }
}
