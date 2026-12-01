// SPDX-License-Identifier: GPL-3.0-or-later

import Carbon
import CoreGraphics
import Foundation
import os
import PerekeyCore

/// What the engine reports to the main thread.
public enum EngineMessage: Sendable {
    case tapState(TapState)
    #if PEREKEY_RECORD
    /// What the typing recording is doing, for the badge; nil when it is off.
    case recordingStatus(TypingRecordingStatus?)
    #endif
    /// Select this layout on the main thread (Text Input Sources are main-only),
    /// then hand `then` back with `InputEngine.post(_:)`.
    case select(LayoutID, then: Retype?)
    case autoswitchChanged(Bool)
    case refused(Refusal)
    /// Read the selection (`SelectionReader`) and answer with
    /// `send(.selectionRead(seq:text:viaAccessibility:))`, empty if nothing is
    /// selected. User input is held until then.
    case convertSelection(seq: UInt32)
    case secureInputChanged(Bool)
    /// Paste the pasteboard as plain text (`PlainPaste`), on the main thread.
    case pastePlain
    /// A retype was posted: the correction sound plays. `original` is the text
    /// it replaced and `text` the new one, for the hint. `origin` says who
    /// asked: an automatic switch has its own hint (`corrected`), a manual
    /// retype names the shortcut that ran. `decision` is what automatic
    /// switching made of the word, for «why?». `app` is the bundle ID of the
    /// focus it was typed in, as the machine knows it. Never stored or logged.
    case retyped(original: String, text: String, origin: Retype.Origin, decision: Classifier.Decision?, app: String?)
    /// An automatic switch was posted (`Effect.corrected`): show the hint.
    case corrected(Correction)
    /// The correction with this `seq` was undone: hide its hint.
    case correctionUndone(seq: UInt32)
    /// The undo of the correction with this `seq` was cancelled by the caret
    /// check: the text stays corrected and cannot be undone. Hide its hint.
    case correctionUndoFailed(seq: UInt32)
    /// An undone correction, once it is known what it says
    /// (`Effect.undoSettled`): count it towards learning the word.
    case undoSettled(UndoReport)
    /// The user undid a switch the "Всегда исправлять" list forced: take the
    /// word off the list.
    case alwaysFixWithdrawn(String)
    /// A word typed with Caps Lock on by mistake was corrected: turn it off
    /// (`CapsLockState.turnOff`).
    case capsLockOff
    /// Languages of judged words, counts only (`Effect.languagesCounted`):
    /// add them to the language statistics.
    case languagesCounted(LanguageTally)
    /// Words the user kept, as keyed fingerprints and never text
    /// (`Effect.wordsKept`): the personal lexicon counts them. The main thread
    /// gives the tap's buffer back, emptied, with `send(.personalRoomReturned(_))`
    /// (`PersonalLexiconStore.record`).
    case wordsKept(PersonalTally)
    /// The machine waits for this many empty buffers for the words it keeps
    /// (`InputMachine.personalRoomsWanted`), after a new lexicon came in: make
    /// them on the main thread (`PersonalRoom()` allocates) and send each with
    /// `send(.personalRoomReturned(_))`. The tap allocates none on a word.
    case personalRoomsWanted(Int)
    /// The personal lexicon the machine let go of when a new one came in
    /// (`InputEvent.personalLexiconChanged`): its words are freed on the main
    /// thread, as the tap frees no storage (a lexicon holds up to 5000 words
    /// and 20000 starts). Nothing to do with it.
    case personalLexiconReleased(PersonalLexicon)
    /// The voice trigger fired (`Effect.voice`). While a hold is on, check
    /// its keys on the main thread (`VoiceTrigger.isHeldNow`) and send
    /// `.voiceHoldLost` if they are up: a key up can be lost.
    case voice(VoiceSignal)
    /// The tap saw the checkpoint `seq` of dictation's typing
    /// (`SyntheticMark.typed`): `TextPaster.typedSeen(seq:)`.
    case typedSeen(seq: UInt32)
    /// The user pressed a key while dictation typed (`Effect.typingInterrupted`):
    /// `TextPaster.typingInterrupted()`.
    case typingInterrupted
}

public enum TapState: Hashable, Sendable {
    /// No Accessibility access yet; retrying once per second.
    case waitingForAccess
    case running
    /// The system kept disabling the tap (callback too slow, or the system
    /// under load). Perekey steps aside for a while instead of fighting it.
    case suspended
}

/// The event taps and the input logic, on a thread of their own.
///
/// - **Tap thread** (`Thread` + `CFRunLoopRun`, QoS userInteractive): both
///   taps, the `InputMachine` and the held events. Everything here touches
///   only memory: no AX, no TIS, no pasteboard, no disk, no locks the main
///   thread holds. A hung callback freezes the whole system's keyboard.
/// - **Into the tap thread:** `CFRunLoopPerformBlock` + `CFRunLoopWakeUp`.
/// - **Out:** `DispatchQueue.main.async` with an `EngineMessage`.
/// - **Pre-Backspace check:** a word retype asks `TextProbe`, on its AX thread,
///   whether the text before the caret is the word, while the main thread
///   selects the target layout. The retype is posted once both are done, or
///   cancelled on a mismatch. No AX answer means post anyway (`CaretCheck`).
/// - **Replays:** events the machine held are posted again, marked
///   `.replayed`. User keys that reach the tap before the last of them wait
///   in `ReplayGate` and follow as the next replayed batch.
///
/// State below the `// Tap thread` mark is touched only on the tap thread,
/// hence `@unchecked Sendable`.
public final class InputEngine: @unchecked Sendable {
    private let onMessage: @MainActor @Sendable (EngineMessage) -> Void
    private let textProbe: TextProbe?
    private let started = DispatchSemaphore(value: 0)
    private let log = Logger(subsystem: "app.perekey", category: "engine")
    private let focusLog = Logger(subsystem: "app.perekey", category: "focus")

    // Tap thread
    private var runLoop: CFRunLoop?
    private var machine: InputMachine
    /// The enabled layouts as the machine knows them: for `ReplayMark`.
    private var layoutMaps: [LayoutMap]
    private var keyboardTap: CFMachPort?
    private var keyboardSource: CFRunLoopSource?
    private var mouseTap: CFMachPort?
    private var mouseSource: CFRunLoopSource?
    private var retryTimer: CFRunLoopTimer?
    private var deadlineTimer: CFRunLoopTimer?
    private var held: [CGEvent] = []
    /// Secure Input as the machine was last told, by a key (`keyboard`) or by the main thread (`secureInputObserved`).
    private(set) var secureInput = false
    private var disables: [Double] = []
    private var resumeTimer: CFRunLoopTimer?
    private var check: CaretCheckState?
    /// User events waiting behind replayed ones still in flight.
    private var replays = ReplayGate<CGEvent>()
    private var replayTimer: CFRunLoopTimer?
    /// The hint's button in CG global coordinates, while the hint shows.
    private var hintButton: CGRect?
    #if PEREKEY_RECORD
    /// The typing recording, while it runs (`startRecording`).
    private var recording: RecordingPipeline?
    private var recordings = 0
    private var recordingTimer: CFRunLoopTimer?
    #endif

    /// The pre-Backspace check of the retype with `seq`.
    private struct CaretCheckState {
        var seq: UInt32
        var started: Double
        var verdict: CaretCheck.Verdict?
        /// Where the word is and what is around it, for the check after the Backspaces.
        var snapshot: Erasure.Snapshot?
        /// The retype, once its layout is selected, waiting for the verdict.
        var waiting: Retype?
    }

    /// Disables within a minute that make Perekey step aside, and for how long.
    private static let disablesBeforeSuspend = 3
    private static let suspendSeconds: Double = 30

    /// - Parameter textProbe: checks the text before the caret before a
    ///   word's Backspaces, and replaces selections for `Retype.viaAccessibility`.
    ///   Without it, retypes are posted unchecked.
    public init(machine: InputMachine, textProbe: TextProbe? = nil,
                onMessage: @escaping @MainActor @Sendable (EngineMessage) -> Void)
    {
        self.machine = machine
        self.layoutMaps = machine.snapshot.layouts
        self.textProbe = textProbe
        self.onMessage = onMessage
    }

    // MARK: - Main thread API

    public func start() {
        let thread = Thread { [self] in threadMain() }
        thread.name = "app.perekey.tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        started.wait()
    }

    /// Secure Input as the main thread read it. No key announces it when a window
    /// opens with its password field focused: the machine, and the typing
    /// recording with it, would take the field for a place to type in until the
    /// first modifier key. The same change the tap makes on a key; one the
    /// machine knows already is dropped.
    public func secureInputObserved(_ on: Bool) {
        perform { $0.tell(secureInput: on) }
    }

    /// Hands a change of Secure Input to the machine. Not a change: nothing.
    func tell(secureInput on: Bool) {
        guard on != secureInput else { return }
        secureInput = on
        handle(.secureInputChanged(on))
    }

    /// Delivers a non-key event: layouts, focus, settings, input lost.
    public func send(_ event: InputEvent) {
        perform { $0.handle(event) }
    }

    /// Posts a retype after the main thread selected its layout. Dropped if
    /// the fence was released meanwhile: its Backspaces would erase what the
    /// user typed since.
    public func post(_ retype: Retype) {
        perform { $0.postIfPending(retype) }
    }

    /// Undoes the automatic switch with this `Correction.seq`, as the hint's
    /// Undo button asks. Does nothing once the user has typed on, clicked
    /// elsewhere, or a newer switch came.
    public func undoLastCorrection(seq: UInt32) {
        perform { $0.handle(.undoLastCorrection(seq: seq, time: Self.now)) }
    }

    /// Where the hint's button is, in CG global coordinates (top-left origin
    /// of the main display), or nil once the hint is gone. A click there is
    /// `.click(onHint: true)`: it keeps the correction undoable. The frame
    /// goes into the tap thread like any other block: the hint appears long
    /// before anyone can click it.
    public func setHintButtonFrame(_ frame: CGRect?) {
        perform { $0.hintButton = frame }
    }

    /// The main thread could not select the retype's layout.
    public func cancel(_ retype: Retype) {
        send(.retypeCancelled(seq: retype.seq))
    }

    /// After wake, unlock or a session switch: make sure the taps work and
    /// forget what may have been missed. A tap disabled after sleep silently
    /// turns the whole product off.
    public func checkTaps() {
        perform { engine in
            // A tap can come back invalid after sleep; enabling it does nothing then.
            if let tap = engine.keyboardTap, !CFMachPortIsValid(tap) { engine.removeTaps() }
            if let tap = engine.mouseTap, !CFMachPortIsValid(tap) { engine.removeTaps() }
            if engine.resumeTimer == nil {
                for tap in [engine.keyboardTap, engine.mouseTap].compactMap({ $0 }) where !CGEvent.tapIsEnabled(tap: tap) {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
            if engine.keyboardTap == nil { engine.createTapsOrRetry() }
            engine.inputLost()
        }
    }

    /// Accessibility was revoked: drop the taps and wait for access again.
    public func accessRevoked() {
        perform { engine in
            // A suspension must not later report .running without access.
            if let timer = engine.resumeTimer { CFRunLoopTimerInvalidate(timer) }
            engine.resumeTimer = nil
            engine.disables.removeAll()
            engine.removeTaps()
            engine.inputLost()
            engine.createTapsOrRetry()
        }
    }

    #if PEREKEY_RECORD
    /// Starts the typing recording (`RecordingBuffer`, `SessionRecorder`):
    /// what the machine handles from now on goes to `recorder`, except in
    /// `excludedApps`, password fields and under Secure Input.
    public func startRecording(_ recorder: SessionRecorder, excludedApps: Set<String>) {
        perform { $0.beginRecording(recorder, excludedApps: excludedApps) }
    }

    /// Stops the recording; what it holds is written and the file closed.
    public func stopRecording() {
        perform { $0.endRecording() }
    }

    /// Stops the recording and returns after what it holds is written and its
    /// file closed. For the quit of the app (`applicationWillTerminate`),
    /// where nothing queued would still run. Gives up after two seconds.
    public func finishRecording() {
        guard runLoop != nil else { return }
        let done = DispatchSemaphore(value: 0)
        perform { engine in
            engine.endRecording(waiting: true)
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    /// The apps nothing is recorded in.
    public func setRecordingExclusions(_ apps: Set<String>) {
        perform { $0.recording?.excludedApps = apps }
    }

    /// Removes every recording. A recording that runs goes on in a new file
    /// that starts with a snapshot.
    public func eraseRecordings(_ recorder: SessionRecorder) {
        recorder.eraseAll { [weak self] in
            self?.perform { engine in
                if let recording = engine.recording { recording.restart() } else { recorder.resume() }
            }
        }
    }
    #endif

    private func perform(_ block: @escaping @Sendable (InputEngine) -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [self] in block(self) }
        CFRunLoopWakeUp(runLoop)
    }

    private func toMain(_ message: EngineMessage) {
        let onMessage = onMessage
        DispatchQueue.main.async { onMessage(message) }
    }

    // MARK: - Tap thread

    private func threadMain() {
        runLoop = CFRunLoopGetCurrent()
        // Keeps CFRunLoopRun from returning while no tap or timer exists yet.
        RunLoop.current.add(NSMachPort(), forMode: .default)
        started.signal()
        createTapsOrRetry()
        CFRunLoopRun()
    }

    private static var now: Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
    }

    private func createTapsOrRetry() {
        if createTaps() {
            if let retryTimer { CFRunLoopTimerInvalidate(retryTimer) }
            retryTimer = nil
            toMain(.tapState(.running))
            return
        }
        toMain(.tapState(.waitingForAccess))
        guard retryTimer == nil else { return }
        // Ticks only while access is missing; once the taps exist, nothing ticks.
        let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 1, 1, 0, 0) {
            [self] _ in
            guard createTaps() else { return }
            if let retryTimer { CFRunLoopTimerInvalidate(retryTimer) }
            retryTimer = nil
            toMain(.tapState(.running))
        }
        retryTimer = timer
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
    }

    private func createTaps() -> Bool {
        // Without access, `tapCreate` makes macOS show its own Accessibility
        // alert, on every retry and before onboarding has said why. Only the
        // onboarding button asks; until then, check without a prompt.
        guard AXIsProcessTrusted() else { return false }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        if keyboardTap == nil {
            let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue
                | 1 << CGEventType.flagsChanged.rawValue
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask,
                callback: { _, type, event, refcon in
                    Unmanaged<InputEngine>.fromOpaque(refcon!).takeUnretainedValue().keyboard(type, event)
                },
                userInfo: refcon
            ) else { return false }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            keyboardTap = tap
            keyboardSource = source
        }
        if mouseTap == nil {
            // Listen only: an active mouse tap would delay all pointer input.
            // 1, 3, 25 mouse down; 22 scroll; 18 rotate; 30 magnify; 31 swipe.
            // Not 29, 19, 20: they flow while fingers merely rest on the
            // trackpad, and Shift would never count on a laptop (spike S0).
            let types: [UInt64] = [1, 3, 25, 22, 18, 30, 31]
            let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1 }
            if let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                eventsOfInterest: mask,
                callback: { _, type, event, refcon in
                    Unmanaged<InputEngine>.fromOpaque(refcon!).takeUnretainedValue().pointer(type, event)
                },
                userInfo: refcon
            ) {
                let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
                CFRunLoopAddSource(runLoop, source, .commonModes)
                CGEvent.tapEnable(tap: tap, enable: true)
                mouseTap = tap
                mouseSource = source
            }
        }
        return true
    }

    private func removeTaps() {
        for (tap, source) in [(keyboardTap, keyboardSource), (mouseTap, mouseSource)] {
            guard let tap else { continue }
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source { CFRunLoopRemoveSource(runLoop, source, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        keyboardTap = nil
        keyboardSource = nil
        mouseTap = nil
        mouseSource = nil
    }

    private func keyboard(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let time = Self.now
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            tapDisabled(type, at: time)
            return Unmanaged.passUnretained(event)
        case .keyDown, .keyUp, .flagsChanged:
            break
        default:
            return Unmanaged.passUnretained(event)
        }

        let mark = SyntheticMark(userData: event.getIntegerValueField(.eventSourceUserData))
        if case let .typed(seq, ack: true) = mark { toMain(.typedSeen(seq: seq)) }
        let origin = EventOrigin(mark: mark)
        if origin == .user, type != .keyUp {
            // Key presses do not arrive under Secure Input, modifier changes do.
            let secure = IsSecureEventInputEnabled()
            if secure != secureInput {
                tell(secureInput: secure)
                toMain(.secureInputChanged(secure))
            }
        }

        switch origin {
        case .user:
            // Replays still on their way would come after this key: it waits
            // for them and goes out behind them, marked replayed.
            if replays.mustWait(at: time) {
                if let copy = event.copy() { holdBehindReplays(copy, at: time) }
                return nil
            }
        case .replayed:
            replays.replayedSeen()
        case .own:
            break
        }

        let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.rawValue
        let input: InputEvent = switch type {
        case .flagsChanged:
            .flagsChanged(keyCode: keyCode, flags: flags, origin: origin, time: time,
                          location: PointerLocation(x: event.location.x, y: event.location.y))
        default:
            .key(KeyEvent(type == .keyDown ? .down : .up, keyCode: keyCode, flags: flags,
                          isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, origin: origin),
                 time: time)
        }

        let output = step(input)
        let result: Unmanaged<CGEvent>?
        switch output.disposition {
        case .pass:
            result = Unmanaged.passUnretained(event)
        case .drop:
            result = nil
        case .hold:
            if let copy = event.copy() { held.append(copy) }
            result = nil
        }
        // The disposition first: a held event may be released by the same output.
        execute(output.effects)
        if origin == .replayed { postReplayed(replays.takeReady(), at: time) }
        return result
    }

    private func holdBehindReplays(_ event: CGEvent, at time: Double) {
        let first = replays.waiting.isEmpty
        replays.hold(event)
        if first, let deadline = replays.deadline { scheduleReplayCheck(at: deadline, now: time) }
    }

    /// Posts events again, marked `.replayed`. Counted ones are expected back
    /// through the tap; keys typed meanwhile wait for them.
    private func postReplayed(_ events: [CGEvent], at time: Double, counted: Bool = true) {
        guard !events.isEmpty else { return }
        for event in events {
            ReplayMark.marked(event, layouts: layoutMaps).post(tap: .cghidEventTap)
        }
        if counted { replays.posted(events.count, at: time) }
    }

    /// Replays that never came back must not hold the keyboard for long.
    private func scheduleReplayCheck(at deadline: Double, now: Double) {
        if let replayTimer { CFRunLoopTimerInvalidate(replayTimer) }
        let fire = CFAbsoluteTimeGetCurrent() + max(0, deadline - now)
        let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, fire, 0, 0, 0) { [self] _ in
            replayTimer = nil
            let time = Self.now
            if let late = replays.expire(at: time) {
                log.error("\(late.count, privacy: .public) keys waited for replays that did not come back")
                postReplayed(late, at: time, counted: false)
            } else if let deadline = replays.deadline {
                scheduleReplayCheck(at: deadline, now: time)
            }
        }
        replayTimer = timer
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
    }

    /// Events may have been lost: the machine lets its held events go, then
    /// the keys that waited for replays follow them.
    private func inputLost() {
        let waiting = replays.reset()
        handle(.inputLost)
        postReplayed(waiting, at: Self.now)
    }

    private func pointer(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let time = Self.now
        switch type.rawValue {
        case CGEventType.tapDisabledByTimeout.rawValue, CGEventType.tapDisabledByUserInput.rawValue:
            tapDisabled(type, at: time)
        case 1, 3, 25:
            let onHint = hintButton?.contains(event.location) ?? false
            handle(.click(time: time, onHint: onHint))
        default:
            handle(.scroll(time: time))
        }
        return Unmanaged.passUnretained(event)
    }

    private func tapDisabled(_ type: CGEventType, at time: Double) {
        disables = disables.filter { time - $0 < 60 } + [time]
        log.error("Event tap disabled (\(type.rawValue, privacy: .public)), \(self.disables.count, privacy: .public) in the last minute")
        inputLost()
        guard resumeTimer == nil else { return }
        if disables.count >= Self.disablesBeforeSuspend {
            // Re-enabling at once would loop: disabled, enabled, disabled.
            toMain(.tapState(.suspended))
            let timer = CFRunLoopTimerCreateWithHandler(
                kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + Self.suspendSeconds, 0, 0, 0
            ) { [self] _ in
                resumeTimer = nil
                disables.removeAll()
                enableTaps()
                toMain(.tapState(.running))
            }
            resumeTimer = timer
            CFRunLoopAddTimer(runLoop, timer, .commonModes)
            return
        }
        enableTaps()
    }

    /// The callback cannot tell which tap was disabled: enable both.
    private func enableTaps() {
        for tap in [keyboardTap, mouseTap].compactMap({ $0 }) where !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func postIfPending(_ original: Retype) {
        var retype = original
        guard machine.pendingRetypeSeq == retype.seq else {
            log.error("Retype \(retype.seq, privacy: .public) arrived after its fence; not posted")
            // The buffer believes the word was retyped; it was not. No event
            // was lost, so replays on their way still keep their order.
            handle(.inputLost)
            return
        }
        var verified: Erasure.Snapshot?
        if let pending = check, pending.seq == retype.seq {
            guard let verdict = pending.verdict else {
                check?.waiting = retype
                return
            }
            check = nil
            switch RetypeGate.decide(retype, verdict: verdict, hasSnapshot: pending.snapshot != nil) {
            case let .cancel(reason):
                log.info("Retype \(retype.seq, privacy: .public) cancelled: \(reason, privacy: .public)")
                handle(.retypeCancelled(seq: retype.seq))
                return
            case let .go(decided, verify):
                retype = decided
                if verify { verified = pending.snapshot }
            }
        }
        if retype.viaAccessibility, let textProbe {
            let final = retype
            textProbe.replaceSelection(with: final.text) { [self] done in
                perform { $0.replacedViaAccessibility(final, done: done) }
            }
            return
        }
        if let verified, let textProbe {
            // The Backspaces now, the keys once the field shows the word gone.
            // The check ends before the fence lets the user's keys go, with
            // time left for its answer to reach this thread.
            let final = retype
            let deadline = (machine.fenceDeadline ?? Self.now) - Self.answerTime
            textProbe.eraseAndConfirm(final, snapshot: verified, deadline: deadline) { [self] outcome, backspaces in
                perform { $0.erased(final, outcome: outcome, backspaces: backspaces) }
            }
            return
        }
        TextSink.post(retype)
        handle(.retypePosted(seq: retype.seq, time: Self.now))
        toMainRetyped(retype)
    }

    /// Seconds kept between the end of `Erasure.confirm` and the fence's
    /// deadline, for the answer to reach the tap thread and the new text to be posted.
    static let answerTime = 0.05

    /// The Backspaces of `retype` were posted (`backspaces` of them) and the field read again.
    private func erased(_ retype: Retype, outcome: Erasure.Outcome, backspaces: Int) {
        guard machine.pendingRetypeSeq == retype.seq else {
            // The fence let input go while the field was read: the keys would land among the user's.
            log.error("Retype \(retype.seq, privacy: .public): its fence ended after the Backspaces; new text not typed")
            handle(.inputLost)
            return
        }
        switch outcome {
        case .erased:
            TextSink.post(retype, part: .type)
            handle(.retypePosted(seq: retype.seq, time: Self.now))
            toMainRetyped(retype)
        case .restored:
            log.error("Retype \(retype.seq, privacy: .public) cancelled: the Backspaces erased more than the word; it was typed back and the field read as before for the 0.1 s check")
            handle(.retypeCancelled(seq: retype.seq))
        case let .stopped(failure):
            log.error("Retype \(retype.seq, privacy: .public) cancelled after \(backspaces, privacy: .public) Backspaces: \(failure.rawValue, privacy: .public); new text not typed")
            handle(.retypeCancelled(seq: retype.seq))
        }
    }

    private func toMainRetyped(_ retype: Retype) {
        toMain(.retyped(original: retype.expected, text: retype.text, origin: retype.origin,
                        decision: retype.decision, app: retype.app))
    }

    private func replacedViaAccessibility(_ retype: Retype, done: Bool) {
        guard machine.pendingRetypeSeq == retype.seq else { return }
        if done {
            handle(.retypePosted(seq: retype.seq, time: Self.now))
            toMainRetyped(retype)
        } else {
            log.error("Retype \(retype.seq, privacy: .public): AX did not replace the selection")
            handle(.retypeCancelled(seq: retype.seq))
        }
    }

    /// Starts the pre-Backspace check of a word retype on the AX thread. Runs
    /// alongside the layout selection on main, so it adds latency only when AX
    /// answers slower than TIS.
    private func beginCheck(_ retype: Retype) {
        guard retype.deleteCount > 0, !retype.expected.isEmpty, let textProbe else { return }
        let seq = retype.seq
        check = CaretCheckState(seq: seq, started: Self.now)
        textProbe.checkBeforeCaret(expected: retype.expected) { [self] verdict, snapshot in
            perform { $0.checkFinished(seq: seq, verdict: verdict, snapshot: snapshot) }
        }
    }

    private func checkFinished(seq: UInt32, verdict: CaretCheck.Verdict, snapshot: Erasure.Snapshot?) {
        guard let pending = check, pending.seq == seq else { return }
        // Numbers only: the text never reaches the log.
        let ms = (Self.now - pending.started) * 1000
        log.info("Caret check \(seq, privacy: .public): \(String(describing: verdict), privacy: .public) in \(ms, format: .fixed(precision: 1), privacy: .public) ms")
        check?.verdict = verdict
        check?.snapshot = snapshot
        if let waiting = pending.waiting {
            check?.waiting = nil
            postIfPending(waiting)
        }
    }

    /// The one way into the machine: every event the tap thread hands it
    /// passes here, the keys from `keyboard` and the rest from `handle`.
    private func step(_ event: InputEvent) -> Output {
        if case let .layoutsChanged(maps) = event { layoutMaps = maps }
        let output = machine.handle(event)
        #if PEREKEY_RECORD
        // Memory only: the buffer hands a full batch to the recorder's queue.
        // Per event one cheap question; the machine is copied only when a segment opens.
        recording?.record(event, output, quiet: { machine.isQuiet },
                          snapshot: { (machine.snapshot, machine.classifier) })
        #endif
        return output
    }

    #if PEREKEY_RECORD
    private func beginRecording(_ recorder: SessionRecorder, excludedApps: Set<String>) {
        endRecording()
        recordings += 1
        // A new buffer starts over, as after an erasing the earlier one did not finish.
        recorder.resume()
        recording = RecordingPipeline(
            recorder: recorder, excludedApps: excludedApps, number: recordings,
            hop: { [weak self] block in self?.perform { block($0.recording) } },
            report: { [weak self] status in self?.toMain(.recordingStatus(status)) }
        )
        // Hands over what typing left in the buffer, once a second.
        let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 1, 1, 0, 0) {
            [self] _ in recording?.tick()
        }
        recordingTimer = timer
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
    }

    /// `waiting`: the last batch is written before this returns.
    private func endRecording(waiting: Bool = false) {
        if let recordingTimer { CFRunLoopTimerInvalidate(recordingTimer) }
        recordingTimer = nil
        guard let ending = recording else { return }
        recording = nil
        if waiting { ending.finish() } else { ending.stop() }
        toMain(.recordingStatus(nil))
    }
    #endif

    // Internal, not private: the tests of the lexicon wiring (`EnginePersonalTests`) call `handle` and `execute`
    // on the test thread, with no tap running.
    func handle(_ event: InputEvent) {
        guard case let .focusChanged(focus, change) = event else {
            // The old lexicon goes to the main thread: it is freed there, not on the tap.
            var replaced: PersonalLexicon?
            if case .personalLexiconChanged = event, machine.personalLexicon.isOn { replaced = machine.personalLexicon }
            execute(step(event).effects)
            if case .personalLexiconChanged = event {
                // `take` moves the last reference into the message: the tap must not be the one that frees it.
                if let old = replaced.take() { toMain(.personalLexiconReleased(old)) }
                askForPersonalRooms()
            }
            return
        }
        let word = wordInProgress
        execute(step(event).effects)
        guard word > 0 else { return }
        // Numbers only. A lost first word after an app switch shows here.
        let app = focus.bundleID ?? "?"
        let kept = wordInProgress == word
        focusLog.info("Focus \(String(describing: change), privacy: .public) in \(app, privacy: .public): \(kept ? "kept" : "dropped", privacy: .public) a word of \(word, privacy: .public) keys")
    }

    /// The lexicon the machine has now; for the tests of the wiring.
    var personalLexicon: PersonalLexicon { machine.personalLexicon }

    /// A new lexicon is in: the buffers the machine lacks come from the main
    /// thread. One message per lexicon, not one per word: the tap asks nothing
    /// on a key.
    private func askForPersonalRooms() {
        let wanted = machine.personalRoomsWanted
        if wanted > 0 { toMain(.personalRoomsWanted(wanted)) }
    }

    /// Keys of the word being typed: after the last space or part end.
    private var wordInProgress: Int {
        machine.buffer.entries.reversed().prefix { !$0.isGap }.count
    }

    func execute(_ effects: [Effect]) {
        var index = effects.startIndex
        while index < effects.endIndex {
            switch effects[index] {
            case let .selectLayout(id):
                // A retype right after its layout selection waits for the main
                // thread to select first, then comes back here to be posted.
                var then: Retype?
                if index + 1 < effects.endIndex, case let .retype(retype) = effects[index + 1] {
                    then = retype
                    index += 1
                    beginCheck(retype)
                }
                toMain(.select(id, then: then))
            case let .retype(retype):
                beginCheck(retype)
                postIfPending(retype)
            case .releaseHeld:
                let events = held
                held.removeAll()
                postReplayed(events, at: Self.now)
            case let .scheduleDeadline(at):
                scheduleDeadline(at: at)
            case let .autoswitchChanged(on):
                toMain(.autoswitchChanged(on))
            case .pastePlain:
                toMain(.pastePlain)
            case let .corrected(correction):
                toMain(.corrected(correction))
            case let .correctionUndone(seq):
                toMain(.correctionUndone(seq: seq))
            case let .correctionUndoFailed(seq):
                toMain(.correctionUndoFailed(seq: seq))
            case let .undoSettled(report):
                toMain(.undoSettled(report))
            case let .alwaysFixWithdrawn(word):
                toMain(.alwaysFixWithdrawn(word))
            case .capsLockOff:
                toMain(.capsLockOff)
            case let .languagesCounted(tally):
                toMain(.languagesCounted(tally))
            case let .wordsKept(tally):
                toMain(.wordsKept(tally))
            case let .refused(refusal):
                toMain(.refused(refusal))
            case let .convertSelection(seq):
                toMain(.convertSelection(seq: seq))
            case let .voice(signal):
                toMain(.voice(signal))
            case .typingInterrupted:
                toMain(.typingInterrupted)
            }
            index += 1
        }
    }

    private func scheduleDeadline(at deadline: Double) {
        if let deadlineTimer { CFRunLoopTimerInvalidate(deadlineTimer) }
        let fire = CFAbsoluteTimeGetCurrent() + max(0, deadline - Self.now)
        let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, fire, 0, 0, 0) { [self] _ in
            deadlineTimer = nil
            handle(.deadline(time: Self.now))
        }
        deadlineTimer = timer
        CFRunLoopAddTimer(runLoop, timer, .commonModes)
    }
}
