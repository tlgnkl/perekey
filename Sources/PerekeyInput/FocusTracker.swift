// SPDX-License-Identifier: GPL-3.0-or-later

import PerekeyCore

/// What `FocusObserver` publishes for each answer of the accessibility API,
/// apart from AX itself so it can be tested on plain values. `Element` is the
/// focused element; the observer compares AX elements with `CFEqual`.
///
/// After an app switch the focus is unknown until AX names the element. Keys
/// typed meanwhile went into that element, so the first element named is not
/// a new place (`FocusChange.resolved`), whether the read or a notification
/// names it. Electron apps often fail the read right after the switch: it is
/// tried again at `retryOffsets` until the focus is known. A notification
/// about the element published already is not a new place either; another
/// element is, even a field of the same kind. One exception: apps often name
/// a container first and the text view a few ms later. The first other
/// element of the same kind within `settleWindow` after the focus became known
/// is the same place, because the only keys the core holds were typed after the switch.
struct FocusTracker<Element: Equatable> {
    /// Seconds after the switch at which a read that gave no known focus is
    /// tried again. Only while the focus is unknown: no timers while idle.
    static var retryOffsets: [Double] { [0.05, 0.15, 0.4] }

    /// Seconds after the focus became known in which the first other element
    /// still counts as the same place. The number comes from the live
    /// measurement: the second element arrives 50–125 ms after the first.
    /// A change of the field's kind (password or not) is never absorbed.
    static var settleWindow: Double { 0.15 }

    /// Seconds after the focus became known, with a caret that cannot be read
    /// yet, at which the same element is read again. An app just switched to
    /// often names its field before it answers `kAXSelectedTextRange` and
    /// `kAXValue` (TextEdit, Safari: the first read, ~6 ms after the switch,
    /// says "blind"), and no notification follows for the same element. The
    /// answer that turns readable is published as a refinement (`.resolved`):
    /// the word stays. The first element only after a switch; every other element
    /// that becomes the focus blind starts its own tries, also inside the app (Tab, a click).
    /// Only while the answer is false.
    static var caretRetryOffsets: [Double] { [0.1, 0.25, 0.5, 1.0] }

    /// Seconds after a window change (no switch of the app) at which the focus
    /// is read again. A web page puts its `autofocus` field in focus a little
    /// after the window appears, and Safari sends no `FocusedUIElementChanged`
    /// for it (live 02.12: 4 windows of 4). The first read is at once.
    static var windowRetryOffsets: [Double] { [0.1, 0.25, 0.5] }

    struct Publication: Equatable {
        var focus: Focus
        var change: FocusChange
    }

    /// What the log should say about a step.
    enum Note: Equatable {
        /// The focus became known `seconds` after the switch. `reads` counts
        /// the reads so far, the one at the switch included.
        case known(seconds: Double, reads: Int, byNotification: Bool)
        /// A notification about the element published already: the word stays.
        case sameElement
        /// The last read gave no known focus: it waits for a notification.
        case gaveUp(reads: Int)
        /// The focus is known but its text before the caret is not readable:
        /// short words are not carried. `reads` counts the tries at the caret.
        case caretBlind(reads: Int)
        /// Another element became the focus with a caret that cannot be read
        /// yet: its own tries at the caret begin (`caretRetryOffsets`).
        /// `sinceKnown`: seconds since the focus became known after a switch, nil without one.
        case caretRetryStarted(sinceKnown: Double?)
        /// The caret became readable `seconds` after the focus was known.
        case caretReadable(seconds: Double, reads: Int)
    }

    struct Step: Equatable {
        var publication: Publication?
        var note: Note?
    }

    private(set) var lastPublished: Focus?
    private var element: Element?
    /// When the app was switched to, while its focus is not known yet.
    private var switchedAt: Double?
    private var reads = 0
    /// When the focus became known after a switch, until the first other
    /// element is absorbed or the window ends.
    private var settlingSince: Double?
    /// The read in progress follows a switch, not a reread of the same app.
    private var afterSwitch = false
    /// When the focus became known with a caret that cannot be read, while
    /// the same element is read again (`caretRetryOffsets`).
    private var blind: Blind?
    /// How many times another element restarted the tries in this episode of
    /// blindness. A and B of one field alternate in some apps (each answer is
    /// another AX element); without a budget every swap would start the tries
    /// again, for ever. Reset by a switch, `lost`, a readable caret.
    private var blindRestarts = 0

    /// When the app's window changed inside the app. The reads are told by
    /// time (`windowRetryOffsets` after it), not counted: other reads (the
    /// blind caret tries, `refresh()`) must not use the window up.
    private var window: Double?

    /// `FocusedWindowChanged` and `MainWindowChanged` arrive together for one
    /// window: a change this much after the last one starts nothing again.
    static var windowChangeDebounce: Double { 0.1 }

    /// Restarts of the caret tries by another element in one episode.
    static var maxBlindRestarts: Int { 2 }

    /// The caret retries after a switch: when the focus became known blind,
    /// and the tries at the caret so far (failed reads count too).
    private struct Blind { var since: Double; var reads = 0 }
    /// The last `found` kept the tries of the blind element it replaced.
    private var blindContinued = false
    /// The last `found` began tries of its own.
    private var blindRestarted = false
    /// When the focus became known after the last switch (`afterSwitch` only).
    private var knownAt: Double?

    /// The focus is not known since the last switch: a read may be tried again.
    var isWaiting: Bool { switchedAt != nil }

    /// The frontmost app changed (`switched`), or is read again from scratch.
    /// `focus` is unknown: no element is named yet.
    mutating func activated(_ focus: Focus, switched: Bool, at time: Double) -> Publication? {
        element = nil
        switchedAt = time
        settlingSince = nil
        afterSwitch = switched
        reads = 0
        blind = nil
        blindRestarts = 0
        knownAt = nil
        window = nil
        return publish(focus, .moved, always: switched)
    }

    /// The same app is read again (`FocusObserver.refresh()`): the first
    /// other element after it is a new place, not the settling of a switch.
    /// The caret retries go on: `refresh()` comes from Secure Input turning
    /// off (and 150 ms later again), which can fall right after a switch; the
    /// reread it makes is one more try at the caret, and another element ends
    /// the retries anyway.
    mutating func refreshed() { settlingSince = nil }

    /// Accessibility stopped answering for good (the permission was revoked).
    mutating func lost(_ focus: Focus) -> Publication? {
        element = nil
        switchedAt = nil
        settlingSince = nil
        blind = nil
        blindRestarts = 0
        knownAt = nil
        window = nil
        return publish(focus, .moved, always: false)
    }

    /// The app's focused or main window changed. The focus is read now (the
    /// answer is true) and again at `windowRetryOffsets`. An element of the
    /// same kind as the published one is the same place (`.resolved`: a tab or
    /// a popover often reports a window change, and the word stays); another
    /// kind (a password field) is a new place (`.moved`). A change less than
    /// `windowChangeDebounce` after the last one is the same event: false.
    @discardableResult
    mutating func windowChanged(at time: Double) -> Bool {
        if let window, time - window < Self.windowChangeDebounce { return false }
        window = time
        settlingSince = time
        return true
    }

    /// The read of the focused element named `element`, whose focus is `focus`.
    mutating func read(_ element: Element, focus: Focus, at time: Double) -> Step {
        reads += 1
        let rereadsCaret = switchedAt == nil && blind != nil
        // The same element, now without a known focus, in the blind phase: a
        // failed try at the caret. It is not published: the focus stays as it was.
        if rereadsCaret, element == self.element, !focus.isKnown {
            blind?.reads += 1
            return Step(publication: nil, note: nil)
        }
        var step = found(element, focus, at: time, byNotification: false)
        // A try at the caret, also when the read named the same field as another element.
        if rereadsCaret, blind != nil, !blindRestarted { blind?.reads += 1 }
        if step.note == nil, isWaiting, retryDelay(at: time) == nil { step.note = .gaveUp(reads: reads) }
        return step
    }

    /// The read named no element.
    mutating func readFailed(at time: Double) -> Note? {
        reads += 1
        if switchedAt == nil, blind != nil { blind?.reads += 1 }
        return isWaiting && retryDelay(at: time) == nil ? .gaveUp(reads: reads) : nil
    }

    /// The app reported `element` as focused.
    mutating func notified(_ element: Element, focus: Focus, at time: Double) -> Step {
        found(element, focus, at: time, byNotification: true)
    }

    /// Seconds until the next read, nil when there is none: the focus is
    /// known, or every retry is used.
    func retryDelay(at time: Double) -> Double? {
        if switchedAt == nil {
            var delays: [Double] = []
            if let blind, blind.reads < Self.caretRetryOffsets.count {
                delays.append(max(0, blind.since + Self.caretRetryOffsets[blind.reads] - time))
            }
            // The next offset is the first one still ahead; the epsilon keeps a
            // sum of floats from naming the offset just used.
            if let window, let next = Self.windowRetryOffsets.first(where: { window + $0 > time + 1e-6 }) {
                delays.append(window + next - time)
            }
            return delays.min()
        }
        guard let switchedAt, reads >= 1, reads <= Self.retryOffsets.count else { return nil }
        return max(0, switchedAt + Self.retryOffsets[reads - 1] - time)
    }

    private mutating func found(_ new: Element, _ focus: Focus, at time: Double, byNotification: Bool) -> Step {
        let first = element == nil
        var change: FocusChange = first || element == new ? .resolved : .moved
        // A change of the field's kind (password or not) is never the same place.
        if change == .moved, let since = settlingSince, time - since <= Self.settleWindow,
           focus.isSecureField == lastPublished?.isSecureField { change = .resolved }
        let otherElement = !first && element != new
        // AX often answers for one field with different elements (TextEdit,
        // Safari: the blind answer, then the readable one 0.1–0.3 s later, and
        // the two can alternate). While the tries of a blind caret that began
        // with the switch go on, another element of the same kind is that field
        // again: a refinement, the word stays, the tries go on and are counted
        // together. A Tab or a click in that second is taken for it: the core
        // keeps a word it would have dropped. After the tries it is a move.
        blindContinued = false
        blindRestarted = false
        let old = blind
        // The episode is told by the time of the switch, not by the tries: a
        // restart or a used-up try count must not end it (live 30.11, TextEdit).
        if otherElement, switchedAt == nil, focus.isKnown, let knownAt,
           lastPublished?.isKnown == true, lastPublished?.caretReadable == false,
           time - knownAt <= (Self.caretRetryOffsets.last ?? 0) + Self.settleWindow,
           focus.isSecureField == lastPublished?.isSecureField {
            blindContinued = true
            change = .resolved
        }
        var carried = old
        if blindContinued, carried == nil, !focus.caretReadable, !focus.isSecureField {
            carried = Blind(since: knownAt ?? time)
        }
        if element != new { settlingSince = nil; blind = blindContinued ? carried : nil }
        element = new
        var note: Note?
        if let switchedAt, focus.isKnown {
            note = .known(seconds: time - switchedAt, reads: reads, byNotification: byNotification)
            self.switchedAt = nil
            knownAt = afterSwitch ? time : nil
            settlingSince = afterSwitch ? time : nil
            blind = afterSwitch && !focus.caretReadable && !focus.isSecureField ? Blind(since: time) : nil
        } else if let current = blind, focus.isKnown {
            if focus.caretReadable {
                note = .caretReadable(seconds: time - current.since, reads: current.reads + 1)
                blind = nil
            } else if current.reads + 1 >= Self.caretRetryOffsets.count, !byNotification {
                note = .caretBlind(reads: current.reads + 1)
            }
        }
        // Another element, blind: its own tries at the caret, from now on. The
        // refinement after a switch (`.resolved`) and a move inside the app
        // (Tab, a click) alike: the old element's tries ended with it.
        var startedRetries = false
        var restartedSinceKnown: Double?
        if focus.isKnown, focus.caretReadable { blindRestarts = 0 }
        if otherElement, !blindContinued, switchedAt == nil, focus.isKnown, !focus.caretReadable, !focus.isSecureField,
           blindRestarts < Self.maxBlindRestarts {
            blindRestarts += 1
            blind = Blind(since: time)
            startedRetries = true
            blindRestarted = true
            restartedSinceKnown = knownAt.map { time - $0 }
        }
        let publication = publish(focus, change, always: change == .moved)
        if publication == nil, byNotification, !first { note = .sameElement }
        if startedRetries { note = .caretRetryStarted(sinceKnown: restartedSinceKnown) }
        return Step(publication: publication, note: note)
    }

    private mutating func publish(_ focus: Focus, _ change: FocusChange, always: Bool) -> Publication? {
        guard always || focus != lastPublished else { return nil }
        lastPublished = focus
        return Publication(focus: focus, change: change)
    }
}
