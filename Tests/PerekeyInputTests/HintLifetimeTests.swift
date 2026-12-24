// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Testing
@testable import PerekeyInput

@Suite struct HintLifetimeTests {
    @Test func goesAfterThreeSeconds() {
        let life = HintLifetime(now: 10)
        #expect(!life.isExpired(at: 12.9))
        #expect(life.isExpired(at: 13))
    }

    @Test func hoverStopsTheClock() {
        var life = HintLifetime(now: 0)
        life.setHovering(true, at: 1)
        #expect(!life.isExpired(at: 9))
        life.setHovering(false, at: 9)
        // Two seconds were left when the pointer arrived.
        #expect(!life.isExpired(at: 10.9))
        #expect(life.isExpired(at: 11))
    }

    @Test func aPointerLeftOnTheHintDoesNotKeepItForGood() {
        var life = HintLifetime(now: 0)
        life.setHovering(true, at: 1)
        #expect(!life.isExpired(at: 12.9))
        #expect(life.isExpired(at: 13))
    }

    @Test func allVisitsOfThePointerShareOneLimit() {
        var life = HintLifetime(now: 0)
        life.setHovering(true, at: 1)
        life.setHovering(false, at: 9)
        life.setHovering(true, at: 10)
        // Eight of the ten seconds are used: the deadline is 11 and 2 are left.
        #expect(!life.isExpired(at: 12.9))
        #expect(life.isExpired(at: 13))
    }

    @Test func restartCountsFromScratch() {
        var life = HintLifetime(now: 0)
        life.setHovering(true, at: 1)
        life.setHovering(false, at: 2)
        life.restart(at: 5)
        #expect(!life.isExpired(at: 7.9))
        #expect(life.isExpired(at: 8))
    }

    @Test func holdKeepsTheHintForTheReader() {
        var life = HintLifetime(now: 0)
        life.hold(for: 10, at: 1)
        #expect(!life.isExpired(at: 10.9))
        #expect(life.isExpired(at: 11))
        // A hold never shortens the wait.
        var longer = HintLifetime(now: 0)
        longer.hold(for: 1, at: 0.5)
        #expect(!longer.isExpired(at: 2.9))
    }

    @Test func holdUnderThePointerGivesTheLimitBack() {
        var life = HintLifetime(now: 0)
        life.setHovering(true, at: 2)
        life.hold(for: 10, at: 10)
        #expect(!life.isExpired(at: 29.9))
        #expect(life.isExpired(at: 30))
    }

    @Test func aHintWaitsForAPauseInTyping() {
        let pause = HintPause(survivesKeys: false, now: 5)
        #expect(pause.showAt == 5 + HintPause.quiet)
    }

    @Test func aKeyDropsAWaitingHint() {
        var pause = HintPause(survivesKeys: false, now: 5)
        let waits = pause.typed(at: 5.1)
        #expect(!waits)
    }

    @Test func aKeyPutsAWaitingQuestionOff() {
        var pause = HintPause(survivesKeys: true, now: 0)
        var waits = pause.typed(at: 0.2)
        #expect(waits)
        #expect(pause.showAt == 0.2 + HintPause.quiet)
        waits = pause.typed(at: 9.9)
        #expect(waits)
        // Nobody stops to answer it: the word waits in Settings → Words.
        waits = pause.typed(at: 10)
        #expect(!waits)
    }

    @Test func aKeyInThePauseDoesNotLoseALearnedWord() {
        var pause = HintPause(for: .learned, now: 0)
        let waits = pause.typed(at: 0.2)
        #expect(waits)
        #expect(pause.showAt == 0.2 + HintPause.quiet)
        var ordinary = HintPause(for: .ordinary, now: 0)
        let stays = ordinary.typed(at: 0.2)
        #expect(!stays)
    }

    @Test func restingFingersAreNoScroll() {
        var scroll = HintScroll()
        let moves: [(CGFloat, CGFloat)] = [(0, 0), (1, -2), (0, -6)]
        let moved = moves.map { scroll.moved(dx: $0.0, dy: $0.1, precise: true) }
        #expect(moved == [false, false, true])
    }

    @Test func oneNotchOfAWheelIsAScroll() {
        var scroll = HintScroll()
        let moved = scroll.moved(dx: 0, dy: 1, precise: false)
        #expect(moved)
    }

    private func on(_ hover: inout HintHover, _ pointer: CGPoint, _ bubble: CGRect) -> Bool {
        hover.isHovering(pointer: pointer, bubble: bubble)
    }

    @Test func aPointerLeftUnderTheHintDoesNotHoldIt() {
        var hover = HintHover(pointer: CGPoint(x: 100, y: 100))
        let bubble = CGRect(x: 80, y: 90, width: 200, height: 30)
        #expect(!on(&hover, CGPoint(x: 100, y: 100), bubble))
        // A tremor of the trackpad is no move.
        #expect(!on(&hover, CGPoint(x: 101, y: 101), bubble))
    }

    @Test func aPointerThatCameToTheHintHoldsIt() {
        var hover = HintHover(pointer: CGPoint(x: 100, y: 300))
        let bubble = CGRect(x: 80, y: 90, width: 200, height: 30)
        #expect(!on(&hover, CGPoint(x: 100, y: 200), bubble))
        #expect(on(&hover, CGPoint(x: 100, y: 100), bubble))
        // Once it moved, it counts wherever it rests.
        #expect(on(&hover, CGPoint(x: 100, y: 100), bubble))
    }

    @Test func aPointerThatMovedOnTheHintHoldsIt() {
        var hover = HintHover(pointer: CGPoint(x: 100, y: 100))
        let bubble = CGRect(x: 80, y: 90, width: 200, height: 30)
        #expect(on(&hover, CGPoint(x: 140, y: 105), bubble))
    }
}

@Suite struct GlassStripTimelineTests {
    @Test func startsAndEndsAtRest() {
        let start = GlassStripTimeline.frame(at: 0)
        #expect(start == .init(cover: 0, peel: 0, swap: 0))
        #expect(!start.stripVisible)
        let end = GlassStripTimeline.frame(at: 1)
        #expect(end == .init(cover: 1, peel: 1, swap: 1))
        #expect(!end.stripVisible)
    }

    @Test func theWordSwapsWhileTheStripCoversIt() {
        for step in 0 ... 100 {
            let frame = GlassStripTimeline.frame(at: Double(step) / 100)
            if frame.swap > 0.05, frame.swap < 0.95 {
                #expect(frame.cover > 0.95, "swap at \(step)% is visible")
                #expect(frame.peel < 0.05, "swap at \(step)% is visible")
            }
        }
    }

    @Test func edgesOnlyMoveForward() {
        var last = GlassStripTimeline.frame(at: 0)
        for step in 1 ... 100 {
            let frame = GlassStripTimeline.frame(at: Double(step) / 100)
            #expect(frame.cover >= last.cover && frame.peel >= last.peel && frame.swap >= last.swap)
            last = frame
        }
    }

    @Test func reducedMotionCrossFadesWithoutAStrip() {
        for step in 0 ... 10 {
            let frame = GlassStripTimeline.frame(at: Double(step) / 10, reducedMotion: true)
            #expect(!frame.stripVisible)
        }
        #expect(GlassStripTimeline.frame(at: 1, reducedMotion: true).swap == 1)
        #expect(GlassStripTimeline.frame(at: 0.5, reducedMotion: true).swap > 0)
    }

    @Test func bezierEndpointsAndMonotony() {
        let curve = CubicBezier.strip
        #expect(curve.value(at: 0) == 0)
        #expect(curve.value(at: 1) == 1)
        var last = 0.0
        for step in 1 ... 50 {
            let value = curve.value(at: Double(step) / 50)
            #expect(value >= last)
            last = value
        }
        // Front-loaded: well past half at the midpoint.
        #expect(curve.value(at: 0.5) > 0.75)
    }
}
