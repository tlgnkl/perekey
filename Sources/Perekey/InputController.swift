// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Observation
import os
import PerekeyCore
import PerekeyInput
#if PEREKEY_VOICE
import PerekeyVoiceCore
#endif

/// Connects the event engine to the rest of the app: layouts, settings, the
/// pause reasons, focus and Secure Input, sleep and session changes.
///
/// Runs on the main thread. The engine runs on its own tap thread; this class
/// talks to it only through `InputEngine.send(_:)` and `EngineMessage`.
@MainActor
@Observable
final class InputController {
    /// Until the engine reports, the system's own answer: no warning flashes at launch with access.
    private(set) var tapState: TapState = AXIsProcessTrusted() ? .running : .waitingForAccess

    /// Whether Perekey has Accessibility access, as far as the taps say: the
    /// one answer for Settings, the menu and the menu bar item. The engine
    /// retries once per second, so it follows a grant at once; a revoke is
    /// found by `checkAccess`.
    var hasAccess: Bool { tapState != .waitingForAccess }

    /// Follows the frontmost app and its mode. The autoswitch decision reads
    /// `appModes.mode`: `.auto` fixes by itself, `.manualOnly` only on command,
    /// `.off` never (shortcuts are already off then, see `effectiveSettings`).
    let appModes: AppModeController
    /// Language counts per app and site; the prior of the one in front goes to the tap.
    let languages: LanguageStatsStore
    /// «Мои слова»: the words the user often types, as keyed fingerprints.
    let personal: PersonalLexiconStore
    /// The setting, the snapshot for the tap and the retries of the key: all in `PersonalLexiconWiring`.
    @ObservationIgnored private var personalWiring: PersonalLexiconWiring!

    @ObservationIgnored private let sources: InputSources
    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let pause: PauseState
    @ObservationIgnored private let secureInput = SecureInputMonitor()
    @ObservationIgnored private var engine: InputEngine!
    @ObservationIgnored private var focus: FocusObserver!
    @ObservationIgnored private var selection: SelectionReader!
    @ObservationIgnored private var plainPaste: PlainPaste!
    #if PEREKEY_VOICE
    /// Pastes dictated text: the same `PlainPaste` as "Paste without
    /// formatting", so both keep one saved pasteboard.
    @ObservationIgnored private(set) var textPaster: TextPaster!
    /// Secure Input rules for a dictation session.
    @ObservationIgnored private(set) var dictationSecureInput: DictationSecureInput!
    #endif
    @ObservationIgnored private var lastSettings: PerekeyCore.Settings
    /// The languages the classifier was loaded for, and its model.
    @ObservationIgnored private var modelLanguages: Set<String> = []
    @ObservationIgnored private var model: LanguageModel?
    @ObservationIgnored private var tokens: [(NotificationCenter, any NSObjectProtocol)] = []
    /// The delayed checks after an access notification, and the periodic one.
    @ObservationIgnored private var accessRechecks: Task<Void, Never>?
    @ObservationIgnored private var accessPoll: Task<Void, Never>?
    /// The second focus read after Secure Input ended. One at a time, and
    /// dropped on an app switch: a new one replaces the old.
    @ObservationIgnored private var focusRecheck: Task<Void, Never>?
    /// The reads of Secure Input after a focus change: an app turns it on a moment after
    /// its field takes the focus. A new focus replaces the old reads.
    @ObservationIgnored private var secureRecheck: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "app.perekey", category: "input")
    @ObservationIgnored private let hint = HintController()
    /// The correction the hint shows, so a late undo of an older one leaves it.
    @ObservationIgnored private var shownCorrection: UInt32?

    /// An automatic switch was posted. The caret hint is shown already; this
    /// is for anyone else who cares.
    @ObservationIgnored var onCorrection: ((Correction) -> Void)?
    /// The correction with this `seq` was undone.
    @ObservationIgnored var onCorrectionUndone: ((UInt32) -> Void)?
    /// The user retyped by hand (a shortcut or a selection). Carries no text.
    @ObservationIgnored var onManualRetype: (() -> Void)?
    /// Accessibility was revoked while the taps ran. Nothing asks the system
    /// by itself any more, so someone has to tell the user.
    @ObservationIgnored var onAccessLost: (() -> Void)?
    /// A word reached its threshold (`WordRules.count`): ask «Больше не
    /// менять?» and pass the answer to `answer(_:_:)`. Without it the hint
    /// asks (`ask`).
    @ObservationIgnored var onLearningQuestion: ((LearningQuestion) -> Void)?
    /// A learned word was retyped by hand and forgotten (`WordRules.unlearn`).
    @ObservationIgnored var onUnlearned: ((Unlearned) -> Void)?
    /// The shadow journal of learning, written on the main thread: undos are rare.
    @ObservationIgnored private let learningJournal = LearningJournalFile()
    /// The undos and retypes that say a personal word is not the user's after all.
    @ObservationIgnored private var personalSignals = PersonalSignals()
    /// Corrections of the onboarding demo, by `seq`: they count for nothing,
    /// neither the menu's list nor the statistics, nor their undo.
    @ObservationIgnored private var demoCorrections = Set<UInt32>()
    #if PEREKEY_VOICE
    /// The dictation settings (voice.json): the tap gets their trigger.
    @ObservationIgnored var voiceSettings = VoiceSettings() {
        didSet { pushSettings() }
    }

    /// The voice trigger fired.
    @ObservationIgnored var onVoice: ((VoiceSignal) -> Void)?
    #endif

    #if PEREKEY_RECORD
    /// What the typing recording is doing; nil when it is off.
    @ObservationIgnored var onRecordingStatus: ((TypingRecordingStatus?) -> Void)?
    #endif

    init(sources: InputSources, store: SettingsStore, pause: PauseState,
         languages: LanguageStatsStore = LanguageStatsStore(), personal: PersonalLexiconStore? = nil)
    {
        self.sources = sources
        self.store = store
        self.pause = pause
        self.languages = languages
        #if PEREKEY_RECORD
        // The typing recording's build has no real key and no working fingerprints: the store works under a
        // key of the run, in memory. The recording holds that session key and the fingerprints of the words
        // under it (`wordsKept`, `personalLexiconChanged`); the text of the typing is in it anyway.
        let sessionOnly = true
        #else
        let sessionOnly = false
        #endif
        // The profile is read here, once, as it is at launch; the store is the only one that knows it afterwards.
        self.personal = personal ?? PersonalLexiconStore(
            keys: KeychainLexiconKeyStore(), today: { InputController.day(of: Date()) },
            allowed: !ManagedPreferences.read().personalWordsDisabled, sessionOnly: sessionOnly)
        appModes = AppModeController(sources: sources, store: store, pause: pause)
        lastSettings = store.snapshot
        lastSettings = effectiveSettings

        plainPaste = PlainPaste { [weak self] in
            PlainPaste.postCommandV(keyCode: self?.keyCode(typing: "v", fallback: 9) ?? 9) // kVK_ANSI_V
        }
        #if PEREKEY_VOICE
        // The tap forgets the word it saw: autoswitching must not retype what
        // was just pasted.
        // While dictation types, the tap judges no key and stops it at the user's first.
        textPaster = TextPaster(plainPaste: plainPaste, tapRunning: { [weak self] in self?.tapState == .running },
                                typingChanged: { [weak self] typing in
            if typing { self?.engine.send(.inputLost) }
            self?.engine.send(.dictationTyping(typing))
        }, afterPaste: { [weak self] in self?.engine.send(.inputLost) })
        dictationSecureInput = DictationSecureInput(monitor: secureInput)
        #endif

        let textProbe = TextProbe()
        selection = SelectionReader(probe: textProbe)
        // Memory-mapped, so loading is quick; without a model there is no
        // automatic switching and the reason is in the log. Only the
        // languages of the installed layouts are mapped.
        modelLanguages = ModelStore.languages(of: sources.layouts)
        model = ModelStore.model(languages: modelLanguages)
        let classifier = model.map { Classifier(model: $0) }
        var machine = InputMachine(settings: lastSettings, layouts: sources.layouts,
                                   currentLayout: sources.currentLayout, classifier: classifier)
        _ = machine.handle(.appModeChanged(appModes.mode))
        engine = InputEngine(machine: machine, textProbe: textProbe) { [weak self] message in self?.receive(message) }

        let engine = engine!
        hint.onButtonFrame = { engine.setHintButtonFrame($0) }
        sources.onLayoutsChanged = { [weak self] layouts in
            engine.send(.layoutsChanged(layouts))
            self?.loadModel(for: layouts)
        }
        sources.onCurrentChanged = { engine.send(.layoutChanged($0)) }
        store.onChange = { [weak self] in self?.pushSettings() }

        focus = FocusObserver { [weak self] focus, change in
            // Called on the accessibility thread.
            engine.send(.focusChanged(focus, change))
            Task { @MainActor in
                pause.setPasswordField(focus.isKnown && focus.isSecureField)
                self?.readSecureInputAfterFocus()
            }
        }
        secureInput.onChange = { [secureInput, weak self] isOn in
            self?.log.debug("Secure Input changed: \(isOn, privacy: .public)")
            pause.setSecureInput(isOn, owner: secureInput.ownerName)
            // The tap learns it from a key; a window that opens on a password field has none yet.
            engine.secureInputObserved(isOn)
            // Secure Input ends when the caret leaves a password field. If the
            // app's focus notification was lost, this read finds the new field
            // (a second one covers an app that updates AX a moment later).
            guard !isOn else { return }
            guard let self else { return }
            focus.refresh()
            focusRecheck?.cancel()
            focusRecheck = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                self?.focus.refresh()
            }
        }
        pause.setSecureInput(secureInput.isOn, owner: secureInput.ownerName)

        // Candidates go 30 days after their last counted undo, also while Perekey was not running.
        if !store.settings.words.candidates.isEmpty {
            store.update { $0.words.expireCandidates(at: Date().timeIntervalSince1970) }
        }
        observeSystem()
        observePause()
        observeAppMode()
        engine.start()
        // After start: before it the tap thread has no run loop, and the
        // context of the first app would be dropped.
        observeLanguageContext()
        personalWiring = PersonalLexiconWiring(store: self.personal) { engine.send(.personalLexiconChanged($0)) }
        personalWiring.observe()
        applyPersonalWords()
        focus.start()
    }

    #if PEREKEY_RECORD
    /// The typing recording of the dev build (`SessionRecording`).
    func startRecording(_ recorder: SessionRecorder, excludedApps: Set<String>) {
        engine.startRecording(recorder, excludedApps: excludedApps)
    }

    func stopRecording() {
        engine.stopRecording()
    }

    func setRecordingExclusions(_ apps: Set<String>) {
        engine.setRecordingExclusions(apps)
    }

    func eraseRecordings(_ recorder: SessionRecorder) {
        engine.eraseRecordings(recorder)
    }

    /// Writes the rest of the recording and closes its file, then returns (quit).
    func finishRecording() {
        engine.finishRecording()
    }
    #endif

    /// Maps the files of languages that came with new layouts and lets the
    /// files of removed ones go: the tap drops its classifier for the new one.
    private func loadModel(for layouts: [LayoutMap]) {
        let languages = ModelStore.languages(of: layouts)
        guard languages != modelLanguages else { return }
        modelLanguages = languages
        model = ModelStore.model(languages: languages, reusing: model)
        engine.send(.classifierChanged(model.map { Classifier(model: $0) }))
    }

    /// The settings the tap uses: no shortcuts while the user records one, or
    /// while Perekey is paused by the user or for this app.
    private var effectiveSettings: PerekeyCore.Settings {
        #if PEREKEY_VOICE
        var settings = store.settings.snapshot(voice: voiceSettings)
        #else
        var settings = store.snapshot
        #endif
        let appOff: Bool = if case .appOff = pause.current { true } else { false }
        if store.isRecording || pause.isTimedPauseActive || appOff {
            settings.hotkeys = []
        }
        // The recorder takes every key, the voice trigger's too. A pause of
        // Perekey, for all apps or one, leaves dictation on: it is a feature
        // of its own, with app rules of its own to come.
        if store.isRecording { settings.voice = nil }
        return settings
    }

    /// The words the voice dictionary names as the user's own: «Мои слова»
    /// takes them as accepted while it is on (`PersonalLexiconWiring.sharedWordsChanged`).
    /// The fingerprints are made by the store, on this thread.
    func sharedWordsChanged(_ words: [String]) {
        personalWiring?.sharedWordsChanged(words)
    }

    /// The switch «Мои слова» goes to the store, which reaches the key and
    /// the file only while it is on, and the tap gets its snapshot from there.
    private func applyPersonalWords() {
        personalWiring?.settingsChanged(personalWords: store.settings.personalWords)
    }

    private func pushSettings() {
        applyPersonalWords()
        let settings = effectiveSettings
        guard settings != lastSettings else { return }
        lastSettings = settings
        engine.send(.settingsChanged(settings))
    }

    private func observePause() {
        withObservationTracking {
            _ = pause.current
            _ = pause.isTimedPauseActive
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.pushSettings()
                self?.observePause()
            }
        }
    }

    /// The frontmost app's mode goes to the tap: only `.auto` switches by itself.
    private func observeAppMode() {
        let mode = withObservationTracking {
            appModes.mode
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAppMode() }
        }
        engine.send(.appModeChanged(mode))
    }

    /// The app and site in front go to the tap with the prior of their
    /// counts; again whenever the counts change.
    private func observeLanguageContext() {
        let context = withObservationTracking {
            languageContext
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeLanguageContext() }
        }
        engine.send(.languageContextChanged(context))
    }

    private var languageContext: LanguageContext {
        // The onboarding demo types its own words: they count for no app.
        guard !appModes.isDemoFront, let app = appModes.frontmost?.bundleID else {
            return LanguageContext(generation: languages.stats.generation)
        }
        let site = SiteObserver.browserBundleIDs.contains(app) ? appModes.frontHost : nil
        return languages.context(app: app, site: site)
    }

    /// Perekey's menu opened or closed. Its panel takes the keys even while
    /// another app is in front; the machine must not judge them as typing.
    func ownMenuChanged(_ isOpen: Bool) {
        engine.send(.ownMenuChanged(isOpen))
    }

    #if PEREKEY_VOICE
    /// A dictation session started or ended: Esc cancels it while on.
    func voiceSessionChanged(_ on: Bool) {
        engine.send(.voiceSession(on))
    }

    /// The hold trigger's keys were found up without their key up.
    func voiceHoldLost() {
        engine.send(.voiceHoldLost)
    }

    /// After dictated text went in: the layout of the phrase's main language.
    func selectLayout(afterDictating text: String) {
        guard let id = DictationLanguage.layout(after: text, layouts: sources.layouts, current: sources.currentLayout,
                                                model: model)
        else { return }
        _ = sources.select(id)
    }

    /// What the dictation's language hint reads for text going into `app`:
    /// the language most typed there, the language of the layout selected
    /// now, and a check of the language a text is written in.
    func dictationLanguageSigns(app: String) -> DictationLanguageSigns {
        let layouts = sources.layouts
        let model = model
        return DictationLanguageSigns(
            appLanguage: languages.dominantLanguage(app: app),
            layoutLanguage: layouts.first { $0.id == sources.currentLayout }?.language,
            dominant: { DictationLanguage.dominant(in: $0, layouts: layouts, model: model) })
    }
    #endif

    /// Undoes the automatic switch the hint shows, as its Undo button does.
    func undoLastCorrection() {
        guard let shownCorrection else { return }
        engine.undoLastCorrection(seq: shownCorrection)
    }

    private func receive(_ message: EngineMessage) {
        switch message {
        case let .tapState(state):
            let lost = tapState == .running && state == .waitingForAccess
            tapState = state
            if lost { onAccessLost?() }
        case let .select(id, then):
            // Without a retype it is a layout shortcut; a retype has its own sound.
            if then == nil { SystemSounds.play(store.settings.layoutSound) }
            let selected = sources.select(id)
            guard let then else { break }
            guard selected else {
                log.error("Cannot select \(id.rawValue, privacy: .public); retype cancelled")
                engine.cancel(then)
                break
            }
            // Selecting the layout that is already current sends no
            // notification, and the fence would wait its full timeout.
            if LayoutReader.currentLayoutID() == id { engine.send(.layoutChanged(id)) }
            engine.post(then)
        #if PEREKEY_RECORD
        case let .recordingStatus(status):
            onRecordingStatus?(status)
        #endif
        case let .autoswitchChanged(on):
            store.update { $0.autoswitch = on }
        case let .refused(refusal):
            log.info("Retype refused: \(String(describing: refusal), privacy: .public)")
        case let .convertSelection(seq):
            let reader = selection!
            let engine = engine!
            let copyKey = keyCode(typing: "c", fallback: 8) // kVK_ANSI_C
            Task {
                let read = await reader.read(seq: seq, copyKeyCode: copyKey)
                engine.send(.selectionRead(seq: seq, text: read.text, viaAccessibility: read.viaAccessibility))
            }
        case .secureInputChanged:
            secureInput.refresh()
        case .pastePlain:
            plainPaste.paste()
        case let .typedSeen(seq):
            #if PEREKEY_VOICE
            textPaster.typedSeen(seq: seq)
            #else
            _ = seq
            #endif
        case .typingInterrupted:
            #if PEREKEY_VOICE
            textPaster.typingInterrupted()
            #endif
        case let .voice(signal):
            #if PEREKEY_VOICE
            onVoice?(signal)
            #else
            // Without the voice build the snapshot has no voice trigger, and
            // the tap never sends this.
            _ = signal
            #endif
        case let .retyped(original, text, origin, decision, app):
            SystemSounds.play(store.settings.correctionSound)
            // An automatic switch has its own hint, from `corrected`; an undo hides it.
            if manualAction(of: origin) != nil, !isDemo(original, text) {
                // A word of the lexicon retyped by hand into another layout was no word of the user's.
                if let word = PersonalWordRef(retyped: original, decision: decision) { personal.withdraw(word) }
                onManualRetype?()
                if manualAction(of: origin)?.action == .convertLastWord { unlearn(original, text, app: app) }
            }
            if let manual = manualAction(of: origin), store.settings.caretHint.shows(automatic: false),
               original != text
            {
                var why: HintWhy?
                if let decision {
                    let explanation = Explanation(decision: decision, typed: original, other: text)
                    why = HintWhy(title: ExplanationText.title(switched: explanation.switched),
                                  lines: ExplanationText.lines(explanation))
                }
                var onAlwaysFix: (() -> Void)?
                if let decision, offersAlwaysFix(decision, original: original, text: text) {
                    onAlwaysFix = { [weak self] in self?.confirmAlwaysFix(text, typed: original) }
                }
                hint.showRetyped(original: original, word: text,
                                 shortcut: manual.onSelection ? nil : shortcut(of: manual.action), why: why,
                                 onAlwaysFix: onAlwaysFix)
                shownCorrection = nil
            }
        case let .corrected(correction):
            if !store.settings.caretHint.shows(automatic: true) {
                // Hint off: Backspace still undoes it.
            } else if correction.undoable {
                shownCorrection = correction.seq
                let engine = engine!
                let seq = correction.seq
                // A switch made because the word is a personal one says so, and offers to forget it.
                var onForget: (() -> Void)?
                if let word = PersonalWordRef(switchedTo: correction) {
                    onForget = { [weak self] in
                        guard let self else { return }
                        // A word of the voice dictionary stays while its record does: the hint says where to delete it.
                        if personal.forget(word) == .sharedWord {
                            hint.showSharedWord()
                        } else {
                            hint.hide()
                        }
                    }
                }
                // The button undoes this correction only, never a newer one.
                hint.show(original: correction.original, replacement: correction.replacement, onForget: onForget) {
                    engine.undoLastCorrection(seq: seq)
                }
            } else {
                // An older hint, its Undo or a manual retype's buttons, would
                // do nothing useful now: take it away.
                shownCorrection = nil
                hint.hide()
            }
            if isDemo(correction.original, correction.replacement) {
                demoCorrections.insert(correction.seq)
            } else {
                personalSignals.corrected(correction)
                onCorrection?(correction)
            }
        case let .correctionUndone(seq):
            personalSignals.undone(seq: seq)
            if shownCorrection == seq {
                shownCorrection = nil
                hint.hide()
            }
            if demoCorrections.remove(seq) == nil { onCorrectionUndone?(seq) }
        case let .correctionUndoFailed(seq):
            // The caret moved away from the word; the text stays as it is.
            log.info("Undo of correction \(seq, privacy: .public) cancelled by the caret check")
            if shownCorrection == seq {
                shownCorrection = nil
                hint.hide()
            }
        case let .undoSettled(report):
            if let word = personalSignals.settled(report) { personal.withdraw(word) }
            countUndo(report)
        case let .alwaysFixWithdrawn(word):
            store.update { $0.words.stopFixing(word) }
            // After the `correctionUndone` of the same undo, which hid the old hint.
            if store.settings.caretHint != .off { hint.showAlwaysFixWithdrawn(word: word) }
        case .capsLockOff:
            CapsLockState.turnOff()
        case let .languagesCounted(tally):
            // The demo's words count for no app, whatever the context said.
            if !appModes.isDemoFront { languages.record(tally) }
        case let .wordsKept(tally):
            // The demo's words count for no lexicon; its buffer goes back all the same.
            engine.send(.personalRoomReturned(personal.record(tally, counting: !appModes.isDemoFront)))
        case let .personalRoomsWanted(count):
            for _ in 0..<count { engine.send(.personalRoomReturned(PersonalRoom())) }
        case .personalLexiconReleased:
            // The old lexicon is freed here, as the message goes: nothing else to do.
            break
        }
    }

    /// Counts an undone correction towards learning its word; at the threshold
    /// the word is learned or asked about (docs/classifier.md, «Обучение»).
    private func countUndo(_ report: UndoReport) {
        // The onboarding demo undoes «ghbdtn» on purpose: that teaches nothing.
        guard !(appModes.isDemoFront && AppModeController.isDemoWord(report.word)) else { return }
        let now = Date()
        let readings = WordRules.readings(of: report.word, in: sources.layouts)
        var step = LearningStep(outcome: .off, oldRule: .nothing)
        let before = wordsBeforeLearning(at: now)
        store.update {
            step = $0.words.count(report, at: now.timeIntervalSince1970, day: Self.day(of: now), readings: readings)
        }
        journal(LearningJournal.Entry(undo: report, step: step, at: now.timeIntervalSince1970))
        if let learned = step.learned { return confirmLearned(learned, taughtIn: report.app, before: before) }
        guard let question = step.question else { return }
        if let onLearningQuestion { onLearningQuestion(question) } else { ask(question) }
    }

    /// Asks at the caret: «Stop changing “word”? Only here · Everywhere · No».
    /// With the hint off nothing is asked and the word stays a candidate, to
    /// be answered in Settings → Words. A hint that closes unanswered leaves
    /// the candidate too; the next counted undo asks again.
    private func ask(_ question: LearningQuestion) {
        guard store.settings.caretHint != .off else { return }
        hint.showQuestion(word: question.word, choices: question.choices) { [weak self] choice in
            self?.confirm(question, choice)
        }
    }

    /// The press on the question: record it, and confirm with «Forget» when the word was learned.
    func confirm(_ question: LearningQuestion, _ choice: LearningAnswer) {
        let before = wordsBeforeLearning(at: Date())
        guard let learned = answer(question, choice) else { return }
        confirmLearned(learned, taughtIn: question.app, before: before)
    }

    /// The word lists to go back to if «Forget» takes a learning back; the expired candidates are not among them.
    private func wordsBeforeLearning(at now: Date) -> WordRules {
        var words = store.settings.words
        words.expireCandidates(at: now.timeIntervalSince1970)
        return words
    }

    /// «Remembered “word” · Forget». With the hint off the word is learned in
    /// silence: Settings → Words lists it.
    private func confirmLearned(_ learned: LearnedWord, taughtIn app: String?, before: WordRules) {
        guard store.settings.caretHint != .off else { return }
        hint.showLearned(word: learned.word) { [weak self] in
            self?.takeBack(learned, taughtIn: app, before: before)
            self?.hint.hide()
        }
    }

    /// «Forget» on the hint (`WordRules.takeBack`). The journal gets the entry removed, if it was still there.
    private func takeBack(_ learned: LearnedWord, taughtIn app: String?, before: WordRules) {
        var removed: LearnedWord?
        store.update { removed = $0.words.takeBack(learned, taughtIn: app, before: before) }
        guard let removed else { return }
        journal(LearningJournal.Entry(forgot: removed, at: Date().timeIntervalSince1970))
    }

    /// The user's answer to a `LearningQuestion`. Returns the word learned, if any.
    @discardableResult
    func answer(_ question: LearningQuestion, _ answer: LearningAnswer) -> LearnedWord? {
        let now = Date().timeIntervalSince1970
        let readings = WordRules.readings(of: question.word, in: sources.layouts)
        var learned: LearnedWord?
        store.update { learned = $0.words.answer(question, answer, at: now, readings: readings) }
        journal(LearningJournal.Entry(answer: answer, to: question, learned: learned, at: now))
        return learned
    }

    /// A retype by hand of a learned word into the other layout: the
    /// correction was right after all, so the word is forgotten where it was
    /// learned for this app. `app` is the focus the machine saw, as for the undos.
    private func unlearn(_ original: String, _ text: String, app: String?) {
        guard !isDemo(original, text) else { return }
        let before = store.settings.words.learned
        var unlearned: Unlearned?
        store.update { unlearned = $0.words.unlearn(typed: original, retyped: text, app: app) }
        guard let unlearned else { return }
        let learnedTime = before.first { $0.word == unlearned.word && $0.app == unlearned.app }?.lastUndoneAt
        journal(LearningJournal.Entry(unlearned: unlearned, app: app, learnedTime: learnedTime,
                                      at: Date().timeIntervalSince1970))
        onUnlearned?(unlearned)
    }

    private func journal(_ entry: LearningJournal.Entry) {
        do {
            try learningJournal.append(entry)
        } catch {
            log.error("Learning journal not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The calendar day of `date` in this time zone, counted from 1970, for
    /// the evidence of an undo on another day (`LearningCandidate.lastCountedDay`).
    static func day(of date: Date) -> Int {
        let local = date.timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT(for: date))
        return Int((local / 86_400).rounded(.down))
    }

    /// Puts a word on "Всегда исправлять": from now on it switches at the
    /// word end whatever the score, unless a guard keeps it. `word` is the
    /// form it should come out in, `typed` what the user typed (a learned
    /// copy of it, or of another reading in the installed layouts, is forgotten). For the hint after a manual retype, when
    /// `WordRules.offerAlwaysFix` says so. Returns false when the word is
    /// invalid, already there, or on "Не трогать: мои".
    @discardableResult
    func alwaysFix(_ word: String, typed: String? = nil) -> Bool {
        var added = false
        let readings = WordRules.readings(of: word, in: sources.layouts)
        store.update { added = $0.words.alwaysFix(word, typed: typed, readings: readings) }
        return added
    }

    /// Whether the hint after this manual retype offers «Always fix»
    /// (`WordRules.offerAlwaysFix`): the word is on no list, in either reading.
    private func offersAlwaysFix(_ decision: Classifier.Decision, original: String, text: String) -> Bool {
        let words = store.settings.words
        let listed = words.section(of: original) != nil || words.section(of: text) != nil
        return WordRules.offerAlwaysFix(
            decision: decision,
            context: WordRules.OfferContext(autoswitch: store.settings.autoswitch, appMode: appModes.mode, listed: listed)
        )
    }

    /// «Always fix» was pressed: list the word and say so, with «Undo».
    private func confirmAlwaysFix(_ word: String, typed: String) {
        guard alwaysFix(word, typed: typed) else {
            hint.hide()
            return
        }
        hint.showAlwaysFixed(word: word) { [weak self] in
            guard let self else { return }
            store.update { $0.words.stopFixing(word) }
            if store.settings.caretHint != .off { hint.showAlwaysFixWithdrawn(word: word) }
        }
    }

    /// The onboarding demo's own words: they are corrected and undone for the
    /// show, and leave no trace in the lists of corrections or the counts.
    private func isDemo(_ typed: String, _ other: String) -> Bool {
        appModes.isDemoFront && (AppModeController.isDemoWord(typed) || AppModeController.isDemoWord(other))
    }

    private func manualAction(of origin: Retype.Origin) -> (action: HotkeyAction, onSelection: Bool)? {
        switch origin {
        case let .manual(action): (action, false)
        case let .manualSelection(action): (action, true)
        case .automatic, .undo: nil
        }
    }

    /// The user's own shortcut, as keycaps, to press again and put the word
    /// back. Only the retype of a word does that: the next press of the case
    /// shortcut changes the case again, and a selection is gone once typed over.
    private func shortcut(of action: HotkeyAction) -> String? {
        guard action == .convertLastWord, let trigger = store.settings.trigger(for: action) else { return nil }
        return TriggerText.keycaps(of: trigger).joined(separator: " ")
    }

    /// The key that types a shortcut letter such as "c" or "v": ⌘C and ⌘V are
    /// matched on the layout macOS uses for shortcuts, the current one if it
    /// types Latin letters, else a Latin one.
    private func keyCode(typing letter: Character, fallback: UInt16) -> UInt16 {
        let current = sources.layouts.first { $0.id == sources.currentLayout }
        for map in [current].compactMap({ $0 }) + sources.layouts {
            if let stroke = map.stroke(for: letter), stroke.modifiers.isEmpty { return stroke.keyCode }
        }
        return fallback
    }

    /// A focus change may come with Secure Input, which no key announces yet:
    /// read it now, and once more after the app had a moment to turn it on.
    /// `refresh` is cheap when nothing changed, and tells the engine when it did.
    private func readSecureInputAfterFocus() {
        log.debug("Secure Input after focus: monitor \(self.secureInput.isOn, privacy: .public), system \(SecureInput.isEnabled, privacy: .public)")
        secureInput.refresh()
        secureRecheck?.cancel()
        secureRecheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.secureInput.refresh()
        }
    }

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        let engine = engine!
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { action() }
            }
            tokens.append((center, token))
        }
        // A tap may come back disabled after sleep; it would silently turn
        // Perekey off. Check it and forget what was typed before.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification]
        {
            on(workspace, name) { engine.checkTaps() }
        }
        on(DistributedNotificationCenter.default(), PersonalLexiconWiring.screenUnlocked) { engine.checkTaps() }
        // The keychain may have been locked when «Мои слова» started: `PersonalLexiconWiring` asks for the
        // key again when the app is activated and when the screen is unlocked (the pane asks too, when it opens).
        // Leaving the session: let held keys go.
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { engine.send(.inputLost) }
        // Access can be revoked at any time. Three triggers, because none is sure:
        // the system's own (undocumented) notification, an app switch, and a slow poll.
        on(DistributedNotificationCenter.default(), Notification.Name("com.apple.accessibility.api")) { [weak self] in
            self?.accessMayHaveChanged()
        }
        on(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] in
            self?.focusRecheck?.cancel()
            self?.accessMayHaveChanged()
        }
        accessPoll = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(AccessPolicy.pollInterval))
                guard let self else { return }
                checkAccess()
            }
        }
    }

    /// `AXIsProcessTrusted` lags behind the switch in System Settings: check
    /// at once, and again after each of `AccessPolicy.recheckDelays`.
    private func accessMayHaveChanged() {
        checkAccess()
        accessRechecks?.cancel()
        accessRechecks = Task { @MainActor [weak self] in
            var waited = 0.0
            for delay in AccessPolicy.recheckDelays {
                try? await Task.sleep(for: .seconds(delay - waited))
                waited = delay
                guard !Task.isCancelled, let self else { return }
                checkAccess()
            }
        }
    }

    /// Never called from the tap callback: the answer is read on the main actor.
    private func checkAccess() {
        guard AccessPolicy.isRevoked(waitingForAccess: tapState == .waitingForAccess, trusted: AXIsProcessTrusted()) else { return }
        log.info("Accessibility revoked; waiting for it again")
        engine.accessRevoked()
    }
}
