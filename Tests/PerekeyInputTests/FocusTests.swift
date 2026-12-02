// SPDX-License-Identifier: GPL-3.0-or-later

import ApplicationServices
import Foundation
import os
import PerekeyCore
import Testing
@testable import PerekeyInput

// The test runner has no Accessibility permission, so these tests check that
// nothing crashes or hangs without it; AX itself is checked by hand in the app.

struct SecureInputTests {
    private let uid: uid_t = 501

    @Test func ownerPIDOfCurrentUserSession() {
        let sessions: [[String: Any]] = [
            ["kCGSSessionUserIDKey": 502, "kCGSSessionOnConsoleKey": true, "kCGSSessionSecureInputPID": 111],
            ["kCGSSessionUserIDKey": 501, "kCGSSessionOnConsoleKey": false, "kCGSSessionSecureInputPID": 222],
        ]
        #expect(SecureInput.ownerPID(inConsoleUsers: sessions, uid: uid) == 222)
    }

    @Test func ownerPIDPrefersSessionOnConsole() {
        let sessions: [[String: Any]] = [
            ["kCGSSessionUserIDKey": 501, "kCGSSessionOnConsoleKey": false, "kCGSSessionSecureInputPID": 111],
            ["kCGSSessionUserIDKey": 501, "kCGSSessionOnConsoleKey": true, "kCGSSessionSecureInputPID": 222],
        ]
        #expect(SecureInput.ownerPID(inConsoleUsers: sessions, uid: uid) == 222)
    }

    @Test func ownerPIDFallsBackToConsoleSession() {
        let sessions: [[String: Any]] = [
            ["kCGSSessionOnConsoleKey": true, "kCGSSessionSecureInputPID": 333],
            ["kCGSSessionUserIDKey": 502, "kCGSSessionSecureInputPID": 444],
        ]
        #expect(SecureInput.ownerPID(inConsoleUsers: sessions, uid: uid) == 333)
    }

    @Test func ownerPIDMissingOrZero() {
        #expect(SecureInput.ownerPID(inConsoleUsers: [], uid: uid) == nil)
        #expect(SecureInput.ownerPID(inConsoleUsers: [["kCGSSessionUserIDKey": 501]], uid: uid) == nil)
        let zero: [[String: Any]] = [["kCGSSessionUserIDKey": 501, "kCGSSessionSecureInputPID": 0]]
        #expect(SecureInput.ownerPID(inConsoleUsers: zero, uid: uid) == nil)
        let wrongType: [[String: Any]] = [["kCGSSessionUserIDKey": 501, "kCGSSessionSecureInputPID": "420"]]
        #expect(SecureInput.ownerPID(inConsoleUsers: wrongType, uid: uid) == nil)
        // Another user's Secure Input is not ours when that user is in the background.
        let other: [[String: Any]] = [["kCGSSessionUserIDKey": 502, "kCGSSessionSecureInputPID": 555]]
        #expect(SecureInput.ownerPID(inConsoleUsers: other, uid: uid) == nil)
    }

    /// Reads the real system. Secure Input may be on (a locked screen keeps it
    /// for loginwindow), so this checks consistency, not a fixed state.
    @MainActor
    @Test func systemReadIsConsistent() {
        let monitor = SecureInputMonitor()
        #expect(monitor.isOn == SecureInput.isEnabled)
        if monitor.isOn {
            #expect(monitor.owner != nil)
        } else {
            #expect(monitor.owner == nil)
            #expect(monitor.ownerName == nil)
        }
        _ = SecureInput.ownerPID()
        #expect(SecureInput.owner(pid: nil) == .unknown)
        #expect(SecureInput.owner(pid: 0) == .unknown)
        #expect(SecureInput.owner(pid: getpid()).name != nil)
    }

    @MainActor
    @Test func monitorReportsChangesOnly() {
        let fake = FakeSystem()
        let monitor = SecureInputMonitor(isOn: { fake.on }, ownerPID: { fake.reads += 1; return getpid() },
                                         observe: false)
        var changes: [Bool] = []
        monitor.onChange = { changes.append($0) }
        #expect(!monitor.isOn && monitor.owner == nil && fake.reads == 0)

        monitor.refresh()
        fake.on = true
        monitor.refresh()
        monitor.refresh()
        #expect(monitor.isOn)
        #expect(monitor.ownerName != nil)
        fake.on = false
        monitor.refresh()
        #expect(changes == [true, false])
        #expect(monitor.owner == nil)
        #expect(fake.reads == 2) // the registry is read only while on
    }

    @MainActor
    private final class FakeSystem {
        var on = false
        var reads = 0
    }
}

struct FocusObserverTests {
    @Test func subroleDecidesPasswordField() {
        let id = "com.apple.Safari"
        #expect(FocusObserver.focus(bundleID: id, subroleError: .success, subrole: kAXSecureTextFieldSubrole)
            == Focus(bundleID: id, isSecureField: true))
        #expect(FocusObserver.focus(bundleID: id, subroleError: .success, subrole: "AXSearchField")
            == Focus(bundleID: id))
        #expect(FocusObserver.focus(bundleID: id, subroleError: .noValue, subrole: nil) == Focus(bundleID: id))
        #expect(FocusObserver.focus(bundleID: id, subroleError: .cannotComplete, subrole: nil) == .unknown(bundleID: id))
        #expect(!Focus.unknown(bundleID: id).isKnown)
    }

    @MainActor
    @Test(.timeLimit(.minutes(1))) func startAndStopWithoutPermission() async throws {
        let received = OSAllocatedUnfairLock<[Focus]>(initialState: [])
        let observer = FocusObserver { focus, _ in received.withLock { $0.append(focus) } }
        observer.start()
        observer.start() // idempotent
        let thread = try #require(observer.thread)

        try await waitUntil { !received.withLock { $0 }.isEmpty }
        let first = try #require(received.withLock { $0 }.first)
        // Right after start the focused element is never known yet.
        #expect(!first.isKnown)
        if !AXIsProcessTrusted() {
            observer.refresh()
            observer.stop()
            #expect(received.withLock { $0 }.allSatisfy { !$0.isKnown })
        } else {
            observer.stop()
        }
        observer.stop() // idempotent
        #expect(observer.thread == nil)
        try await waitUntil { thread.hasExited }
    }

    @Test func stopBeforeThreadRunsDoesNotHang() async throws {
        let thread = RunLoopThread(name: "test", qualityOfService: .utility)
        let ran = OSAllocatedUnfairLock(initialState: 0)
        thread.perform { ran.withLock { $0 += 1 } }
        thread.stop { ran.withLock { $0 += 10 } }
        thread.perform { ran.withLock { $0 += 100 } } // dropped after stop
        try await waitUntil { thread.hasExited }
        // The thread either started before `stop` (1 + 10) or skipped everything.
        #expect([0, 11].contains(ran.withLock { $0 }))
    }

    /// Polls for up to 5 s. The system parts have no completion to await.
    private func waitUntil(_ condition: @Sendable () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Issue.record("condition not met in 5 s")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

struct FocusTrackerTests {
    private typealias Tracker = FocusTracker<Int>
    private let app = "com.stablyai.orca"
    private var known: Focus { Focus(bundleID: app) }
    private var unknown: Focus { .unknown(bundleID: app) }

    @Test func readAfterTheSwitchResolves() {
        var tracker = Tracker()
        #expect(tracker.activated(unknown, switched: true, at: 10) == .init(focus: unknown, change: .moved))
        let step = tracker.read(1, focus: known, at: 10.02)
        #expect(step.publication == .init(focus: known, change: .resolved))
        #expect(step.note == .known(seconds: 10.02 - 10, reads: 1, byNotification: false))
        #expect(!tracker.isWaiting)
        #expect(tracker.retryDelay(at: 10.02) == nil)
    }

    @Test func failedReadsRetryThenWaitForANotification() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        var delays: [Double] = []
        var now = 0.0
        for _ in Tracker.retryOffsets {
            #expect(tracker.readFailed(at: now) == nil)
            guard let delay = tracker.retryDelay(at: now) else { break }
            delays.append(delay)
            now += delay
        }
        #expect(delays.map { ($0 * 1000).rounded() } == [50, 100, 250])
        #expect(tracker.readFailed(at: now) == .gaveUp(reads: 4))
        #expect(tracker.retryDelay(at: now) == nil)
        #expect(tracker.isWaiting, "the first notification still resolves")
        #expect(tracker.notified(1, focus: known, at: 2).publication == .init(focus: known, change: .resolved))
    }

    @Test func slowReadRetriesAtOnce() {
        // Each read may take the whole messaging timeout.
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.readFailed(at: 0.2)
        #expect(tracker.retryDelay(at: 0.2) == 0)
    }

    @Test func notificationWhileWaitingResolvesAndStopsRetries() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.readFailed(at: 0)
        let step = tracker.notified(7, focus: known, at: 0.3)
        #expect(step.publication == .init(focus: known, change: .resolved))
        #expect(step.note == .known(seconds: 0.3, reads: 1, byNotification: true))
        #expect(tracker.retryDelay(at: 0.3) == nil)
    }

    @Test func sameElementAgainIsNotANewPlace() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0)
        #expect(tracker.notified(7, focus: known, at: 1) == .init(publication: nil, note: .sameElement))
        // Its kind may still change: a field turned into a password field.
        let secure = Focus(bundleID: app, isSecureField: true)
        #expect(tracker.notified(7, focus: secure, at: 2).publication == .init(focus: secure, change: .resolved))
    }

    @Test func anotherElementIsANewPlace() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0)
        #expect(tracker.notified(8, focus: known, at: 1).publication == .init(focus: known, change: .moved))
        #expect(tracker.read(9, focus: known, at: 2).publication == .init(focus: known, change: .moved))
    }

    @Test func secondElementRightAfterTheSwitchIsTheSamePlace() {
        // TextEdit: a container is named first, the text view 50-125 ms later.
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.03)
        // Same kind of field: nothing new to publish, the word stays.
        let second = tracker.notified(8, focus: known, at: 0.03 + 0.125)
        #expect(second.publication == nil)
        // Only the first one: the next element is a new place again.
        #expect(tracker.notified(9, focus: known, at: 0.2).publication == .init(focus: known, change: .moved))
    }

    @Test func secondElementAfterTheWindowIsAMove() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.03)
        let second = tracker.notified(8, focus: known, at: 0.03 + Tracker.settleWindow + 0.01)
        #expect(second.publication == .init(focus: known, change: .moved))
    }

    @Test func passwordFieldRightAfterTheSwitchIsAMove() {
        let secure = Focus(bundleID: app, isSecureField: true)
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.03)
        #expect(tracker.notified(8, focus: secure, at: 0.08).publication == .init(focus: secure, change: .moved))
    }

    @Test func plainFieldRightAfterAPasswordFieldIsAMove() {
        let secure = Focus(bundleID: app, isSecureField: true)
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: secure, at: 0.03)
        #expect(tracker.notified(8, focus: known, at: 0.08).publication == .init(focus: known, change: .moved))
    }

    @Test func rereadOfTheSameAppClosesTheWindow() {
        // `refresh()` after Secure Input ended: the next other element is a new place.
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.03)
        // A reread from scratch (no observer): the known focus is dropped and
        // named again; the window of the switch is gone with it.
        #expect(tracker.activated(unknown, switched: false, at: 0.05) == .init(focus: unknown, change: .moved))
        #expect(tracker.read(8, focus: known, at: 0.06).publication == .init(focus: known, change: .resolved))
        #expect(tracker.notified(9, focus: known, at: 0.08).publication == .init(focus: known, change: .moved))
        var viaObserver = Tracker()
        _ = viaObserver.activated(unknown, switched: true, at: 0)
        _ = viaObserver.read(7, focus: known, at: 0.03)
        viaObserver.refreshed()
        #expect(viaObserver.notified(8, focus: known, at: 0.06).publication == .init(focus: known, change: .moved))
    }

    @Test func tabOrClickAfterTheWindowIsANewPlace() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.03)
        let later = 0.03 + Tracker.settleWindow + 0.01
        #expect(tracker.notified(8, focus: known, at: later).publication == .init(focus: known, change: .moved))
    }

    @Test func movingBeforeTheWindowEndsClosesIt() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.03)
        _ = tracker.notified(8, focus: known, at: 0.1)
        #expect(tracker.notified(9, focus: known, at: 0.12).publication?.change == .moved)
    }

    @Test func windowDoesNotCarryOverASwitch() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.03)
        _ = tracker.activated(unknown, switched: true, at: 1)
        _ = tracker.read(1, focus: known, at: 1.5)
        #expect(tracker.notified(2, focus: known, at: 1.5 + Tracker.settleWindow + 0.1).publication?.change == .moved)
    }

    @Test func unreadableKindKeepsRetrying() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        let first = tracker.read(7, focus: unknown, at: 0)
        #expect(first == .init(publication: nil, note: nil))
        #expect(tracker.retryDelay(at: 0) != nil)
        #expect(tracker.read(7, focus: known, at: 0.05).publication == .init(focus: known, change: .resolved))
    }

    @Test func caretTurningReadableIsARefinementNotAMove() {
        // TextEdit, Safari: the first read ~6 ms after the switch is blind.
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        let first = tracker.read(7, focus: blind, at: 0.006)
        #expect(first.publication == .init(focus: blind, change: .resolved))
        let delay = tracker.retryDelay(at: 0.006)
        #expect(delay != nil, "the caret is read again while false")
        let step = tracker.read(7, focus: known, at: 0.006 + (delay ?? 0))
        #expect(step.publication == .init(focus: known, change: .resolved), "the word stays")
        #expect(tracker.retryDelay(at: 0.2) == nil)
        if case .caretReadable = step.note {} else { Issue.record("no note: \(String(describing: step.note))") }
    }

    @Test func caretReadableAtFirstIsNotReadAgainOrPublishedAgain() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.006)
        #expect(tracker.retryDelay(at: 0.006) == nil)
        #expect(tracker.read(7, focus: known, at: 0.1).publication == nil)
        #expect(tracker.notified(7, focus: known, at: 0.2).publication == nil)
    }

    @Test func notificationRefinesTheCaretToo() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.006)
        #expect(tracker.notified(7, focus: known, at: 0.05).publication == .init(focus: known, change: .resolved))
        #expect(tracker.retryDelay(at: 0.05) == nil)
    }

    @Test func blindCaretIsReadAgainOnlyWithinTheOffsets() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        var now = 0.0
        var step = tracker.read(7, focus: blind, at: now)
        var tries = 0
        while let delay = tracker.retryDelay(at: now) {
            now += delay
            step = tracker.read(7, focus: blind, at: now)
            #expect(step.publication == nil, "a blind answer again is not published")
            tries += 1
        }
        #expect(tries == Tracker.caretRetryOffsets.count)
        #expect(step.note == .caretBlind(reads: tries))
    }

    @Test func readableOtherElementByNotificationEndsTheCaretRetries() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0)
        _ = tracker.notified(8, focus: known, at: 5)
        #expect(tracker.retryDelay(at: 5) == nil)
    }

    @Test func blindAfterAPlainRereadIsNotRetried() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: false, at: 0)
        _ = tracker.read(7, focus: blind, at: 0)
        #expect(tracker.retryDelay(at: 0) == nil)
    }

    @Test func failedReadsInTheBlindPhaseUseUpTheRetries() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.006)
        var now = 0.006
        var steps = 0
        while let delay = tracker.retryDelay(at: now), steps <= Tracker.caretRetryOffsets.count {
            now += delay
            _ = tracker.readFailed(at: now)
            steps += 1
        }
        #expect(tracker.retryDelay(at: now) == nil)
        #expect(steps <= Tracker.caretRetryOffsets.count)
    }

    @Test func unknownReadOfTheSameElementInTheBlindPhaseIsATryNotAPublication() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.006)
        var now = 0.006
        var steps = 0
        while let delay = tracker.retryDelay(at: now), steps <= Tracker.caretRetryOffsets.count {
            now += delay
            #expect(tracker.read(7, focus: unknown, at: now) == .init(publication: nil, note: nil))
            steps += 1
        }
        #expect(steps == Tracker.caretRetryOffsets.count)
        #expect(tracker.lastPublished == blind)
    }

    @Test func notificationAfterGivingUpStartsTheCaretRetries() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        var now = 0.0
        _ = tracker.readFailed(at: now)
        while let delay = tracker.retryDelay(at: now) { now += delay; _ = tracker.readFailed(at: now) }
        #expect(tracker.retryDelay(at: now) == nil)
        _ = tracker.notified(7, focus: blind, at: now + 0.2)
        #expect(tracker.retryDelay(at: now + 0.2) != nil)
    }

    @Test func lostAndRefreshedInTheBlindPhase() {
        let blind = Focus(bundleID: app, caretReadable: false)
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.006)
        tracker.refreshed()
        #expect(tracker.retryDelay(at: 0.006) != nil, "a refresh does not end the retries")
        _ = tracker.lost(unknown)
        #expect(tracker.retryDelay(at: 0.006) == nil)
    }

    @Test func passwordFieldAfterASwitchIsNotRetried() {
        var tracker = Tracker()
        let secure = Focus(bundleID: app, isSecureField: true, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: secure, at: 0.006)
        #expect(tracker.retryDelay(at: 0.006) == nil)
    }

    @Test func readableOtherElementByReadEndsTheCaretRetries() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0)
        _ = tracker.read(8, focus: known, at: 5)
        #expect(tracker.retryDelay(at: 5) == nil)
    }

    @Test func blindOtherElementOfTheSameFieldContinuesTheEpisode() {
        // Live 30.11, TextEdit: A is blind at 1 ms, B (the same field) follows.
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.001)
        let second = tracker.notified(8, focus: blind, at: 0.06)
        #expect(second.publication == nil)
        let delay = tracker.retryDelay(at: 0.06)
        #expect(abs((delay ?? -1) - (0.001 + Tracker.caretRetryOffsets[0] - 0.06)) < 1e-9, "the episode goes on")
        let step = tracker.read(8, focus: known, at: 0.1)
        #expect(step.publication == .init(focus: known, change: .resolved), "the word stays")
        if case .caretReadable = step.note {} else { Issue.record("no note: \(String(describing: step.note))") }
        #expect(tracker.retryDelay(at: 0.3) == nil)
    }

    @Test func readableOtherElementOfTheSameFieldAfterTheSettleWindowIsARefinement() {
        // Live 30.11, rec93: blind .resolved, then the readable answer as another AX object.
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.002)
        let step = tracker.read(8, focus: known, at: 0.25)
        #expect(step.publication == .init(focus: known, change: .resolved))
        if case .caretReadable = step.note {} else { Issue.record("no note: \(String(describing: step.note))") }
        #expect(tracker.retryDelay(at: 0.25) == nil)
    }

    @Test func otherElementAfterTheTriesIsAMove() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        var now = 0.002
        _ = tracker.read(7, focus: blind, at: now)
        while let delay = tracker.retryDelay(at: now) { now += delay; _ = tracker.read(7, focus: blind, at: now) }
        // The last try is at `caretRetryOffsets.last`; the episode ends one settle window after it.
        let after = now + Tracker.settleWindow + 0.05
        #expect(tracker.read(8, focus: known, at: after).publication == .init(focus: known, change: .moved))
    }

    @Test func usedUpTriesDoNotEndTheEpisodeBeforeItsTime() {
        // The episode is told by the time since the focus was known, not by the tries.
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.002)
        var now = 0.002
        while let delay = tracker.retryDelay(at: now) { now += delay; _ = tracker.readFailed(at: now) }
        let step = tracker.read(8, focus: known, at: now + 0.05)
        #expect(step.publication == .init(focus: known, change: .resolved))
    }

    @Test func otherReadableElementAfterAReadableOneIsAMoveEvenInsideTheSecond() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.002)
        #expect(tracker.read(8, focus: known, at: 0.5).publication == .init(focus: known, change: .moved))
    }

    @Test func otherElementOfAnotherKindIsAMoveInTheEpisode() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        let secure = Focus(bundleID: app, isSecureField: true)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.002)
        #expect(tracker.read(8, focus: secure, at: 0.5).publication == .init(focus: secure, change: .moved))
    }

    @Test func blindElementMovedInsideTheAppGetsItsOwnRetries() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0.01)
        let moved = tracker.notified(8, focus: blind, at: 3)
        #expect(moved.publication == .init(focus: blind, change: .moved))
        #expect(isRetryStarted(moved.note))
        let delay = tracker.retryDelay(at: 3)
        #expect(delay != nil)
        #expect(tracker.read(8, focus: known, at: 3 + (delay ?? 0)).publication
            == .init(focus: known, change: .resolved))
    }

    @Test func secureElementAfterABlindOneGetsNoRetries() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        let secure = Focus(bundleID: app, isSecureField: true, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.001)
        _ = tracker.notified(8, focus: secure, at: 0.05)
        #expect(tracker.retryDelay(at: 0.05) == nil)
    }

    @Test func retriesOfTheNewElementAreLimitedAndTheOldOnesCountNothing() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        var now = 0.001
        _ = tracker.read(7, focus: blind, at: now)
        while let delay = tracker.retryDelay(at: now) { now += delay; _ = tracker.read(7, focus: blind, at: now) }
        // A used all its tries. B, blind, comes later (Tab): tries of its own.
        now += 2
        let moved = tracker.notified(8, focus: blind, at: now)
        #expect(isRetryStarted(moved.note))
        #expect(abs((tracker.retryDelay(at: now) ?? -1) - Tracker.caretRetryOffsets[0]) < 1e-9,
                "the first offset of B counts from its appearance, A's tries count nothing")
        var tries = 0
        while let delay = tracker.retryDelay(at: now), tries <= Tracker.caretRetryOffsets.count {
            now += delay
            _ = tracker.read(8, focus: blind, at: now)
            tries += 1
        }
        #expect(tries == Tracker.caretRetryOffsets.count, "B has all its tries, and no more")
    }

    @Test func twoElementsOfOneFieldAlternatingThroughReadStopAfterTheBudget() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        var now = 0.001
        var id = 7
        _ = tracker.read(id, focus: blind, at: now)
        var steps = 0
        while let delay = tracker.retryDelay(at: now), steps < 50 {
            now += delay
            id = id == 7 ? 8 : 7
            _ = tracker.read(id, focus: blind, at: now)
            steps += 1
        }
        #expect(tracker.retryDelay(at: now) == nil)
        #expect(steps <= (Tracker.maxBlindRestarts + 1) * (Tracker.caretRetryOffsets.count + 1))
    }

    @Test func twoElementsOfOneFieldAlternatingThroughNotificationsStopAfterTheBudget() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.001)
        var now = 0.001
        var id = 7
        var steps = 0
        var restarts = 0
        while tracker.retryDelay(at: now) != nil, steps < 50 {
            now += 0.2
            id = id == 7 ? 8 : 7
            if isRetryStarted(tracker.notified(id, focus: blind, at: now).note) { restarts += 1 }
            steps += 1
        }
        #expect(tracker.retryDelay(at: now) == nil)
        #expect(restarts == Tracker.maxBlindRestarts, "the budget is spent, not exceeded")
        #expect(steps <= 12, "the episode lasts about a second, then the budget of restarts")
    }

    private func isRetryStarted(_ note: Tracker.Note?) -> Bool {
        if case .caretRetryStarted = note { return true }
        return false
    }

    @Test func chainAThenBThenReadableCIsOneEpisode() {
        // Live 30.11, TextEdit: blind A, blind B in the settle window, readable C ~0.1 s later.
        for (byNotification, bAt, cAt) in [(true, 0.05, 0.15), (false, 0.05, 0.15), (true, 0.14, 0.25), (false, 0.1, 0.3)] {
            var tracker = Tracker()
            let blind = Focus(bundleID: app, caretReadable: false)
            _ = tracker.activated(unknown, switched: true, at: 0)
            _ = tracker.read(7, focus: blind, at: 0.002)
            _ = byNotification ? tracker.notified(8, focus: blind, at: bAt) : tracker.read(8, focus: blind, at: bAt)
            let step = tracker.read(9, focus: known, at: cAt)
            #expect(step.publication == .init(focus: known, change: .resolved), "the word stays")
            if case .caretReadable = step.note {} else { Issue.record("no note: \(String(describing: step.note))") }
        }
    }

    @Test func aReadableCaretRestoresTheBudget() {
        // Restarts outside the window use the budget; a readable element gives it back.
        func spend(_ tracker: inout Tracker, from start: Double) -> Double {
            let blind = Focus(bundleID: app, caretReadable: false)
            var now = start
            for id in 20..<(20 + Tracker.maxBlindRestarts) {
                now += 2
                _ = tracker.notified(id, focus: blind, at: now)
            }
            return now
        }
        let blind = Focus(bundleID: app, caretReadable: false)
        var withReset = Tracker()
        _ = withReset.activated(unknown, switched: true, at: 0)
        _ = withReset.read(7, focus: known, at: 0.001)
        var now = spend(&withReset, from: 0.001)
        now += 2
        _ = withReset.notified(30, focus: known, at: now)
        now += 2
        let step = withReset.notified(31, focus: blind, at: now)
        #expect(isRetryStarted(step.note))
        #expect(withReset.retryDelay(at: now) != nil, "the budget is back after a readable caret")

        var without = Tracker()
        _ = without.activated(unknown, switched: true, at: 0)
        _ = without.read(7, focus: known, at: 0.001)
        now = spend(&without, from: 0.001)
        // let the last tries of the second restart run out, then one more blind element
        while let delay = without.retryDelay(at: now) { now += delay; _ = without.read(20 + Tracker.maxBlindRestarts - 1, focus: blind, at: now) }
        now += 2
        _ = without.notified(31, focus: blind, at: now)
        #expect(without.retryDelay(at: now) == nil, "no budget left without a readable step")
    }

    @Test func refreshesBetweenBlindReadsDoNotExtendTheRetriesForEver() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: blind, at: 0.001)
        var now = 0.001
        var steps = 0
        while let delay = tracker.retryDelay(at: now), steps < 50 {
            tracker.refreshed()
            now += delay
            _ = tracker.read(7, focus: blind, at: now)
            steps += 1
        }
        #expect(tracker.retryDelay(at: now) == nil)
        #expect(steps == Tracker.caretRetryOffsets.count)
    }

    @Test func switchStartsOver() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        _ = tracker.read(7, focus: known, at: 0)
        let other = Focus.unknown(bundleID: "com.apple.Safari")
        #expect(tracker.activated(other, switched: true, at: 5) == .init(focus: other, change: .moved))
        #expect(tracker.isWaiting)
        let safari = Focus(bundleID: "com.apple.Safari")
        #expect(tracker.notified(8, focus: safari, at: 5.1).publication == .init(focus: safari, change: .resolved))
    }

    @Test func refreshPublishesOnlyAChange() {
        var tracker = Tracker()
        _ = tracker.activated(unknown, switched: true, at: 0)
        #expect(tracker.activated(unknown, switched: false, at: 1) == nil)
        #expect(tracker.lost(unknown) == nil)
        #expect(!tracker.isWaiting)
        _ = tracker.readFailed(at: 2)
        #expect(tracker.retryDelay(at: 2) == nil, "no timers once accessibility is gone")
    }
}

struct WindowChangeTests {
    private typealias Tracker = FocusTracker<Int>
    private let app = "com.apple.Safari"
    private var known: Focus { Focus(bundleID: app) }
    private var password: Focus { Focus(bundleID: app, isSecureField: true) }

    /// Live 02.12: a new Safari window sends window notifications but no
    /// `FocusedUIElementChanged`; the field is already in focus by a read.
    @Test func windowChangeRereadsAndPublishesPasswordField() {
        var tracker = Tracker()
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: known, at: 0.01)
        #expect(tracker.retryDelay(at: 5) == nil)
        tracker.windowChanged(at: 5)
        // The observer reads at once, then asks for the next delay.
        #expect(tracker.retryDelay(at: 5).map { ($0 * 1000).rounded() } == 100)
        let step = tracker.read(2, focus: password, at: 5.01)
        #expect(step.publication == .init(focus: password, change: .moved))
    }

    @Test func autofocusAfterTheWindowIsFoundByARetry() {
        var tracker = Tracker()
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: known, at: 0.01)
        tracker.windowChanged(at: 5)
        // The page has not focused its field yet: the old field is still read.
        #expect(tracker.read(1, focus: known, at: 5.01).publication == nil)
        let delay = tracker.retryDelay(at: 5.01)
        #expect(delay.map { ($0 * 1000).rounded() } == 90)
        let step = tracker.read(2, focus: password, at: 5.1)
        #expect(step.publication == .init(focus: password, change: .moved))
    }

    @Test func retriesAreBoundedAndTheSameElementChangesNothing() {
        var tracker = Tracker()
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: known, at: 0.01)
        tracker.windowChanged(at: 5)
        var now = 5.0
        var reads = 0
        repeat {
            reads += 1
            #expect(tracker.read(1, focus: known, at: now).publication == nil)
            guard let delay = tracker.retryDelay(at: now) else { break }
            now += delay
        } while reads < 10
        #expect(reads == Tracker.windowRetryOffsets.count + 1)
        #expect(tracker.retryDelay(at: now) == nil)
    }

    @Test func switchOfTheAppEndsWindowRetries() {
        var tracker = Tracker()
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: known, at: 0.01)
        tracker.windowChanged(at: 5)
        _ = tracker.read(1, focus: known, at: 5)
        #expect(tracker.retryDelay(at: 5) != nil, "the window retries are alive before the switch")
        _ = tracker.activated(.unknown(bundleID: "x"), switched: true, at: 5.02)
        _ = tracker.read(3, focus: Focus(bundleID: "x"), at: 5.03)
        // Without `window = nil` in `activated` the retry of the old window (5.1) is still due.
        #expect(tracker.retryDelay(at: 5.03) == nil)
    }

    /// A tab or a popover reports a window change with another element of the
    /// same kind: the same place, the short word stays (#52).
    @Test func otherElementOfTheSameKindAfterAWindowChangeIsTheSamePlace() {
        var tracker = Tracker()
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: known, at: 0.01)
        tracker.windowChanged(at: 5)
        let step = tracker.read(2, focus: known, at: 5.01)
        #expect(step.publication == nil)
        #expect(tracker.lastPublished == known)
    }

    @Test func otherElementOfTheSameKindAfterTheSettleWindowIsAMove() {
        var tracker = Tracker()
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: known, at: 0.01)
        tracker.windowChanged(at: 5)
        let step = tracker.read(2, focus: Focus(bundleID: app, caretReadable: false), at: 5 + Tracker.settleWindow + 0.05)
        #expect(step.publication?.change == .moved)
    }

    @Test func passwordFieldAfterAWindowChangeIsAMove() {
        var tracker = Tracker()
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: password, at: 0.01)
        tracker.windowChanged(at: 5)
        #expect(tracker.read(2, focus: known, at: 5.01).publication?.change == .moved)
    }

    /// `FocusedWindowChanged` and `MainWindowChanged` come together.
    @Test func twoWindowChangesInARowAreOneSeries() {
        var tracker = Tracker()
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: known, at: 0.01)
        let first = tracker.windowChanged(at: 5)
        #expect(first)
        _ = tracker.read(1, focus: known, at: 5.001)
        let second = tracker.windowChanged(at: 5.005)
        #expect(!second, "no second immediate read")
        let delay = tracker.retryDelay(at: 5.005)
        #expect(delay.map { ($0 * 1000).rounded() } == 95, "the series was not restarted")
        // A real second window later starts a new series.
        let later = tracker.windowChanged(at: 6)
        #expect(later)
    }

    /// The blind retries of the caret come before the window in `retryDelay`
    /// and must not use the window retries up (autofocus arrives later).
    @Test func windowChangeDuringABlindEpisodeStillFindsThePasswordField() {
        var tracker = Tracker()
        let blind = Focus(bundleID: app, caretReadable: false)
        _ = tracker.activated(.unknown(bundleID: app), switched: true, at: 0)
        _ = tracker.read(1, focus: blind, at: 0.01)
        tracker.windowChanged(at: 0.05)
        _ = tracker.read(1, focus: blind, at: 0.05)
        // The read at once was a try at the caret too: the next blind try is at 0.26,
        // the window retry at 0.15; the nearer one first.
        #expect(tracker.retryDelay(at: 0.05).map { ($0 * 1000).rounded() } == 100)
        _ = tracker.read(1, focus: blind, at: 0.06)
        _ = tracker.read(1, focus: blind, at: 0.11)
        #expect(tracker.retryDelay(at: 0.11).map { ($0 * 1000).rounded() } == 40, "blind reads did not use the window up")
        let step = tracker.read(2, focus: password, at: 0.15)
        #expect(step.publication == .init(focus: password, change: .moved))
    }
}
