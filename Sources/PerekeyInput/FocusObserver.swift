// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ApplicationServices
import os
import PerekeyCore

/// Follows the frontmost app and its focused element, and tells whether that
/// element is a password field.
///
/// All accessibility calls run on a thread of their own with its own run loop,
/// which also carries the `AXObserver` source: never on the main thread, never
/// on the tap thread. An AX call to a hung app waits for the messaging timeout,
/// so every element gets `messagingTimeout` instead of the default seconds.
/// `onFocus` is called on that thread; the receiver hands the value to the tap
/// thread (`CFRunLoopPerformBlock`) and may call `SecureInputMonitor.refresh()`
/// on main, since a newly focused password field often turns Secure Input on.
///
/// Right after an app switch the focused element is not known yet, and the
/// observer publishes `Focus.unknown`; the core must not switch automatically
/// then. A read that gives no known focus is tried again a few times while
/// the focus stays unknown (`FocusTracker`): Electron apps often fail it right
/// after the switch. Without the Accessibility permission the observer makes
/// no AX calls and every focus stays unknown. It checks the permission again
/// on each app activation and on `refresh()`, not on a timer: idle CPU stays
/// at 0.
///
/// Password fields are found by subrole (`AXSecureTextField`), not by role:
/// their role is the plain `AXTextField`.
public final class FocusObserver: Sendable {
    /// Seconds an AX call may wait for an app. docs/PLAN.md asks for 0.1–0.25 s.
    public static let messagingTimeout: Float = 0.2

    private struct Running: Sendable {
        let thread: RunLoopThread
        let worker: Worker
        let notifications: NotificationTokens
    }

    private let onFocus: @Sendable (Focus, FocusChange) -> Void
    private let running = OSAllocatedUnfairLock<Running?>(initialState: nil)

    /// `onFocus` is called on the AX thread, with how the focus came about
    /// for `InputEvent.focusChanged`.
    public init(onFocus: @escaping @Sendable (Focus, FocusChange) -> Void) {
        self.onFocus = onFocus
    }

    deinit {
        stop()
    }

    /// Starts following the frontmost app; publishes its focus right away,
    /// unknown at first. Does nothing if already started.
    @MainActor
    public func start() {
        guard running.withLock({ $0 == nil }) else { return }
        let worker = Worker(publish: onFocus)
        let thread = RunLoopThread(name: "Perekey AX", qualityOfService: .userInitiated)
        let notifications = NotificationTokens()
        let center = NSWorkspace.shared.notificationCenter
        notifications.observe(center, [NSWorkspace.didActivateApplicationNotification]) { note in
            // Posted on main; only the Sendable PID and bundle ID go to the AX thread.
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let target = Worker.App(app)
            thread.perform { worker.activate(target) }
        }
        running.withLock { $0 = Running(thread: thread, worker: worker, notifications: notifications) }
        let target = Worker.App(NSWorkspace.shared.frontmostApplication)
        thread.perform { worker.activate(target) }
    }

    /// Reads the frontmost app's focus again, and the permission with it: call
    /// after the user grants Accessibility. Publishes only a changed focus.
    @MainActor
    public func refresh() {
        guard let current = running.withLock({ $0 }) else { return }
        let target = Worker.App(NSWorkspace.shared.frontmostApplication)
        current.thread.perform { current.worker.activate(target) }
    }

    /// Stops following and ends the thread. Does not wait for it.
    public func stop() {
        guard let current = running.withLock({ state -> Running? in
            defer { state = nil }
            return state
        }) else { return }
        current.thread.stop { current.worker.detach() }
    }

    /// The AX thread while started. For tests.
    var thread: RunLoopThread? { running.withLock { $0?.thread } }

    /// What an element's subrole says about focus. A failed read other than
    /// "no such attribute" leaves the focus unknown: a hung app says nothing.
    static func focus(bundleID: String?, subroleError: AXError, subrole: String?) -> Focus {
        switch subroleError {
        case .success:
            Focus(bundleID: bundleID, isSecureField: subrole == kAXSecureTextFieldSubrole)
        case .noValue, .attributeUnsupported:
            Focus(bundleID: bundleID)
        default:
            .unknown(bundleID: bundleID)
        }
    }
}

/// The AX side. Confined to the AX thread: only blocks run by `RunLoopThread`
/// and the observer callback on its run loop touch it, hence `@unchecked`.
private final class Worker: @unchecked Sendable {
    struct App: Sendable, Equatable {
        var pid: pid_t
        var bundleID: String?

        init?(_ app: NSRunningApplication?) {
            guard let app, app.processIdentifier > 0 else { return nil }
            pid = app.processIdentifier
            bundleID = app.bundleIdentifier
        }
    }

    /// An AX element compared by `CFEqual`.
    struct Element: Equatable {
        let element: AXUIElement

        static func == (lhs: Element, rhs: Element) -> Bool {
            CFEqual(lhs.element, rhs.element)
        }
    }

    private let publish: @Sendable (Focus, FocusChange) -> Void
    private let log = Logger(subsystem: "app.perekey", category: "focus")
    private var app: App?
    private var appElement: AXUIElement?
    private var observer: AXObserver?
    private var tracker = FocusTracker<Element>()
    /// The next read while the focus is unknown after a switch.
    private var retryTimer: CFRunLoopTimer?
    /// Apps already asked for `AXManualAccessibility`, by PID.
    private var manualAccessibilityAsked: Set<pid_t> = []

    init(publish: @escaping @Sendable (Focus, FocusChange) -> Void) {
        self.publish = publish
    }

    /// The frontmost app is `target`: a switch, or a refresh of the same app.
    func activate(_ target: App?) {
        let switched = target != app
        app = target
        log.debug("Focus: activate \(target?.bundleID ?? "none", privacy: .public) switched=\(switched, privacy: .public) observer=\(self.observer != nil, privacy: .public)")
        if !switched { tracker.refreshed() }
        guard let target else {
            detach()
            send(tracker.activated(.unknown(bundleID: nil), switched: switched, at: Self.now))
            return
        }
        // The permission can be granted or revoked at any time; `AXIsProcessTrusted`
        // is a cheap local check, unlike a timer it costs nothing while idle.
        guard AXIsProcessTrusted() else {
            detach()
            send(tracker.activated(.unknown(bundleID: target.bundleID), switched: switched, at: Self.now))
            return
        }
        if switched || observer == nil {
            detach()
            // The new app's focused element is not known until AX answers.
            send(tracker.activated(.unknown(bundleID: target.bundleID), switched: switched, at: Self.now))
            attach(to: target.pid)
        }
        readFocusedElement()
    }

    func detach() {
        cancelRetry()
        if let observer {
            if let appElement {
                for name in [kAXFocusedUIElementChangedNotification] + Self.windowNotifications {
                    AXObserverRemoveNotification(observer, appElement, name as CFString)
                }
            }
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        appElement = nil
    }

    private func attach(to pid: pid_t) {
        // Sets the default for every element of this process, including ones AX
        // hands back later; the app element gets it explicitly as well.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), FocusObserver.messagingTimeout)
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, FocusObserver.messagingTimeout)
        appElement = element
        askForManualAccessibility(element, pid: pid)

        var created: AXObserver?
        let status = AXObserverCreate(pid, { _, element, notification, refcon in
            guard let refcon else { return }
            let worker = Unmanaged<Worker>.fromOpaque(refcon).takeUnretainedValue()
            if notification as String == kAXFocusedUIElementChangedNotification {
                worker.focusChanged(to: element)
            } else {
                worker.windowChanged()
            }
        }, &created)
        guard status == .success, let created else { return }
        // Unretained: `detach` removes the source before the worker can go away,
        // and both run on this thread.
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        // Fails for apps without AX support or that do not answer in time; the
        // focus then stays unknown until the next activation or `refresh()`.
        let added = AXObserverAddNotification(created, element, kAXFocusedUIElementChangedNotification as CFString,
                                              refcon)
        guard added == .success else {
            // Silent before: no observer means no notification for the whole
            // stay in the app, until a switch or `refresh()` attaches again.
            log.info("Focus: no observer for \(self.app?.bundleID ?? "?", privacy: .public): AX error \(added.rawValue, privacy: .public)")
            return
        }
        // Safari sends no `FocusedUIElementChanged` for the autofocus field of a
        // new window of the same app, only these. A failure here leaves the
        // element subscription alone.
        for name in Self.windowNotifications {
            let status = AXObserverAddNotification(created, element, name as CFString, refcon)
            if status != .success {
                log.info("Focus: no window observer \(name, privacy: .public): AX error \(status.rawValue, privacy: .public)")
            }
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
    }

    private static let windowNotifications = [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification]

    /// Chromium and Electron build their AX tree only for assistive apps they
    /// recognize, and `AXManualAccessibility` asks for it. Other apps answer
    /// "attribute unsupported", so it is set on every app once per PID instead
    /// of guessing which ones embed Chromium. The cost: the app keeps an AX tree,
    /// some memory and CPU on heavy pages. `AXEnhancedUserInterface`, the older
    /// switch, is not used: it also turns on VoiceOver-style behaviour, and window
    /// managers (Rectangle, Magnet) document that it breaks window animations and
    /// moves. Chromium password fields turn Secure Input on in any case, so AX is
    /// the second line of defence there.
    private func askForManualAccessibility(_ element: AXUIElement, pid: pid_t) {
        guard manualAccessibilityAsked.insert(pid).inserted else { return }
        if manualAccessibilityAsked.count > 512 { manualAccessibilityAsked = [pid] }
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private func readFocusedElement() {
        cancelRetry()
        guard let appElement else { return }
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &value)
        if status == .apiDisabled {
            // Permission revoked since the check.
            detach()
            send(tracker.lost(.unknown(bundleID: app?.bundleID)))
            return
        }
        let now = Self.now
        if status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
            let element = unsafeDowncast(value, to: AXUIElement.self)
            let read = focus(of: element)
            log.debug("Focus: read element, known=\(read.isKnown, privacy: .public) secure=\(read.isSecureField, privacy: .public)")
            apply(tracker.read(Element(element: element), focus: read, at: now))
        } else {
            log.info("Focus: read failed, AX error \(status.rawValue, privacy: .public)")
            note(tracker.readFailed(at: now))
        }
        if let delay = tracker.retryDelay(at: now) { scheduleRetry(after: delay) }
    }

    private func focusChanged(to element: AXUIElement) {
        // Another element is a new place even if it is a field of the same
        // kind, and the core forgets the word. The element published already,
        // or the first one after a switch, is not (`FocusTracker`).
        let notified = focus(of: element)
        let before = tracker.lastPublished
        log.debug("Focus: notification, known=\(notified.isKnown, privacy: .public) secure=\(notified.isSecureField, privacy: .public), published before: known=\(before?.isKnown ?? false, privacy: .public) secure=\(before?.isSecureField ?? false, privacy: .public)")
        apply(tracker.notified(Element(element: element), focus: notified, at: Self.now))
        // The notification can start the caret retries (or end them): the timer
        // follows the tracker, not the schedule from before it.
        if let delay = tracker.retryDelay(at: Self.now) {
            cancelRetry()
            scheduleRetry(after: delay)
        } else if !tracker.isWaiting {
            cancelRetry()
        }
    }

    /// A window of the app became focused or main, and no element notification
    /// may follow: read the focus now and again while the page settles.
    private func windowChanged() {
        log.info("Focus: window changed in \(self.app?.bundleID ?? "?", privacy: .public)")
        // The second notification of one window change reads nothing again.
        if tracker.windowChanged(at: Self.now) { readFocusedElement() }
    }

    private func scheduleRetry(after delay: Double) {
        let timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) {
            [weak self] _ in
            guard let self else { return }
            retryTimer = nil
            readFocusedElement()
        }
        retryTimer = timer
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .defaultMode)
    }

    private func cancelRetry() {
        if let retryTimer { CFRunLoopTimerInvalidate(retryTimer) }
        retryTimer = nil
    }

    private func focus(of element: AXUIElement) -> Focus {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &value)
        var focus = FocusObserver.focus(bundleID: app?.bundleID, subroleError: status, subrole: value as? String)
        focus.caretReadable = TextProbe.canReadCaretText(of: element)
        return focus
    }

    private func apply(_ step: FocusTracker<Element>.Step) {
        note(step.note)
        send(step.publication)
    }

    private func send(_ publication: FocusTracker<Element>.Publication?) {
        guard let publication else { return }
        log.debug("Focus: published known=\(publication.focus.isKnown, privacy: .public) secure=\(publication.focus.isSecureField, privacy: .public) change=\(String(describing: publication.change), privacy: .public)")
        publish(publication.focus, publication.change)
    }

    /// Bundle IDs and numbers only: never the element's text.
    private func note(_ note: FocusTracker<Element>.Note?) {
        let app = app?.bundleID ?? "?"
        switch note {
        case let .known(seconds, reads, byNotification):
            let ms = seconds * 1000
            let source = byNotification ? "a notification" : "read \(reads)"
            log.info("Focus known in \(app, privacy: .public) \(ms, format: .fixed(precision: 0), privacy: .public) ms after the switch, by \(source, privacy: .public) (\(reads, privacy: .public) reads)")
        case .sameElement:
            log.info("Focus: \(app, privacy: .public) reported the same element again, the word stays")
        case let .gaveUp(reads):
            log.info("Focus unknown in \(app, privacy: .public) after \(reads, privacy: .public) reads, waits for a notification")
        case let .caretBlind(reads):
            log.info("Focus: the text before the caret stays unreadable in \(app, privacy: .public) after \(reads, privacy: .public) tries, short words are not carried")
        case let .caretRetryStarted(sinceKnown):
            let after = sinceKnown.map { String(Int($0 * 1000)) + " ms after the focus was known" } ?? "outside a switch"
            log.info("Focus: another element in \(app, privacy: .public) with an unreadable caret, the caret is read again (\(after, privacy: .public))")
        case let .caretReadable(seconds, reads):
            let ms = seconds * 1000
            log.info("Focus: the caret text is readable in \(app, privacy: .public) \(ms, format: .fixed(precision: 0), privacy: .public) ms later, by try \(reads, privacy: .public)")
        case nil:
            break
        }
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }
}
