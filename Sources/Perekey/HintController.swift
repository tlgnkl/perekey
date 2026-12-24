// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import PerekeyCore
import PerekeyInput
import SwiftUI

/// The hint at the caret: what Perekey just corrected, with «Undo», what an
/// undo taught it, with «Forget», or the user's own retype. A panel that never
/// takes focus and, outside its button, no mouse events either.
///
/// Self-contained: the engine side calls `show`/`showRetyped`/`showLearned`/
/// `hide` with strings and closures. A new hint while one shows glides to its
/// place and morphs; the panel is the union of the two bubbles meanwhile, and
/// SwiftUI animates the bubble inside it.
///
/// A hint comes up when the user stops typing (`HintPause`) and goes with
/// whatever the user does next: a key, a click, a scroll, another app. Left
/// alone, it goes by the clock (`HintLifetime`). With no place near the text
/// (`HintPlacement.place`) it does not show; the menu bar capsule glows for
/// every correction anyway.
@MainActor
final class HintController {
    private static let tick: TimeInterval = 0.1
    private static let glide: TimeInterval = 0.45
    /// How long an opened explanation stays after the press.
    private static let explanationSeconds: TimeInterval = 10
    /// How long the learning question waits for a press while the user does not type.
    private static let questionSeconds: TimeInterval = 8

    private let locator = CaretLocator()
    private let model = HintModel(content: .learned(word: ""))
    private var panel: HintPanel?
    private var generation = 0
    private var timer: Timer?
    private var lifetime = HintLifetime(now: 0)
    private var hover = HintHover(pointer: .zero)
    private var scroll = HintScroll()
    /// The hint that waits for the user to stop typing.
    private var pause: HintPause?
    /// The caret is being looked up for the next hint: the old one's clock may
    /// not end it now, or it would take the next one along.
    private var locating = false
    /// When the latest hint was asked for. What the user did before that, the
    /// space that ended the corrected word above all, does not close it.
    private var askedAt: Double = 0
    /// The caret of the hint whose button is being handled: what the button
    /// says next shows in the same place.
    private var pressedCaret: CaretAnchor?
    private var monitors: [Any] = []
    /// Bumped by every hint that shows, so that a late exit leaves it alone.
    private var showings = 0
    private var currentAction: (() -> Void)?
    private var publishedButtonFrame: CGRect?
    /// The bubble's target in screen coordinates (bottom-left origin).
    private var bubbleScreen: CGRect = .zero
    /// Everything the bubble may cover while it glides: the panel's content.
    private var occupied: CGRect = .zero

    /// The button's frame in CG global coordinates (top-left origin of the
    /// main display) while the hint shows, nil once it goes. The engine
    /// tells a click on it from a click that moves the caret.
    var onButtonFrame: ((CGRect?) -> Void)?

    init() {
        model.onButtonFrameChange = { [weak self] in self?.publishButtonFrame() }
        // Both live as long as the app, as the controller does.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }
        }
    }

    /// After a correction: `original` struck out, `replacement` underlined, an
    /// «Undo» chip that calls `onUndo`.
    /// `onForget` is there when the switch was made because the word is one
    /// of the user's own: the hint says so and offers «Forget the word».
    func show(original: String, replacement: String, onForget: (() -> Void)? = nil, onUndo: @escaping () -> Void) {
        alwaysFixAction = nil
        forgetAction = onForget
        present(.corrected(original: original, replacement: replacement, forgettable: onForget != nil), action: onUndo)
    }

    /// After the user's own retype: «word · ⌥ — revert». No button.
    /// `onAlwaysFix` offers «Always fix»; it runs when the user presses it.
    func showRetyped(original: String, word: String, shortcut: String?, why: HintWhy?,
                     onAlwaysFix: (() -> Void)? = nil)
    {
        alwaysFixAction = onAlwaysFix
        present(.retyped(original: HintMetrics.shortened(original), word: HintMetrics.shortened(word),
                         shortcut: shortcut, why: why, offersAlways: onAlwaysFix != nil), action: nil)
    }

    /// After «Always fix»: «Will always fix “word” · Undo».
    func showAlwaysFixed(word: String, onUndo: @escaping () -> Void) {
        alwaysFixAction = nil
        present(.alwaysFixed(word: HintMetrics.shortened(word)), action: onUndo)
    }

    /// After an undo that took a word off the list. No button.
    func showAlwaysFixWithdrawn(word: String) {
        alwaysFixAction = nil
        present(.alwaysFixWithdrawn(word: HintMetrics.shortened(word)), action: nil)
    }

    /// After «Forget the word» for a word of the voice dictionary: it stays while
    /// its record does, and the hint says where to delete it. No button.
    func showSharedWord() {
        alwaysFixAction = nil
        forgetAction = nil
        present(.sharedWord, action: nil)
    }

    /// After an undo with learning: «Remembered “word” · Forget».
    func showLearned(word: String, onForget: @escaping () -> Void) {
        alwaysFixAction = nil
        present(.learned(word: word), action: onForget)
    }

    /// At the threshold: «Stop changing “word”? Only here · Everywhere · No».
    /// `onAnswer` runs when the user presses a button; a hint that goes away
    /// unanswered runs nothing, and the word stays a candidate.
    func showQuestion(word: String, choices: [LearningAnswer], onAnswer: @escaping (LearningAnswer) -> Void) {
        alwaysFixAction = nil
        answerAction = onAnswer
        present(.question(word: HintMetrics.shortened(word), choices: choices), action: nil)
    }

    func hide() {
        alwaysFixAction = nil
        forgetAction = nil
        answerAction = nil
        close()
    }

    // MARK: -

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private func present(_ content: HintContent, action: (() -> Void)?) {
        generation += 1
        let mine = generation
        currentAction = action
        askedAt = Self.now
        scroll = HintScroll()
        pause = nil
        locating = false
        if case .question = content {} else { answerAction = nil }
        if let pressedCaret {
            place(content, anchor: pressedCaret, expanded: false)
            return
        }
        startMonitors()
        // The user has stopped typing already if a hint shows: a key closes it.
        guard !(panel?.isVisible == true && model.visible) else {
            locate(content, generation: mine)
            return
        }
        let notice: HintPause.Notice = switch content {
        case .question: .question
        case .learned: .learned
        default: .ordinary
        }
        pause = HintPause(for: notice, now: askedAt)
        waitOut(content, generation: mine)
    }

    /// Shows the hint once its pause is over.
    private func waitOut(_ content: HintContent, generation mine: Int) {
        Task { @MainActor [weak self] in
            while let self, self.generation == mine, let pause = self.pause {
                let left = pause.showAt - Self.now
                guard left > 0 else { return self.locate(content, generation: mine) }
                try? await Task.sleep(for: .seconds(left))
            }
        }
    }

    /// Asks for the caret only now: the user may have typed on since the edit.
    private func locate(_ content: HintContent, generation mine: Int) {
        locating = true
        let asked = pause
        locator.anchor { [weak self] anchor in
            Task { @MainActor in
                guard let self, self.generation == mine else { return }
                self.locating = false
                // A question or a learned word outlives a key pressed during the lookup: wait again.
                if self.pause != asked { return self.waitOut(content, generation: mine) }
                self.pause = nil
                self.place(content, anchor: anchor, expanded: false)
            }
        }
    }

    /// Runs a button's action; a hint it asks for shows where this one is.
    private func press(_ action: (() -> Void)?) {
        pressedCaret = lastCaret
        action?()
        pressedCaret = nil
    }

    /// «Why?» was pressed: the explanation opens under the line, and the hint
    /// stays a while longer.
    private func explain() {
        guard model.visible, !model.expanded, case let .retyped(_, _, _, why, _) = model.content, why != nil else { return }
        lifetime.hold(for: Self.explanationSeconds, at: Self.now)
        place(model.content, anchor: lastCaret, expanded: true)
    }

    private func place(_ content: HintContent, anchor: CaretAnchor?, expanded: Bool) {
        // The size the new content needs, from a copy laid out off screen.
        let measured = HintModel(content: content)
        measured.expanded = expanded
        let size = NSHostingView(rootView: HintBubbleContent(model: measured, action: {})).fittingSize

        let visible = anchor.flatMap(HintPlacement.screenPoint(of:)).flatMap(screen(containing:))?.visibleFrame
        let placement = anchor.flatMap { anchor in
            visible.flatMap { HintPlacement.place(size: size, anchor: anchor, visible: $0) }
        }
        HintPlacement.log(bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                          anchor: anchor, visible: visible, placement: placement)
        guard let target = placement?.origin else {
            // An explanation with no room leaves the line it would open under.
            if !expanded { close() }
            return
        }

        let panel = self.panel ?? makePanel()
        self.panel = panel
        showings += 1
        let wasVisible = panel.isVisible && model.visible
        // The same hint, grown: no new strip, no new clock.
        let opens = expanded && wasVisible
        lastCaret = anchor
        buttonActive = true

        let newBubble = CGRect(origin: target, size: size)
        let inset = HintMetrics.shadowInset
        remainingGlide += 1
        let glideRun = remainingGlide

        if wasVisible {
            // Cover old and new in one panel, keep the bubble where it is, then
            // let SwiftUI carry it to the new place and morph its content.
            let oldBubble = bubbleScreen
            occupied = occupied.union(oldBubble).union(newBubble)
            let stage = occupied.insetBy(dx: -inset, dy: -inset)
            panel.setFrame(stage, display: true)
            withAnimation(nil) { model.bubble = local(oldBubble, in: stage) }
            bubbleScreen = newBubble
            gliding = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.remainingGlide == glideRun else { return }
                    let reduced = Self.reduceMotion
                    withAnimation(reduced ? .linear(duration: 0.01) : .timingCurve(0.16, 1, 0.3, 1, duration: Self.glide)) {
                        self.model.content = content
                        self.model.expanded = expanded
                        self.model.bubble = self.local(newBubble, in: stage)
                    }
                    if !opens { self.model.strip.play() }
                    self.settle(after: reduced ? 0.05 : Self.glide + 0.05, run: glideRun)
                }
            }
        } else {
            bubbleScreen = newBubble
            occupied = newBubble
            gliding = false
            // The last scene's button is gone; the new one reports its own place.
            model.buttonFrame = .zero
            let stage = newBubble.insetBy(dx: -inset, dy: -inset)
            model.content = content
            model.expanded = expanded
            panel.setFrame(stage, display: true)
            withAnimation(nil) { model.bubble = local(newBubble, in: stage) }
            model.visible = false
            model.strip.rest(at: 0)
            panel.orderFrontRegardless()
            setVisible(true)
            model.strip.play(delay: 0.12)
        }
        if opens {
            // Keep the clock the press set.
        } else if wasVisible {
            lifetime.restart(at: Self.now)
            hover = HintHover(pointer: NSEvent.mouseLocation)
        } else {
            lifetime = HintLifetime(now: Self.now)
            hover = HintHover(pointer: NSEvent.mouseLocation)
        }
        // A question takes longer to read than a notice.
        if case .question = content { lifetime.hold(for: Self.questionSeconds, at: Self.now) }
        startMonitors()
        startTimer()
        publishButtonFrame()
    }

    private var remainingGlide = 0
    private var lastCaret: CaretAnchor?
    private var alwaysFixAction: (() -> Void)?
    private var forgetAction: (() -> Void)?
    private var answerAction: ((LearningAnswer) -> Void)?
    /// The hint is showing and its buttons take clicks.
    private var buttonActive = false
    /// The bubble is moving: its button has no stable place, so it takes no clicks.
    private var gliding = false {
        didSet { model.gliding = gliding }
    }

    /// Shrinks the panel to the bubble once it arrived.
    private func settle(after delay: TimeInterval, run: Int) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.remainingGlide == run, let panel = self.panel, panel.isVisible else { return }
            let inset = HintMetrics.shadowInset
            let stage = self.bubbleScreen.insetBy(dx: -inset, dy: -inset)
            self.occupied = self.bubbleScreen
            self.gliding = false
            panel.setFrame(stage, display: true)
            withAnimation(nil) { self.model.bubble = self.local(self.bubbleScreen, in: stage) }
            self.publishButtonFrame()
        }
    }

    /// A screen rect (bottom-left origin) in the stage's top-left coordinates.
    private func local(_ rect: CGRect, in stage: CGRect) -> CGRect {
        CGRect(x: rect.minX - stage.minX, y: stage.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private func publishButtonFrame() {
        var frame: CGRect?
        if let panel, panel.isVisible, !gliding, buttonActive, model.content.hasButton, !model.expanded,
           model.buttonFrame != .zero,
           let main = NSScreen.screens.first
        {
            // The hosting view fills the panel and has a top-left origin.
            let button = model.buttonFrame
            frame = CGRect(x: panel.frame.minX + button.minX, y: main.frame.maxY - panel.frame.maxY + button.minY,
                           width: button.width, height: button.height)
        }
        guard frame != publishedButtonFrame else { return }
        publishedButtonFrame = frame
        onButtonFrame?(frame)
    }

    /// Takes the hint away, shown or still waiting.
    private func close() {
        generation += 1
        pause = nil
        locating = false
        dismiss()
    }

    private func dismiss() {
        // A glide or a delayed strip still on its way must not run on a hiding panel.
        remainingGlide += 1
        gliding = false
        model.strip.rest(at: 1, style: model.strip.style)
        timer?.invalidate()
        timer = nil
        stopMonitors()
        currentAction = nil
        buttonActive = false
        publishButtonFrame()
        guard let panel, panel.isVisible else { return }
        setVisible(false)
        let mine = showings
        // Closes after the .2 s exit unless something new came in meanwhile.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.reduceMotion ? 20 : 220))
            guard let self, self.showings == mine else { return }
            self.panel?.orderOut(nil)
        }
    }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func setVisible(_ visible: Bool) {
        if Self.reduceMotion {
            withAnimation(.linear(duration: 0.01)) { model.visible = visible }
        } else if visible {
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.55)) { model.visible = true }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { model.visible = false }
        }
    }

    // MARK: - Lifetime

    /// Keys, clicks and scrolls, in other apps and in Perekey's own windows (the
    /// onboarding demo). Installed only while a hint shows or waits. Nothing
    /// about a key is read but whether it is the user's own.
    private func startMonitors() {
        guard monitors.isEmpty else { return }
        let actions: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: actions) { [weak self] event in
                MainActor.assumeIsolated { self?.userDid(event) }
            },
            NSEvent.addLocalMonitorForEvents(matching: actions) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // The hint's own buttons.
                    if event.type == .keyDown || event.window !== self.panel { self.userDid(event) }
                }
                return event
            },
        ].compactMap(\.self)
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func userDid(_ event: NSEvent) {
        // The key that caused the hint can arrive here after it.
        guard event.timestamp > askedAt else { return }
        switch event.type {
        case .keyDown:
            // Perekey's own retype is no typing of the user's. The replay of a key
            // held back during it is; one replayed before this hint is older than it.
            if let cgEvent = event.cgEvent,
               let mark = SyntheticMark(userData: cgEvent.getIntegerValueField(.eventSourceUserData)),
               mark != .replayed { return }
            if pause?.typed(at: Self.now) == true { return }
        case .scrollWheel:
            guard scroll.moved(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                               precise: event.hasPreciseScrollingDeltas) else { return }
        default:
            break
        }
        close()
    }

    private func startTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.tick, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        // `.common`: an open menu or a drag in Perekey must not stop the clock.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func step() {
        let now = Self.now
        lifetime.setHovering(hover.isHovering(pointer: NSEvent.mouseLocation, bubble: bubbleScreen), at: now)
        if !locating, lifetime.isExpired(at: now) { close() }
    }

    private func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func makePanel() -> HintPanel {
        let view = HintView(model: model, action: { [weak self] in
            guard let self else { return }
            let action = self.currentAction
            self.press {
                self.hide()
                action?()
            }
        }, explain: { [weak self] in self?.explain() }, alwaysFix: { [weak self] in self?.press(self?.alwaysFixAction) },
        answer: { [weak self] choice in
            guard let self else { return }
            let action = self.answerAction
            self.press {
                self.hide()
                action?(choice)
            }
        }, forget: { [weak self] in self?.press(self?.forgetAction) })
        return HintPanel(rootView: view, model: model)
    }
}

/// Hosting view that passes every click through except over the button.
private final class HintHostingView: NSHostingView<HintView> {
    var model: HintModel?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let model, !model.gliding else { return nil }
        let local = convert(point, from: superview)
        let y = isFlipped ? local.y : bounds.height - local.y
        guard model.buttonFrame.contains(CGPoint(x: local.x, y: y)) else { return nil }
        return super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class HintPanel: NSPanel {
    let hostingView: HintHostingView

    init(rootView: HintView, model: HintModel) {
        hostingView = HintHostingView(rootView: rootView)
        hostingView.model = model
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        contentView = hostingView
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
