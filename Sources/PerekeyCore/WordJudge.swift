// SPDX-License-Identifier: GPL-3.0-or-later

/// Decides what happens to the word being typed: automatic switching and the
/// word corrections. It answers with a decision; `InputMachine` carries it out.
///
/// **Automatic switching** (docs/classifier.md, «Автопереключение»). The key
/// that ends a word (space, sentence punctuation, Return, Tab) is held, the
/// word is judged by the `Classifier`, and on `.switch(to:)` the word is
/// retyped in the target layout. The held key and everything typed after it
/// come back as `.replayed` once the new layout has reached the app, so they
/// land in it: fast "ghbdtn vbh" gives "привет мир". Inside a word only an
/// impossible prefix ("ghb") switches early: the letters before it are
/// retyped and the key that made it impossible is held.
///
/// **The word-boundary pipeline** (docs/PLAN.md, «Этап 4»): first the layout
/// is decided, then the word in the layout decided for it goes through the
/// word corrections (`correctWord`). A typo in the wrong layout is fixed by
/// the one retype that switches the layout.
struct WordJudge: Sendable {
    /// Whether automatic switching may still act on the word being typed.
    enum Switching: Sendable, Equatable {
        case allowed
        /// Not for the rest of this word: the user undid a correction,
        /// retyped the word by hand, the correction was cancelled, or a
        /// switch inside the word decided it already.
        case suppressed
        /// Suppressed, and a switch inside this word was undone: learn the
        /// whole word at its end.
        case learnAtEnd
        /// Suppressed: a switch inside the word decided it (`insideWord`).
        /// Its end may still give marks back (`marksAfterSwitch`).
        case switchedInside
    }

    /// What to do at the key that ends the word.
    enum Ruling {
        /// Let the key through; the word stays as typed.
        case keep
        /// Let the key through and learn this word (`Effect.learned`): a
        /// switch inside it was undone.
        case learn(String)
        /// Let the key through and take this word off "Всегда исправлять"
        /// (`Effect.alwaysFixWithdrawn`): a switch inside it to the listed
        /// word was undone.
        case withdraw(String)
        /// Retype the word and hold the key.
        case retype(WordRetype)
    }

    /// An automatic correction of the word in the buffer.
    struct WordRetype {
        var keys: [Retype.Key]
        /// The text the retype replaces.
        var expected: String
        var deleteCount: Int
        var target: LayoutID
        /// What to report once posted. Its `correction.seq` is 0: the one
        /// who starts the retype numbers it.
        var pending: CorrectionUndo.Pending
        /// The keys of the word after the retype, when a word correction
        /// changed them; nil when they are the same keys in `target`.
        var word: [KeyStroke]?
        /// How many words of the buffer the retype replaces, the last one
        /// included: more than 1 for a `PhraseCorrectionStep`.
        var words = 1
        /// The key held for the retype: it comes back first after the fence.
        var held: Fence.Returning
        /// The buffer's last key is the held one (a switch inside the word):
        /// it leaves the buffer and comes back in the new layout.
        var dropsLastKey = false
        /// The classifier's decision on the word, nil when it did not run.
        var decision: Classifier.Decision?
    }

    /// A word-level correction of the word in its layout (`correctWord`).
    private struct WordFix {
        /// The keys that type the corrected word.
        var strokes: [KeyStroke]
        var kind: Correction.Kind
        /// The word was typed with Caps Lock on by mistake: turn it off.
        var capsLockOff = false
        /// The typo step changed the word: what it changed.
        var typoChange: TypoCorrector.Change?
    }

    /// Everything automatic switching needs, or nothing when it must not act.
    private struct AutoContext {
        var classifier: Classifier
        var typed: LayoutMap
        /// The layout the word goes to: the first candidate until the
        /// classifier picks one.
        var other: LayoutMap
        /// Every layout the word may go to, `other` first
        /// (`LayoutState.automaticCandidates`).
        var candidates: [LayoutMap]
    }

    /// What the checks on every key press read: plain values only, so
    /// asking them copies nothing (`mayJudge`, `mayActInsideWord`). The
    /// rest of the judge holds strings and tables, and a call on all of it
    /// could cost the copy of each.
    struct Gate: Sendable {
        var hasClassifier = false
        var hasTypoCorrector = false
        var appMode = AppMode.auto
        /// The word in the buffer was judged at a boundary and nothing was
        /// added since: "hello!" and then a space is not judged twice.
        /// Independent of `switching`: a suppressed word is still judged
        /// once, to learn it and to pass its language on.
        var judged = false
        var switching = Switching.allowed
        /// The slip guard (`Classifier.Options.typoWordRank`) is on.
        var slipGuard = false
        /// The slip guard held back a switch inside this word on the third or
        /// fourth key. Only then the switch inside the word looks at the fifth
        /// key too: it shows the word is no slip of a short word. Any other
        /// word has the window of three and four keys, as without the guard.
        var slipHeld = false

        /// The flags that let automatic switching act, without any lookup.
        func autoswitchMayAct(_ settings: Settings) -> Bool {
            settings.autoswitch && appMode == .auto && hasClassifier
        }

        /// The flags that let some word correction act, without any lookup.
        func wordFixMayAct(_ settings: Settings) -> Bool {
            appMode == .auto && hasClassifier
                && (settings.typoCorrection && hasTypoCorrector || settings.corrections.correctsWords)
        }

        /// Whether `key` may end a word `judge` acts on: the cheap checks,
        /// without any lookup in the model. Ask it before `judge`, whose
        /// arguments the caller may have to copy.
        func mayJudge(endedBy key: KeyEvent, held: UInt8, buffer: WordBuffer, layouts: LayoutState,
                      settings: Settings) -> Bool
        {
            guard autoswitchMayAct(settings) || wordFixMayAct(settings), !judged, let last = buffer.entries.last,
                  !last.isGap,
                  held & (ModifierKind.command.maskBit | ModifierKind.control.maskBit | ModifierKind.option.maskBit)
                  == 0
            else { return false }
            let stroke = KeyStroke(key.keyCode, LayoutModifiers(eventFlags: key.flags))
            guard let typed = layouts.currentMap else { return false }
            return WordJudge.endsLine(key) || stroke.keyCode == KeyCode.space
                || WordJudge.isPunctuation(stroke, in: typed) || WordJudge.typesSlash(stroke, in: typed)
        }

        /// Whether `insideWord` may act: the cheap checks, as `mayJudge`.
        func mayActInsideWord(buffer: WordBuffer, settings: Settings) -> Bool {
            let count = buffer.entries.count
            return (count == 3 || count == 4 || (count == 5 && slipGuard && slipHeld)) && autoswitchMayAct(settings) && switching == .allowed
                && buffer.entries.last?.isGap == false
        }
    }

    private(set) var gate = Gate()
    private(set) var classifier: Classifier? {
        didSet {
            gate.hasClassifier = classifier != nil
            gate.slipGuard = (classifier?.options.typoWordRank ?? 0) > 0
        }
    }
    /// Typo correction over the model of `classifier`; nil without a model.
    private var typoCorrector: TypoCorrector? {
        didSet { gate.hasTypoCorrector = typoCorrector != nil }
    }
    var appMode: AppMode {
        get { gate.appMode }
        set { gate.appMode = newValue }
    }
    /// The languages of the last judged words: context for the next one.
    private(set) var recent = RecentLanguages()
    /// The word being typed has its place in `recent` already: judging it
    /// again ("hello." and then a space) or undoing it replaces its language.
    private var languageRecorded = false
    /// The word being typed counts in `tally`: it was judged in the app of
    /// `languageContext`.
    private var languageCounted = false
    /// Words judged now count in `tally` (`inContextApp`, as of the last judgement).
    private var counting = false
    /// The app and site typing goes to, and the prior they give.
    private(set) var languageContext = LanguageContext()
    /// Words judged in `languageContext` since the last `takeTally()`.
    private var tally: [String: Int] = [:]
    /// How many words `tally` counts.
    private(set) var tallied = 0
    /// A tally goes out after this many words, or when the context changes.
    static let tallySize = 64

    /// The personal lexicon (`InputEvent.personalLexiconChanged`): looked up
    /// by the classifier, and the key the words kept are observed under.
    private(set) var personal = PersonalLexicon.off
    /// The word just ended, as the personal lexicon may learn it: it waits
    /// for the first letter of the next word, or is taken at once at a line
    /// end (`confirmObservation`). Backspace, an undo, a retype by hand, a
    /// click or a focus change drop it.
    private(set) var pendingObservation: PersonalObservation?
    /// Observations confirmed since the last batch (`takeKept()`). The buffer
    /// is made by the main thread with room for a whole batch
    /// (`PersonalRoom`): the tap thread allocates none, and a word finding no
    /// room is not observed (`confirmObservation`).
    private var kept: [PersonalObservation] = []
    /// The second buffer, empty, with its room. A batch leaves with its
    /// buffer (the effect owns it), and this one takes its place at once.
    /// The main thread returns an emptied buffer for the next spare
    /// (`personalRoomsWanted`, `InputEvent.personalRoomReturned`); until
    /// then there is none, and a batch that fills in the meantime leaves
    /// the filling slot empty.
    private var spare: [PersonalObservation] = []
    /// Room for a whole batch: it goes out at `tallySize` words, and the word
    /// that fills it may be confirmed in the same event.
    static let keptCapacity = tallySize + 1

    /// How many observations wait for the next batch.
    var keptCount: Int { kept.count }
    /// The room of the two buffers, for the test that no word grows one.
    var keptCapacity: Int { kept.capacity }
    var spareCapacity: Int { spare.capacity }
    /// The buffers themselves, for the test that none is replaced or copied
    /// (it compares their addresses).
    var keptStorage: [PersonalObservation] { kept }
    var spareStorage: [PersonalObservation] { spare }
    /// How many buffers the main thread owes: none while the lexicon is off.
    var personalRoomsWanted: Int {
        guard personal.isOn else { return 0 }
        return (kept.capacity < Self.keptCapacity ? 1 : 0) + (spare.capacity < Self.keptCapacity ? 1 : 0)
    }
    /// The observations waiting for the next batch, for `MachineSnapshot`.
    var keptObservations: [PersonalObservation] { kept }

    /// The language of the last judged word.
    var previousLanguage: String? { recent.latest }

    /// What the classifier is told about the next word. The app's prior
    /// only where the focus is in that app: not in Perekey's own windows,
    /// not in the moment the focus has moved and the context not yet.
    private func context(focus: Focus?, buffer: WordBuffer, layouts: LayoutState) -> Classifier.Context {
        var context = Classifier.Context(recent: recent, prior: inContextApp(focus) ? languageContext.prior : LanguagePrior(),
                                         personal: personal)
        // Read only by the rule of short words, and only while it is on.
        if classifier?.options.shortWordSentenceStart == true {
            context.startsSentence = sentenceStartOfWord(in: buffer)
                && !Self.isInitial(buffer.previousWord, layouts: layouts)
        }
        context.followsNumber = Self.isNumber(buffer.previousWord, layouts: layouts)
        // The word before is read for every context the classifier judges
        // with, the verdict's, the explanation's and the choice's alike, and
        // only while the limit is above 0.
        if let limit = classifier?.options.wordContextLimit, limit > 0 {
            context.previousWord = realWordBefore(buffer, layouts: layouts,
                                                  sentenceStart: sentenceStartOfWord(in: buffer))
        }
        return context
    }

    /// The context a manual retype ranks the readings of the word with:
    /// the one it had at its end, or the current one.
    func manualContext(focus: Focus?, buffer: WordBuffer, layouts: LayoutState) -> Classifier.Context {
        var context = judged ? contextAtJudge : context(focus: focus, buffer: buffer, layouts: layouts)
        context.mode = .manual
        return context
    }

    private func inContextApp(_ focus: Focus?) -> Bool {
        languageContext.app != nil && focus?.bundleID == languageContext.app
    }
    /// The word before the one being judged, for the typo corrector
    /// (`wordBefore(_:layouts:)`); only set while a judgement runs, and only
    /// when the corrector uses it. Nil between judgements: the judgement
    /// clears it on the way out and `forgetContext` clears it too, so no
    /// word before outlives the text it was read from.
    var previousForTypo: UInt64?
    /// The next word starts a sentence (after `. ! ?`, a line end or a focus
    /// change): a capital there is no name. Independent of the word itself.
    private(set) var sentenceStart = true
    /// What `sentenceStart` was before the period, `!` or `?` that ended the
    /// word in the buffer set it, and the number of keys the buffer had at
    /// that judgement. "привет." is judged at its period and again at the
    /// space after it; the period starts a sentence for the word after, not
    /// for the word itself, so the second judgement reads the word before
    /// as the first did (`sentenceStartOfWord(in:)`). Nil when no judgement
    /// of this word set it. Not part of `MachineSnapshot`: a machine made
    /// from a snapshot in the middle of such a word judges it with
    /// `sentenceStart`.
    private var sentenceStartBeforeMark: (value: Bool, entries: Int)?
    /// See `Gate.judged`.
    private(set) var judged: Bool {
        get { gate.judged }
        set { gate.judged = newValue }
    }
    /// The context the last judgement had (the words before it, the app's
    /// prior), so «why?» can ask again with the same one. Only read while
    /// `judged`.
    private(set) var contextAtJudge = Classifier.Context()
    private(set) var switching: Switching {
        get { gate.switching }
        set { gate.switching = newValue }
    }
    /// The layout the word was typed in before a switch inside it
    /// (`.switchedInside`).
    private var switchedFrom: LayoutID?
    /// How many words right before the one being typed the rule of short
    /// words kept in `shortKeptLayout`, the latest of them last: the words a
    /// switch of the next one may carry along (`carryShortWords`). Any
    /// other judgement, a sentence end, a word undone or retyped by hand, a
    /// layout chosen by the user and the caret leaving the text set it to 0.
    /// Not in `MachineSnapshot`: a machine restored from one (a replay, a
    /// session segment) starts with 0, so the first switch after the restore
    /// carries nothing. That is the safe side: one word retyped, not three.
    private var shortKept = 0
    private var shortKeptLayout: LayoutID?
    /// How many short words the switch inside the word being typed carried:
    /// a retype at its end that stands for that switch carries them too.
    private var carriedInside = 0
    /// Keep a `JudgeTrace` of every word (`InputMachine.tracesJudgements`).
    /// Off on the tap thread of the app: then no trace is made and nothing
    /// is classified twice.
    var tracing = false
    /// The last word traced, while `tracing`.
    private(set) var lastTrace: JudgeTrace?
    /// The word being typed has a trace already (a switch inside it, or its
    /// end before a letter was added): its end left alone makes no second one.
    private var wordTraced = false

    init(classifier: Classifier?) {
        setClassifier(classifier)
    }

    /// The languages the corrector fixes typos in; none without a model.
    var typoLanguages: Set<String> { typoCorrector?.options.languages ?? [] }

    mutating func setClassifier(_ newClassifier: Classifier?) {
        classifier = newClassifier
        typoCorrector = newClassifier.map { classifier in
            var options = TypoCorrector.Options()
            options.contextWeight = classifier.typoContextWeight
            return TypoCorrector(model: classifier.model, options: options)
        }
        recent.removeAll()
    }

    // MARK: - What happened to the word

    /// Whether a character is a letter. The Latin and Cyrillic ranges answer
    /// without the Unicode property table, whose lookup cost two per cent of
    /// the session in `perekey-bench`; any other scalar asks it.
    static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A: true
        // The Cyrillic block but its signs and combining marks, U+0482 to U+0489.
        case 0x400...0x481, 0x48A...0x4FF: true
        case 0x80...: scalar.properties.isAlphabetic
        default: false
        }
    }

    /// Whether a key of the word, read in the layout it was typed in, is a letter.
    static func hasLetter(_ entries: [WordBuffer.Entry], layouts: LayoutState) -> Bool {
        for entry in entries where !entry.isGap {
            if let scalar = layouts[entry.layout]?.text(for: entry.stroke)?.unicodeScalars.first, isLetter(scalar) {
                return true
            }
        }
        return false
    }

    /// A key that types a character went into the buffer. `startsWord`: it
    /// began a new word, and whatever was decided about the last one is over.
    ///
    /// The pending observation of the word before is taken by the first
    /// letter of the next word (plan 7.2, item 6). A digit or a mark that
    /// starts the next token leaves it waiting for that letter ("слово 5
    /// привет", "слово (привет"), and a character in the middle of a word
    /// drops it: what was observed is not the word that goes on. The machine
    /// works these two out only while an observation waits.
    /// - Parameters:
    ///   - confirms: the key is the first letter of the next word.
    ///   - drops: the key goes on with a word that has a letter already.
    mutating func typed(startsWord: Bool, confirms: Bool = false, drops: Bool = false) {
        if startsWord {
            carriedInside = 0
            sentenceStartBeforeMark = nil
            switching = .allowed
            gate.slipHeld = false
            languageRecorded = false
            wordTraced = false
        }
        if confirms {
            confirmObservation()
        } else if drops {
            pendingObservation = nil
        }
        judged = false
    }

    /// Return or Tab ended the line after a word judged at its space: the
    /// word the observation waits for will not come.
    mutating func lineEnded() {
        confirmObservation()
    }

    /// Backspace changed the word: judge it again at its end.
    mutating func deleted() {
        judged = false
        pendingObservation = nil
    }

    /// The key held by a correction at the word's end came back: the word it
    /// ended was judged already.
    mutating func boundaryReplayed() {
        judged = true
    }

    /// The user said which layout the word is in, or a correction of it was
    /// cancelled: leave the rest of it alone. This also drops a pending
    /// `.learnAtEnd`: a retype by hand after an undo inside the word
    /// contradicts the undo, so there is nothing to learn.
    mutating func leaveWordAlone() {
        switching = .suppressed
        pendingObservation = nil
        forgetShortWords()
        carriedInside = 0
    }

    /// A correction of the word was undone: the word is back in its layout.
    mutating func wordUndone() {
        switching = .suppressed
        judged = true
        pendingObservation = nil
        forgetShortWords()
        carriedInside = 0
    }

    /// The short words kept before the word being typed go with no switch
    /// of it: the user chose a layout, or the text before is not known.
    mutating func forgetShortWords() {
        shortKept = 0
        shortKeptLayout = nil
    }

    /// The undo of the word was posted: it is in `language`. Not before: a
    /// cancelled undo leaves the word as corrected, and its language with it.
    mutating func undoPosted(language: String?) {
        record(language)
    }

    /// The undo of a switch inside the word was posted: learn the word once
    /// it ends.
    mutating func learnAtWordEnd() {
        switching = .learnAtEnd
        pendingObservation = nil
    }

    /// Words judged since the last tally, by language.
    var tallyCounts: [String: Int] { tally }

    /// Goes on with the languages of another judge (`InputMachine.init(snapshot:)`).
    mutating func restore(languageContext: LanguageContext, recent: RecentLanguages, sentenceStart: Bool,
                          tally: [String: Int], tallied: Int, personal: PersonalLexicon,
                          kept: [PersonalObservation])
    {
        self.languageContext = languageContext
        self.recent = recent
        self.sentenceStart = sentenceStart
        self.tally = tally
        self.tallied = tallied
        setPersonalLexicon(personal)
        // A machine made from a snapshot is not the tap's: it runs in a
        // replay, and makes the filling buffer itself. The spare is asked of
        // the driver (`personalRoomsWanted`) as ever.
        guard personal.isOn, !kept.isEmpty else { return }
        var room = PersonalRoom().observations
        room.append(contentsOf: kept.prefix(room.capacity))
        self.kept = room
    }

    /// Whether the word in the buffer starts a sentence: `sentenceStart`, or
    /// what it was before the mark that ended this very word set it
    /// (`sentenceStartBeforeMark`). The mark is the last key in the buffer
    /// then, and the key after it (the space) is not in the buffer yet.
    private func sentenceStartOfWord(in buffer: WordBuffer) -> Bool {
        if let held = sentenceStartBeforeMark, sentenceStart, buffer.entries.count == held.entries + 1 {
            return held.value
        }
        return sentenceStart
    }

    /// The text before the caret is unknown now.
    mutating func forgetContext(newField: Bool) {
        sentenceStartBeforeMark = nil
        forgetShortWords()
        carriedInside = 0
        recent.removeAll()
        previousForTypo = nil
        languageRecorded = false
        pendingObservation = nil
        if newField { sentenceStart = true }
    }

    // MARK: - The personal lexicon

    /// A new snapshot of the personal lexicon. Observations made under
    /// another key or generation (an erase, the lexicon turned off) are
    /// dropped: the store would drop them anyway. Allocates nothing: the
    /// buffers come from the main thread (`takePersonalRoom`); turning the
    /// lexicon off lets go of them, a settings change and no word's path.
    mutating func setPersonalLexicon(_ lexicon: PersonalLexicon) {
        if lexicon.key != personal.key || lexicon.generation != personal.generation {
            kept.removeAll(keepingCapacity: true)
            pendingObservation = nil
        }
        personal = lexicon
        guard lexicon.isOn else {
            // Off keeps nothing, not even the room.
            kept = []
            spare = []
            return
        }
    }

    /// A buffer from the main thread: it becomes the filling one if that has
    /// no room, else the spare. An emptied buffer that has the room of a
    /// batch only; the lexicon being off, or both buffers being there, it is
    /// let go.
    mutating func takePersonalRoom(_ room: PersonalRoom) {
        guard personal.isOn, room.observations.isEmpty, room.observations.capacity >= Self.keptCapacity else { return }
        if kept.capacity < Self.keptCapacity {
            kept = room.observations
        } else if spare.capacity < Self.keptCapacity {
            spare = room.observations
        }
    }

    /// The pending observation stands: the next word started, or the line ended.
    private mutating func confirmObservation() {
        guard let observation = pendingObservation else { return }
        pendingObservation = nil
        // No room (a buffer is not back yet): the word is not observed. The
        // array never grows here.
        guard kept.count < kept.capacity else { return }
        kept.append(observation)
    }

    /// The confirmed observations as a batch, or nil when there are none.
    mutating func takeKept() -> PersonalTally? {
        guard !kept.isEmpty else { return nil }
        let tally = PersonalTally(observations: kept, generation: personal.generation)
        kept = spare
        spare = []
        return tally
    }

    /// Whether `correctWord` asks the typo corrector about a word in `map`
    /// (the typo step is on and `map`'s language has a corrector).
    private func askedTypo(in map: LayoutMap, layouts: LayoutState, settings: Settings) -> Bool {
        settings.typoCorrection && typoCorrector != nil && layouts.correctsTypos(map.id)
    }

    /// Observes the word just judged, read in `result`, if the lexicon is on
    /// and the word is a candidate (`Classifier.personalObservation`): it
    /// waits for the next word. Only where automatic switching could act
    /// and words count (`counting`): not in «manual only» or «off», not in a
    /// password field or on an unknown focus, not in Perekey's own windows.
    /// - Parameters:
    ///   - known: the fingerprint the classifier found the word under
    ///     in the lexicon (`Decision.typedPersonalWord`): the word counts
    ///     without a second look at its rival, its typo and its hash.
    ///   - typoAsked: the typo step asked the corrector about this word, with
    ///     these very arguments, and it corrected nothing: condition 6 holds
    ///     and the corrector is not asked again.
    private mutating func observe(_ strokes: some Collection<KeyStroke>, in result: LayoutMap,
                                  rivals: some Collection<LayoutMap>, classifier: Classifier, settings: Settings,
                                  known: UInt64? = nil, typoAsked: Bool = false, confirm: Bool)
    {
        guard personal.isOn, counting else { return }
        // The corrector is asked as `correctWord` asks it: with the word before.
        let typo = typoAsked ? nil : typoCorrector.map {
            TypoCheck(corrector: $0, sentenceStart: sentenceStart, previous: previousForTypo,
                      realWords: settings.corrections.realWords)
        }
        guard let observation = classifier.personalObservation(strokes, in: result, rivals: rivals,
                                                               personal: personal, typo: typo, known: known)
        else { return }
        pendingObservation = observation
        if confirm { confirmObservation() }
    }

    // MARK: - Languages of the words

    /// The user retyped the word into a layout of `language` by hand: the
    /// word is in it. The earlier words in another language of the same
    /// script, as Perekey judged them, no longer count: an explicit choice
    /// breaks a chain of wrong guesses (a Russian text taken for Ukrainian
    /// keeps leaning to Ukrainian). Words in another script stay, so a short
    /// word after an English word still sees the Russian sentence around it.
    mutating func languageChosen(_ language: String?) {
        forgetShortWords()
        record(language)
        // `record` put the chosen word first; the words before it stay or go.
        recent.dropLatest()
        if let language {
            recent.removeAll { earlier in
                guard let earlier, earlier != language else { return false }
                return !Classifier.switchesAutomatically(from: earlier, to: language)
            }
        } else {
            recent.removeAll()
        }
        recent.push(language)
    }

    /// The word being typed is in `language`, as far as Perekey can tell.
    private mutating func record(_ language: String?) {
        if languageRecorded {
            let old = recent.latest
            recent.replaceLatest(language)
            guard languageCounted, old != language else { return }
            if let old { tally[old, default: 0] -= 1 }
            if let language { tally[language, default: 0] += 1 }
        } else {
            recent.push(language)
            languageRecorded = true
            languageCounted = counting
            guard counting, let language else { return }
            tally[language, default: 0] += 1
            tallied += 1
        }
    }

    /// Typing goes to another app or site. Returns the tally of the one
    /// before, if it counted anything.
    mutating func languageContextChanged(_ context: LanguageContext) -> LanguageTally? {
        let last = takeTally()
        languageContext = context
        return last
    }

    /// The words counted since the last tally, or nil when there are none.
    mutating func takeTally() -> LanguageTally? {
        defer {
            tally = [:]
            tallied = 0
        }
        guard tally.contains(where: { $0.value != 0 }) else { return nil }
        return LanguageTally(app: languageContext.app, site: languageContext.site, words: tally,
                             generation: languageContext.generation)
    }

    // MARK: - At the word's end

    /// At a key that ends the word: whether to retype the word and hold the key.
    mutating func judge(endedBy key: KeyEvent, held: UInt8, buffer: WordBuffer, layouts: LayoutState,
                        settings: Settings, focus: Focus?, secureInput: Bool) -> Ruling
    {
        guard gate.mayJudge(endedBy: key, held: held, buffer: buffer, layouts: layouts, settings: settings),
              let last = buffer.entries.last, let typed = layouts.currentMap
        else { return .keep }
        let endsLine = Self.endsLine(key)
        let stroke = KeyStroke(key.keyCode, LayoutModifiers(eventFlags: key.flags))
        let auto = autoContext(layouts: layouts, settings: settings, focus: focus, secureInput: secureInput)
        let typo = typoLayout(layouts: layouts, settings: settings, focus: focus, secureInput: secureInput)
        guard auto != nil || typo != nil else {
            if tracing, endsLine || stroke.keyCode == KeyCode.space {
                trace(.notJudged(skip(layouts: layouts, settings: settings, focus: focus, secureInput: secureInput)),
                      buffer, layouts: layouts, context: nil, decision: nil, focus: focus)
            }
            return .keep
        }
        // Russian letters sit on punctuation keys: the other layout says
        // whether the key ends the word.
        let other = auto?.other ?? layouts.current.flatMap { layouts.counterpart(of: $0) }.flatMap { layouts[$0] }
            ?? typed
        // A part of a token is cut off only for automatic switching: without
        // it the retype shortcut weighs the token whole (`ManualActions.lastPart`).
        let endsPart = auto.map { Self.endsPart(stroke, buffer.entries, typed: typed, candidates: $0.candidates) }
        guard endsLine || Self.endsWord(stroke, typed: typed, other: other) || endsPart == true else { return .keep }
        if !endsLine, stroke.keyCode != KeyCode.space,
           buffer.entries.dropFirst().contains(where: { $0.stroke.modifiers.contains(.shift) })
        {
            // "ghBdtn!x" may be a password: its symbol is the "!". Wait for the
            // space, where the classifier sees the whole token.
            return .keep
        }
        judged = true
        // The short words kept before this word: a switch of it carries them,
        // and any other end of it leaves them where they are.
        let keptBefore = shortKept
        let keptLayout = shortKeptLayout
        forgetShortWords()
        counting = inContextApp(focus)
        contextAtJudge = context(focus: focus, buffer: buffer, layouts: layouts)
        if pendingObservation != nil {
            if Self.hasLetter(buffer.entries, layouts: layouts) {
                // The word is judged again ("hello." and a space): its new end decides.
                pendingObservation = nil
            } else if endsLine {
                // Only digits or marks since the word observed, and the line
                // ends: no letter will come to take it.
                confirmObservation()
            }
        }
        previousForTypo = wordBefore(buffer, layouts: layouts,
                                     realWords: settings.typoCorrection && settings.corrections.realWords)
        defer { previousForTypo = nil }
        let switchingBefore = switching
        // The word after this key starts a sentence after `. ! ?` or a line
        // end. The space after "hello." judges the word again: the period is
        // in the buffer then.
        let startsSentence = endsLine || Self.endsSentence(stroke, in: typed)
            || (stroke.keyCode == KeyCode.space && Self.endsSentence(last.stroke, in: typed))
        let sentenceStartOfThisWord = sentenceStartOfWord(in: buffer)
        defer {
            // The space after the mark judges the word again: it keeps what the mark's judgement held.
            if !endsLine, stroke.keyCode != KeyCode.space, startsSentence {
                sentenceStartBeforeMark = (sentenceStartOfThisWord, buffer.entries.count)
            } else if stroke.keyCode != KeyCode.space || !startsSentence {
                sentenceStartBeforeMark = nil
            }
            sentenceStart = startsSentence
            if startsSentence { recent.keepLatest() }
        }

        let carriedInside = self.carriedInside
        self.carriedInside = 0
        if switching == .switchedInside {
            switching = .suppressed
            // The whole word is a guard's: digits, a password, a capital inside. The switch inside
            // it was a guess on the first keys, and the end shows it wrong.
            if carriedInside == 0, let auto, let source = switchedFrom.flatMap({ layouts[$0] }),
               let retype = revertAfterSwitch(buffer, auto: auto, source: source, held: endsLine ? nil : stroke,
                                              heldKeyCode: key.keyCode, layouts: layouts, settings: settings)
            {
                record(source.language)
                return .retype(retype)
            }
            if let auto, let source = switchedFrom.flatMap({ layouts[$0] }),
               var retype = marksAfterSwitch(buffer, auto: auto, source: source, held: endsLine ? nil : stroke,
                                             heldKeyCode: key.keyCode, undoable: !endsLine, layouts: layouts,
                                             settings: settings)
            {
                // This correction stands for the switch inside the word, and for
                // the short words that switch carried: one undo takes them back too.
                if carriedInside > 0 { prependWords(carriedInside, to: &retype, into: auto.typed, buffer: buffer,
                                                    layouts: layouts) }
                record(auto.typed.language)
                return .retype(retype)
            }
        }
        if switching != .allowed {
            var ruling = Ruling.keep
            if switching == .learnAtEnd {
                switching = .suppressed
                if let listed = alwaysFixSpelling(buffer, in: other, settings) {
                    // The latest explicit signal wins: withdraw, learn nothing.
                    ruling = .withdraw(listed)
                } else if settings.learnFromUndos,
                   let word = CorrectionUndo.learnable(Self.text(of: buffer.entries, in: typed),
                                                       or: Self.text(of: buffer.entries, in: other))
                {
                    ruling = .learn(word)
                }
            }
            record(typed.language)
            // A switch inside the word that stood: the word now reads in the
            // layout it went to, and the one it came from is its rival.
            if personal.isOn, switchingBefore == .switchedInside, let auto, wordIsPlain(buffer, layouts: layouts),
               !auto.classifier.isPlainlyKnown(buffer.entries.lazy.map(\.stroke), in: auto.typed),
               let source = switchedFrom.flatMap({ layouts[$0] }),
               !isException(buffer, in: auto.typed, settings, focus),
               alwaysFixSpelling(buffer, in: auto.typed, settings) == nil
            {
                observe(buffer.entries.lazy.map(\.stroke), in: auto.typed, rivals: CollectionOfOne(source),
                        classifier: auto.classifier, settings: settings, confirm: endsLine)
            }
            // A word switched inside, or undone there, has its trace from then.
            if tracing, switchingBefore == .suppressed, !wordTraced {
                trace(.notJudged(.leftAlone), buffer, layouts: layouts, context: contextAtJudge, decision: nil,
                      focus: focus)
            }
            return ruling
        }
        guard wordIsPlain(buffer, layouts: layouts) else {
            if tracing {
                trace(.notJudged(.notPlain), buffer, layouts: layouts, context: contextAtJudge, decision: nil,
                      focus: focus)
            }
            return .keep
        }

        // The held key goes back into the text after the word; Return and Tab
        // end the line, so there is nothing to undo after them.
        let boundary: KeyStroke? = endsLine ? nil : stroke
        var decision: Classifier.Decision?
        // The context of a word kept by the classifier, for its trace.
        var keptAuto: AutoContext?
        if var auto {
            let strokes = buffer.entries.lazy.map(\.stroke)
            // The candidates passed the rule of automatic switching in
            // `LayoutState`: one of them is the plain pair.
            let found = auto.candidates.count == 1
                ? auto.classifier.classify(strokes, typed: auto.typed, other: auto.other, context: contextAtJudge)
                : auto.classifier.classify(strokes, typed: auto.typed, candidates: auto.candidates,
                                           context: contextAtJudge)
            decision = found
            // The reading the classifier picked, or one on "Всегда исправлять"
            // with the decision on that reading, not on the one that won.
            var listed: String?
            var listedDecision = found
            if case let .switch(to: id) = found.verdict, let map = layouts[id] {
                auto.other = map
                listed = alwaysFixSpelling(buffer, in: map, settings)
            } else if auto.candidates.count == 1 {
                listed = alwaysFixSpelling(buffer, in: auto.other, settings)
            } else if !settings.alwaysFix.isEmpty {
                for candidate in auto.candidates {
                    guard let spelling = alwaysFixSpelling(buffer, in: candidate, settings) else { continue }
                    auto.other = candidate
                    listed = spelling
                    listedDecision = auto.classifier.classify(strokes, typed: auto.typed, other: candidate,
                                                              context: contextAtJudge)
                    break
                }
            }
            let switches = found.verdict == .switch(to: auto.other.id)
            // It switches over a keep, but not over a guard or a capital inside the word.
            let forced = !switches && listed != nil && WordRules.overrides(listedDecision)
                && !isMixedCase(buffer, auto)
            if forced || switches {
                if isException(buffer, in: auto.typed, settings, focus)
                    || isException(buffer, in: auto.other, settings, focus)
                    || alwaysFixSpelling(buffer, in: auto.typed, settings) != nil
                {
                    record(auto.typed.language)
                    if tracing { traceKept(buffer, auto: auto, layouts: layouts, focus: focus) }
                    return .keep
                }
                // The listed form is what the user wants, spelt as listed
                // ("артем" typed gives "артём"); a forced one gets no word
                // correction on top.
                var spelling = listed.flatMap { Self.spell($0, buffer.entries, in: auto.other) }
                if spelling == nil, switches, found.punctuationKeys > 0 {
                    // "ytn," is "нет,": the comma stays a comma. Without a
                    // key for it in the new layout the word stays as typed.
                    guard let marked = Self.keepingMarks(found.punctuationKeys, buffer.entries, from: auto.typed,
                                                         in: auto.other)
                    else {
                        record(auto.typed.language)
                        if tracing { traceKept(buffer, auto: auto, layouts: layouts, focus: focus) }
                        return .keep
                    }
                    spelling = marked
                }
                guard var retype = autoRetype(auto, buffer.entries[...], held: boundary, heldKeyCode: key.keyCode,
                                              midWord: false, undoable: !endsLine, corrects: !forced,
                                              spelling: spelling, personal: switches ? found.otherPersonal : nil,
                                              layouts: layouts, settings: settings)
                else {
                    if tracing { traceKept(buffer, auto: auto, layouts: layouts, focus: focus) }
                    return .keep
                }
                // The facts behind «why?», only for the rare word that switches.
                retype.decision = auto.classifier.classify(
                    buffer.entries.lazy.map(\.stroke), typed: auto.typed, other: auto.other,
                    context: contextAtJudge, explaining: true
                )
                // Nothing but the layout changed: the short words before go along.
                if switches, !forced, listed == nil, spelling == nil, retype.word == nil, keptLayout == auto.typed.id {
                    carryShortWords(&retype, kept: keptBefore, auto: auto, buffer: buffer, layouts: layouts,
                                    settings: settings, focus: focus)
                }
                // An undo of a switch to a listed word withdraws it from the
                // list instead of learning, whoever decided the switch.
                retype.pending.alwaysFix = listed
                record(auto.other.language)
                // The switched word, if nothing but its layout changed: it
                // waits for the next word, so a cancelled or undone switch
                // drops it.
                if personal.isOn, switches, !forced, listed == nil, retype.pending.correction.kind == .layout,
                   !found.otherKnown
                {
                    // Nothing but the layout changed, so the word is the buffer's keys.
                    observe(buffer.entries.lazy.map(\.stroke), in: auto.other, rivals: CollectionOfOne(auto.typed),
                            classifier: auto.classifier, settings: settings,
                            known: found.otherPersonal ? found.otherPersonalWord : nil,
                            typoAsked: spelling == nil && askedTypo(in: auto.other, layouts: layouts, settings: settings),
                            confirm: false)
                }
                if tracing {
                    trace(.switched(to: auto.other.id, early: false), buffer, layouts: layouts, context: contextAtJudge,
                          decision: retype.decision, focus: focus)
                }
                return .retype(retype)
            }
            record(found.language)
            if tracing { keptAuto = auto }
        } else {
            record(typed.language)
        }
        // A short word the rule kept, before no sentence end: the switch of
        // the next word may carry it (`Options.shortWordsCarried`). Counted
        // below once nothing corrects it in its layout.
        let keptShort = auto.map { $0.classifier.options.shortWordsCarried > 0 } == true
            && decision?.reason == .shortWord && decision?.verdict == .keep && !startsSentence
            && !isException(buffer, in: typed, settings, focus)
        // The word stays in its layout: fix it there, together with the
        // words before it first.
        guard let typo, !isException(buffer, in: typo, settings, focus),
              alwaysFixSpelling(buffer, in: typo, settings) == nil,
              var retype = phraseRetype(buffer, in: typo, heldKeyCode: key.keyCode, held: boundary,
                                        undoable: !endsLine, layouts: layouts, settings: settings, focus: focus)
              ?? typoRetype(buffer, in: typo, heldKeyCode: key.keyCode, held: boundary, undoable: !endsLine,
                            personal: decision?.typedPersonal, layouts: layouts, settings: settings)
        else {
            if tracing {
                if let keptAuto {
                    traceKept(buffer, auto: keptAuto, layouts: layouts, focus: focus)
                } else {
                    trace(.kept, buffer, layouts: layouts, context: contextAtJudge, decision: nil, focus: focus)
                }
            }
            if keptShort {
                shortKept = (keptLayout == typed.id ? keptBefore : 0) + 1
                shortKeptLayout = typed.id
            }
            // Kept as typed, by a decision to keep and no correction.
            // A word the model knows is the common case: the decision says so already.
            if personal.isOn, let auto, let decision, decision.verdict == .keep, !decision.typedKnown,
               !isException(buffer, in: auto.typed, settings, focus),
               alwaysFixSpelling(buffer, in: auto.typed, settings) == nil
            {
                if decision.typedPersonal {
                    // A word of the lexicon: its count, unless the other reading is a known word.
                    if !decision.otherKnown {
                        observe(buffer.entries.lazy.map(\.stroke), in: auto.typed, rivals: EmptyCollection(),
                                classifier: auto.classifier, settings: settings, known: decision.typedPersonalWord,
                                confirm: endsLine)
                    }
                } else {
                    observe(buffer.entries.lazy.map(\.stroke), in: auto.typed, rivals: auto.candidates,
                            classifier: auto.classifier, settings: settings,
                            typoAsked: askedTypo(in: auto.typed, layouts: layouts, settings: settings),
                            confirm: endsLine)
                }
            }
            return .keep
        }
        retype.decision = decision
        if tracing {
            trace(.corrected(retype.pending.correction.kind), buffer, layouts: layouts, context: contextAtJudge,
                  decision: keptAuto.map { explained(buffer, auto: $0) }, focus: focus)
        }
        return .retype(retype)
    }

    /// The fingerprint of the word before the one in the buffer, for the
    /// typo corrector: the previous word of the buffer's history, or the start
    /// of a sentence when there is none and the word is the first of one. Nil
    /// when the corrector does not weigh it (`TypoCorrector.Options.contextWeight`
    /// is 0, the default, and no word that is a word is looked for: nothing is
    /// read) or the buffer does not know the word before. The history is
    /// cleared by the events that clear `recent`: the caret left the text, a
    /// click, a new field.
    private func wordBefore(_ buffer: WordBuffer, layouts: LayoutState, realWords: Bool) -> UInt64? {
        guard let corrector = typoCorrector, corrector.options.contextWeight > 0 || realWords else { return nil }
        guard let before = buffer.previousWord else { return sentenceStart ? ModelFormat.sentenceStart : nil }
        return Self.read(before, layouts: layouts)?.fingerprint
    }

    /// The word before the one in the buffer with the language it was typed
    /// in, for the classifier's word context (`Classifier.Options.wordContextLimit`).
    /// Nil at the start of a sentence (after `. ! ?` or a line end): the
    /// pairs of the model hold the words of one sentence, so the last word of
    /// the sentence before says nothing about this one, and the corpus of
    /// `perekey-eval` has no word before there either. Nil too when the
    /// buffer does not know the word before: at the start of the field,
    /// after a click, a focus change or a backspace into it. Reads nothing
    /// unless asked.
    func realWordBefore(_ buffer: WordBuffer, layouts: LayoutState) -> Classifier.PreviousWordRef? {
        realWordBefore(buffer, layouts: layouts, sentenceStart: sentenceStartOfWord(in: buffer))
    }

    private func realWordBefore(_ buffer: WordBuffer, layouts: LayoutState, sentenceStart: Bool)
        -> Classifier.PreviousWordRef?
    {
        guard !sentenceStart, let before = buffer.previousWord, let read = Self.read(before, layouts: layouts),
              let language = read.language, read.fingerprint != ModelFormat.sentenceStart
        else { return nil }
        return Classifier.PreviousWordRef(language: language, fingerprint: read.fingerprint)
    }

    /// The fingerprint of the word in `entries` and the language of the
    /// layout it was typed in, nil when that layout has none (the typo
    /// corrector reads the word before in any layout).
    private static func read(_ entries: ArraySlice<WordBuffer.Entry>, layouts: LayoutState)
        -> (fingerprint: UInt64, language: String?)?
    {
        guard let first = entries.first, let map = layouts[first.layout] else { return nil }
        var reader = PreviousWord.Reader()
        for entry in entries {
            // One key types a short text: a `String` held inline, no heap.
            guard let text = map.text(for: entry.stroke) else { continue }
            for scalar in text.unicodeScalars { reader.add(scalar) }
        }
        return reader.result.map { ($0, map.language) }
    }

    /// What automatic switching decides about the word in the buffer, for the
    /// user who retyped it by hand: «why did it leave this alone?». Asked
    /// again with the context the word had at its end, or the current one
    /// when it was not judged yet. Nil when automatic switching was not
    /// allowed to act here (off, the app's mode, a password field, a word the
    /// user undid or retyped), or never weighs the layout the user chose
    /// (`target`: ru ↔ uk is manual only).
    func decisionForManualRetype(buffer: WordBuffer, layouts: LayoutState, settings: Settings, focus: Focus?,
                                 secureInput: Bool, target: LayoutID) -> Classifier.Decision?
    {
        guard switching == .allowed,
              var auto = autoContext(layouts: layouts, settings: settings, focus: focus, secureInput: secureInput),
              wordIsPlain(buffer, layouts: layouts),
              let chosen = auto.candidates.first(where: { $0.id == target })
        else { return nil }
        // The reading the user picked, not the one the classifier would rank first.
        auto.other = chosen
        var decision = auto.classifier.classify(
            buffer.entries.lazy.map(\.stroke), typed: auto.typed, other: auto.other,
            context: judged ? contextAtJudge : context(focus: focus, buffer: buffer, layouts: layouts),
            explaining: true
        )
        if decision.verdict == .switch(to: auto.other.id),
           isException(buffer, in: auto.typed, settings, focus)
           || isException(buffer, in: auto.other, settings, focus)
        {
            // The user's list kept it.
            decision.verdict = .keep
            decision.reason = .kept
        }
        return decision
    }

    /// After a letter: switch at once if the word so far cannot start a word
    /// of this layout's language but can of the other's ("ghb"). The letter
    /// is held and comes back in the new layout.
    mutating func insideWord(buffer: WordBuffer, layouts: LayoutState, settings: Settings, focus: Focus?,
                             secureInput: Bool) -> WordRetype?
    {
        let count = buffer.entries.count
        guard gate.mayActInsideWord(buffer: buffer, settings: settings),
              var context = autoContext(layouts: layouts, settings: settings, focus: focus, secureInput: secureInput),
              wordIsPlain(buffer, layouts: layouts)
        else { return nil }
        // A word the user keeps typing may start like no word of its
        // language ("Lfirf" is no English, but someone's name): its end decides.
        func isException(_ context: AutoContext) -> Bool {
            isExceptionPrefix(buffer, context, settings, focus)
                || isAlwaysFixPrefix(buffer, in: context.typed, settings)
                || context.classifier.startsPersonalWord(buffer.entries.lazy.map(\.stroke), in: context.typed,
                                                         personal: personal)
        }
        guard let other = Self.onlyPossibleStart(buffer, context) else {
            // Would the switch act without the slip guard? Then the guard held it.
            if gate.slipGuard, count <= 4, !gate.slipHeld,
               let raw = Self.onlyPossibleStart(buffer, context, guardingSlips: false) {
                var held = context
                held.other = raw
                if !isException(held) { gate.slipHeld = true }
            }
            return nil
        }
        context.other = other
        guard !isException(context) else { return nil }
        let trigger = buffer.entries[count - 1].stroke
        guard var retype = autoRetype(context, buffer.entries.dropLast(), held: trigger, heldKeyCode: trigger.keyCode,
                                      midWord: true, undoable: true, layouts: layouts, settings: settings)
        else { return nil }
        retype.dropsLastKey = true
        let kept = shortKept
        let keptLayout = shortKeptLayout
        forgetShortWords()
        if keptLayout == context.typed.id {
            carryShortWords(&retype, kept: kept, auto: context, buffer: buffer, layouts: layouts, settings: settings,
                            focus: focus)
            carriedInside = retype.pending.correction.carried
        }
        // Decided for the whole word: the end of it must not switch it back.
        switching = .switchedInside
        switchedFrom = context.typed.id
        if tracing {
            let wordContext = self.context(focus: focus, buffer: buffer, layouts: layouts)
            trace(.switched(to: other.id, early: true), buffer, layouts: layouts, context: wordContext,
                  decision: context.classifier.classify(buffer.entries.lazy.map(\.stroke), typed: context.typed,
                                                        other: other, context: wordContext, explaining: true),
                  focus: focus)
        }
        return retype
    }

    /// The end of a word switched inside it: the whole word, read as it was typed, is kept by a guard of
    /// the token's shape (digits, a password in both readings, a capital inside with nothing frequent to
    /// switch to). The first keys of "Ghbdtn123!" read as "Привет" and switched it at the third key; the
    /// digits and the symbol come later. The whole word goes back to the layout it was typed in, as one
    /// correction that stands for the switch inside the word, as the one at the boundary would have kept
    /// it. Not undoable: the undo of a revert would put the guess back.
    private func revertAfterSwitch(_ buffer: WordBuffer, auto: AutoContext, source: LayoutMap, held: KeyStroke?,
                                   heldKeyCode: UInt16, layouts: LayoutState, settings: Settings) -> WordRetype?
    {
        guard wordIsPlain(buffer, layouts: layouts) else { return nil }
        let strokes = buffer.entries.lazy.map(\.stroke)
        let whole = auto.classifier.classify(strokes, typed: source, other: auto.typed, context: contextAtJudge)
        guard whole.verdict == .keep, whole.reason == .passwordLike || whole.reason == .digits else { return nil }
        // Letters, then digits and marks, and no letter after them: «Ghbdtn123!», «wowSeems+», «Других60»
        // («Lheub[60»: the `[` is «х»). The letters at the start are the letters of the reading shown; after
        // them a key counts as a letter only when both readings read it as one: the marks `, . ; ' [ ]` are
        // letters in the Russian reading («Ghbdtn123;» ends in «ж»), and no word ends there. A URL, a path or
        // «Covid-19» has a mark between the letters and the digits, and the switch inside it was right: its
        // first keys are a Latin word.
        var headLength = 0
        var inHead = true
        var digits = false
        var firstAfterHead: Character?
        for entry in buffer.entries where !entry.isSpace {
            guard let typedText = source.text(for: entry.stroke), let shownText = auto.typed.text(for: entry.stroke)
            else { return nil }
            let shownLetter = shownText.allSatisfy(\.isLetter)
            if inHead, shownLetter {
                headLength += 1
                continue
            }
            if inHead {
                inHead = false
                firstAfterHead = typedText.first
            }
            if shownLetter, typedText.allSatisfy(\.isLetter) { return nil }
            if typedText.allSatisfy({ $0.isASCII && $0.isNumber }) { digits = true }
        }
        let digitFirst = firstAfterHead.map { $0.isASCII && $0.isNumber } ?? false
        guard headLength > 0, !inHead, digitFirst || !digits else { return nil }
        let back = AutoContext(classifier: auto.classifier, typed: auto.typed, other: source, candidates: [source])
        guard var retype = autoRetype(back, buffer.entries[...], held: held, heldKeyCode: heldKeyCode, midWord: false,
                                      undoable: false, corrects: false, layouts: layouts, settings: settings)
        else { return nil }
        retype.decision = auto.classifier.classify(strokes, typed: source, other: auto.typed,
                                                   context: contextAtJudge, explaining: true)
        return retype
    }

    /// The end of a word switched inside it: "ytn" went to Russian as
    /// "нет", and the comma typed next on the ABC comma key is "б" there.
    /// When the word ends in letters that `source` types as marks, is no word
    /// with them and a known one without, the marks come back. The whole word
    /// is retyped as one correction from `source`: the hint shows "ytn," →
    /// "нет,", and its undo gives "ytn,". The open switch inside the word
    /// goes unreported; this correction stands for it.
    private func marksAfterSwitch(_ buffer: WordBuffer, auto: AutoContext, source: LayoutMap, held: KeyStroke?,
                                  heldKeyCode: UInt16, undoable: Bool, layouts: LayoutState,
                                  settings: Settings) -> WordRetype?
    {
        guard wordIsPlain(buffer, layouts: layouts) else { return nil }
        let strokes = buffer.entries.lazy.map(\.stroke)
        let marks = auto.classifier.marksAfterSwitch(strokes, in: auto.typed, from: source, personal: personal)
        guard marks > 0, let spelling = Self.keepingMarks(marks, buffer.entries, from: source, in: auto.typed)
        else { return nil }
        let back = AutoContext(classifier: auto.classifier, typed: source, other: auto.typed, candidates: [auto.typed])
        guard var retype = autoRetype(back, buffer.entries[...], held: held, heldKeyCode: heldKeyCode, midWord: false,
                                      undoable: undoable, spelling: spelling, layouts: layouts, settings: settings)
        else { return nil }
        retype.decision = auto.classifier.classify(strokes, typed: source, other: auto.typed,
                                                   context: contextAtJudge, explaining: true)
        return retype
    }

    // MARK: - Traces

    /// A word ended where nothing may judge it (`Gate.mayJudge` said no for
    /// its flags): trace why, at a space or a line end.
    mutating func traceUnjudged(endedBy key: KeyEvent, held: UInt8, buffer: WordBuffer, layouts: LayoutState,
                                settings: Settings, focus: Focus?)
    {
        guard tracing, !judged, let last = buffer.entries.last, !last.isGap,
              held & (ModifierKind.command.maskBit | ModifierKind.control.maskBit | ModifierKind.option.maskBit) == 0,
              Self.endsLine(key) || key.keyCode == KeyCode.space,
              !gate.autoswitchMayAct(settings), !gate.wordFixMayAct(settings)
        else { return }
        let skip: JudgeTrace.Skip = classifier == nil ? .noClassifier : appMode != .auto ? .appMode : .autoswitchOff
        trace(.notJudged(skip), buffer, layouts: layouts, context: nil, decision: nil, focus: focus)
    }

    /// The retype `seq` carries the switch or the correction traced last.
    mutating func traceRetype(seq: UInt32) {
        lastTrace?.seq = seq
    }

    private mutating func trace(_ action: JudgeTrace.Action, _ buffer: WordBuffer, layouts: LayoutState,
                                context: Classifier.Context?, decision: Classifier.Decision?, focus: Focus?)
    {
        wordTraced = true
        var keys: [KeyStroke] = []
        for entry in buffer.entries where !entry.isGap { keys.append(entry.stroke) }
        lastTrace = JudgeTrace(serial: (lastTrace?.serial ?? 0) + 1, keys: keys, layout: layouts.current,
                               context: context, decision: decision, app: focus?.bundleID, action: action)
    }

    /// A word the classifier kept, with its decision explained.
    private mutating func traceKept(_ buffer: WordBuffer, auto: AutoContext, layouts: LayoutState, focus: Focus?) {
        trace(.kept, buffer, layouts: layouts, context: contextAtJudge, decision: explained(buffer, auto: auto),
              focus: focus)
    }

    private func explained(_ buffer: WordBuffer, auto: AutoContext) -> Classifier.Decision {
        auto.classifier.classify(buffer.entries.lazy.map(\.stroke), typed: auto.typed, other: auto.other,
                                 context: contextAtJudge, explaining: true)
    }

    /// Why automatic switching and the word corrections cannot act here.
    private func skip(layouts: LayoutState, settings: Settings, focus: Focus?, secureInput: Bool) -> JudgeTrace.Skip {
        if secureInput { return .secureInput }
        guard let focus, focus.isKnown else { return .unknownFocus }
        if focus.isSecureField { return .secureField }
        if appMode != .auto { return .appMode }
        if classifier == nil { return .noClassifier }
        if !settings.autoswitch { return .autoswitchOff }
        return .noOtherLayout
    }

    // MARK: - Gates

    /// Automatic switching may act now, between this layout and its counterpart.
    private func autoContext(layouts: LayoutState, settings: Settings, focus: Focus?,
                             secureInput: Bool) -> AutoContext?
    {
        guard settings.autoswitch, appMode == .auto, !secureInput, let classifier,
              let focus, focus.isKnown, !focus.isSecureField,
              let typed = layouts.currentMap, let other = layouts.automaticCandidates.first
        else { return nil }
        return AutoContext(classifier: classifier, typed: typed, other: other, candidates: layouts.automaticCandidates)
    }

    /// The one candidate whose language can start a word with the strokes so
    /// far while the typed one cannot ("ghb" → "при"). With two that can
    /// (ru and uk share most starts) the end of the word decides.
    private static func onlyPossibleStart(_ buffer: WordBuffer, _ context: AutoContext,
                                          guardingSlips: Bool = true) -> LayoutMap? {
        var found: LayoutMap?
        for other in context.candidates
            where context.classifier.impossiblePrefix(buffer.entries.lazy.map(\.stroke), typed: context.typed,
                                                      other: other, guardingSlips: guardingSlips)
        {
            guard found == nil else { return nil }
            found = other
        }
        return found
    }

    /// The current layout, if some word correction may act in it now. The
    /// same gates as automatic switching: never in «manual only» or «off», in
    /// a password field, on an unknown focus or under Secure Input.
    private func typoLayout(layouts: LayoutState, settings: Settings, focus: Focus?,
                            secureInput: Bool) -> LayoutMap?
    {
        guard appMode == .auto, !secureInput, classifier != nil,
              settings.typoCorrection && typoCorrector != nil || WordCorrections.anyOn(settings),
              let focus, focus.isKnown, !focus.isSecureField,
              let typed = layouts.currentMap, typed.language != nil
        else { return nil }
        return typed
    }

    /// Every key of the word typed in the current layout, without ⌥.
    private func wordIsPlain(_ buffer: WordBuffer, layouts: LayoutState) -> Bool {
        guard let current = layouts.current else { return false }
        for entry in buffer.entries where entry.layout != current || entry.stroke.modifiers.contains(.option) {
            return false
        }
        return true
    }

    // MARK: - Retypes

    /// The word `entries` retyped in `context.other`, with a correction to
    /// report once posted. Nil when the word cannot be typed there.
    private func autoRetype(_ context: AutoContext, _ entries: ArraySlice<WordBuffer.Entry>, held: KeyStroke?,
                            heldKeyCode: UInt16, midWord: Bool, undoable: Bool, corrects: Bool = true,
                            spelling: [KeyStroke]? = nil, personal: Bool? = nil, layouts: LayoutState,
                            settings: Settings) -> WordRetype?
    {
        guard case let .keys(word) = layouts.retypeKeys(for: entries, into: context.other) else { return nil }
        var strokes = entries.map(\.stroke)
        var wordLength = strokes.count
        if let held, context.typed.text(for: held) != nil, context.other.text(for: held) != nil {
            strokes.append(held)
            if midWord { wordLength += 1 }
        }
        // The whole word is known: the word corrections see it in its new layout.
        var keys = word.keys
        var fix: WordFix?
        let spelt = spelling.map { WordFix(strokes: $0, kind: .layout) }
        if !midWord, let found = spelt ?? (corrects ? correctWord(entries, in: context.other, personal: personal, layouts: layouts, settings: settings) : nil) {
            keys.removeAll(keepingCapacity: true)
            for stroke in found.strokes {
                guard let text = context.other.text(for: stroke) else { return nil }
                keys.append(Retype.Key(stroke: stroke, text: text))
            }
            fix = found
        }
        var pending = CorrectionUndo.Pending(
            correction: Correction(seq: 0, original: "", replacement: "", source: context.typed.id,
                                   target: context.other.id, undoable: undoable, kind: fix?.kind ?? .layout),
            strokes: strokes, wordLength: wordLength, isOpen: midWord, typed: fix?.strokes,
            capsLockOff: fix?.capsLockOff ?? false
        )
        pending.correction.insideWord = midWord
        if midWord {
            // No classifier ran; the decision only names the language.
            pending.correction.decision = Classifier.Decision(verdict: .keep, score: 0, reason: .compared,
                                                              language: nil, typedLanguage: context.typed.language)
        }
        pending.correction.typoChange = fix?.typoChange
        CorrectionUndo.describe(&pending, layouts: layouts)
        return WordRetype(keys: keys, expected: word.expected, deleteCount: word.keys.count,
                          target: context.other.id, pending: pending, word: fix?.strokes,
                          held: .boundary(keyCode: heldKeyCode, endsWord: !midWord))
    }

    /// The 1–2 letter words the rule of short words kept right before the
    /// word `retype` switches go with it, in one retype (`Options.shortWordsCarried`):
    /// "d ghbdtn" becomes "в привет". The word after lifts what kept them,
    /// the word before them in the typed language: a short word the rule
    /// without context would switch goes (`Classifier.carriesShortWord`).
    /// Only words still in the buffer as typed: all their keys in the layout
    /// the word was typed in, one space after each, none on the user's list.
    /// A click, a Backspace into them, a sentence end or a layout chosen by
    /// the user since ends the chance (`shortKept`). The correction then
    /// spans the words: one hint, one undo for all of them.
    private func carryShortWords(_ retype: inout WordRetype, kept: Int, auto: AutoContext, buffer: WordBuffer,
                                 layouts: LayoutState, settings: Settings, focus: Focus?)
    {
        let limit = min(kept, auto.classifier.options.shortWordsCarried)
        // Where the caret check cannot read the text, or the focus is not
        // known at all, the retype would erase the words before blind: only
        // the word itself is retyped.
        guard limit > 0, let known = focus, known.caretReadable else { return }
        var carried = 0
        for back in 1...limit {
            guard let word = buffer.word(back: back), word.count >= 2, let gap = word.last, gap.isSpace,
                  !word.dropLast().contains(where: \.isGap),
                  !word.contains(where: { $0.layout != auto.typed.id || $0.endsPart
                      || $0.stroke.modifiers.contains(.option) }),
                  auto.classifier.carriesShortWord(word.dropLast().lazy.map(\.stroke), typed: auto.typed,
                                                   other: auto.other, personal: personal)
            else { break }
            if !settings.exceptions.isEmpty || !settings.appExceptions.isEmpty {
                let isListed = [auto.typed, auto.other].contains { map in
                    Self.text(of: Array(word), in: map).map {
                        settings.isException(Self.exceptionKey($0), app: focus?.bundleID)
                    } == true
                }
                if isListed { break }
            }
            carried = back
        }
        guard carried > 0 else { return }
        prependWords(carried, to: &retype, into: auto.other, buffer: buffer, layouts: layouts)
    }

    /// `count` words before the one `retype` retypes into `target` go with it:
    /// deleted and typed there too, and part of its correction. Nothing when
    /// the buffer does not know them or their keys type nothing there.
    private func prependWords(_ count: Int, to retype: inout WordRetype, into target: LayoutMap, buffer: WordBuffer,
                              layouts: LayoutState)
    {
        guard let phrase = buffer.phrase(words: count + 1) else { return }
        let before = phrase.prefix(phrase.count - buffer.entries.count)
        guard case let .keys(words) = layouts.retypeKeys(for: before, into: target) else { return }
        let carried = count
        let strokes = before.map(\.stroke)
        // A word spelt anew ("нет," with its comma kept) has the words before it too.
        if let word = retype.word { retype.word = strokes + word }
        if let typed = retype.pending.typed { retype.pending.typed = strokes + typed }
        retype.keys = words.keys + retype.keys
        retype.expected = words.expected + retype.expected
        retype.deleteCount += words.keys.count
        retype.words = carried + 1
        retype.pending.strokes = strokes + retype.pending.strokes
        retype.pending.wordLength += before.count
        retype.pending.words = carried + 1
        retype.pending.correction.carried = carried
        CorrectionUndo.describe(&retype.pending, layouts: layouts)
    }

    /// The word in the buffer corrected in its own layout, as `autoRetype`
    /// does for a switch. Nil when there is nothing to correct.
    private func typoRetype(_ buffer: WordBuffer, in typed: LayoutMap, heldKeyCode: UInt16, held: KeyStroke?,
                            undoable: Bool, personal: Bool?, layouts: LayoutState, settings: Settings) -> WordRetype?
    {
        guard let fix = correctWord(buffer.entries[...], in: typed, personal: personal, layouts: layouts,
                                    settings: settings)
        else { return nil }
        var keys: [Retype.Key] = []
        var expected = ""
        keys.reserveCapacity(fix.strokes.count)
        for entry in buffer.entries {
            guard let text = typed.text(for: entry.stroke) else { return nil }
            expected += text
        }
        for stroke in fix.strokes {
            guard let text = typed.text(for: stroke) else { return nil }
            keys.append(Retype.Key(stroke: stroke, text: text))
        }
        var strokes = buffer.entries.map(\.stroke)
        let wordLength = strokes.count
        if let held, typed.text(for: held) != nil { strokes.append(held) }
        var pending = CorrectionUndo.Pending(
            correction: Correction(seq: 0, original: "", replacement: "", source: typed.id,
                                   target: typed.id, undoable: undoable, kind: fix.kind),
            strokes: strokes, wordLength: wordLength, isOpen: false, typed: fix.strokes,
            capsLockOff: fix.capsLockOff
        )
        pending.correction.typoChange = fix.typoChange
        CorrectionUndo.describe(&pending, layouts: layouts)
        return WordRetype(keys: keys, expected: expected, deleteCount: wordLength, target: typed.id,
                          pending: pending, word: fix.strokes, held: .boundary(keyCode: heldKeyCode, endsWord: true))
    }

    /// The last words of the buffer corrected together in their layout
    /// (`WordCorrections.phraseSteps`): "во первых" → "во-первых". Every key
    /// typed in `typed` without ⌥, one space between the words, and no word
    /// on the user's list, here or everywhere, nor the words written
    /// together: an undo counts for that ("вопервых"). Nil when there is nothing to correct.
    private func phraseRetype(_ buffer: WordBuffer, in typed: LayoutMap, heldKeyCode: UInt16, held: KeyStroke?,
                              undoable: Bool, layouts: LayoutState, settings: Settings, focus: Focus?) -> WordRetype?
    {
        guard let model = classifier?.model else { return nil }
        for step in WordCorrections.phraseSteps where step.isOn(settings) {
            guard let entries = buffer.phrase(words: step.words),
                  entries.filter(\.isSpace).count == step.words - 1,
                  !entries.contains(where: { $0.layout != typed.id || $0.endsPart
                      || $0.stroke.modifiers.contains(.option) })
            else { continue }
            var characters: [Character] = []
            var expected = ""
            characters.reserveCapacity(entries.count)
            for entry in entries {
                guard let text = typed.text(for: entry.stroke), text.count == 1, let character = text.first
                else { return nil }
                characters.append(character)
                expected += text
            }
            if !settings.exceptions.isEmpty || !settings.appExceptions.isEmpty {
                let words = expected.split(separator: " ").map(String.init) + [expected.filter { $0 != " " }]
                if words.contains(where: { settings.isException(Self.exceptionKey($0), app: focus?.bundleID) }) {
                    continue
                }
            }
            let strokes = entries.map(\.stroke)
            var phrase = BoundaryWord(characters: characters, modifiers: strokes.map(\.modifiers),
                                      language: typed.language)
            step.apply(to: &phrase, model: model)
            guard phrase.characters != characters,
                  let corrected = Self.strokes(for: phrase, typed: strokes, in: typed)
            else { continue }
            var keys: [Retype.Key] = []
            keys.reserveCapacity(corrected.count)
            for stroke in corrected {
                guard let text = typed.text(for: stroke) else { return nil }
                keys.append(Retype.Key(stroke: stroke, text: text))
            }
            var undone = strokes
            if let held, typed.text(for: held) != nil { undone.append(held) }
            var pending = CorrectionUndo.Pending(
                correction: Correction(seq: 0, original: "", replacement: "", source: typed.id,
                                       target: typed.id, undoable: undoable, kind: step.kind),
                strokes: undone, wordLength: strokes.count, isOpen: false, typed: corrected
            )
            pending.words = step.words
            CorrectionUndo.describe(&pending, layouts: layouts)
            return WordRetype(keys: keys, expected: expected, deleteCount: strokes.count, target: typed.id,
                              pending: pending, word: corrected, words: step.words,
                              held: .boundary(keyCode: heldKeyCode, endsWord: true))
        }
        return nil
    }

    /// The word corrections at a word boundary, in order, on the word in the
    /// layout decided for it (`map`). Each step is off by its own setting
    /// and sees the word as the steps before it left it (docs/corrections.md):
    /// 1. Typos: one key off (`TypoCorrector`, `Settings.typoCorrection`).
    ///    First, because the dictionary steps look the word up and want it
    ///    spelt right; the typo corrector works on letters in any case.
    /// 2. The dictionary steps of `WordCorrections`: Caps Lock, double
    ///    capitals, abbreviations, "ё".
    /// The kind of the first step that changed the word names the correction.
    /// - Parameter personal: whether the word in `map` is a word of the
    ///   personal lexicon, when the classifier said so already; nil looks it up.
    private func correctWord(_ entries: ArraySlice<WordBuffer.Entry>, in map: LayoutMap, personal known: Bool? = nil,
                             layouts: LayoutState, settings: Settings) -> WordFix?
    {
        var fix: WordFix?
        // A word of the personal lexicon is no typo: the corrector does not see it.
        if settings.typoCorrection, let typoCorrector, layouts.correctsTypos(map.id),
           !(known ?? (personal.hasWords
               && classifier?.isPersonal(entries.lazy.map(\.stroke), in: map, personal: personal) == true)),
           let candidate = typoCorrector.correct(entries.lazy.map(\.stroke), inAllowed: map, sentenceStart: sentenceStart,
                                                 previous: previousForTypo, realWords: settings.corrections.realWords)
        {
            fix = WordFix(strokes: candidate.strokes, kind: .typo, typoChange: candidate.change)
        }
        guard let model = classifier?.model, WordCorrections.anyOn(settings) else { return fix }
        let strokes = fix?.strokes ?? entries.map(\.stroke)
        var characters: [Character] = []
        characters.reserveCapacity(strokes.count)
        for stroke in strokes {
            guard let text = map.text(for: stroke), text.count == 1, let character = text.first else { return fix }
            characters.append(character)
        }
        var word = BoundaryWord(characters: characters, modifiers: strokes.map(\.modifiers), language: map.language)
        guard WordCorrections.run(&word, settings: settings, model: model), let kind = word.kind,
              let corrected = Self.strokes(for: word, typed: strokes, in: map)
        else { return fix }
        return WordFix(strokes: corrected, kind: fix?.kind ?? kind, capsLockOff: word.capsLockOff,
                       typoChange: fix?.typoChange)
    }

    /// The keys that type a corrected `word` in `map`: the key the user
    /// pressed (`typed`) where it still types the character, else the key
    /// of the character without ⌥ ("-" of "что-то"). Nil when some
    /// character has none.
    private static func strokes(for word: BoundaryWord, typed strokes: [KeyStroke], in map: LayoutMap) -> [KeyStroke]? {
        var corrected: [KeyStroke] = []
        corrected.reserveCapacity(word.characters.count)
        // A character a step inserted ("-" of "что-то") has no typed key: the
        // characters after it map to the key one place earlier.
        let inserted = word.insertedAt
        guard word.characters.count == strokes.count + (inserted == nil ? 0 : 1) else { return nil }
        for (index, character) in word.characters.enumerated() {
            // Keep the key the user pressed where it still types the character.
            var key: Int? = index
            if let inserted { key = index == inserted ? nil : index - (index > inserted ? 1 : 0) }
            if let key, map.text(for: strokes[key]) == String(character) {
                corrected.append(strokes[key])
            } else if let stroke = map.stroke(for: character), !stroke.modifiers.contains(.option) {
                corrected.append(stroke)
            } else {
                return nil
            }
        }
        return corrected
    }

    // MARK: - The user's list

    /// The word is on the user's list as this layout reads it: everywhere,
    /// or for the app in focus.
    private func isException(_ buffer: WordBuffer, in map: LayoutMap, _ settings: Settings, _ focus: Focus?) -> Bool {
        guard !settings.exceptions.isEmpty || !settings.appExceptions.isEmpty,
              let word = Self.text(of: buffer.entries, in: map)
        else { return false }
        return settings.isException(Self.exceptionKey(word), app: focus?.bundleID)
    }

    /// Some word on the user's list starts with the word so far, in either
    /// reading: do not switch it early.
    private func isExceptionPrefix(_ buffer: WordBuffer, _ context: AutoContext, _ settings: Settings,
                                   _ focus: Focus?) -> Bool
    {
        guard !settings.exceptions.isEmpty || !settings.appExceptions.isEmpty else { return false }
        let own = settings.appExceptions.isEmpty ? nil : focus?.bundleID.flatMap { settings.appExceptions[$0] }
        for map in [context.typed, context.other] {
            guard let word = Self.text(of: buffer.entries, in: map) else { continue }
            let prefix = Self.exceptionKey(word)
            if settings.exceptions.contains(where: { $0.hasPrefix(prefix) }) { return true }
            if let own, own.contains(where: { $0.hasPrefix(prefix) }) { return true }
        }
        return false
    }

    /// The always-fix spelling of the word as this layout reads it, if it is
    /// on the list (`WordRules.matchKey`: "ё" as "е").
    private func alwaysFixSpelling(_ buffer: WordBuffer, in map: LayoutMap, _ settings: Settings) -> String? {
        guard !settings.alwaysFix.isEmpty, let word = Self.text(of: buffer.entries, in: map) else { return nil }
        return settings.alwaysFix[WordRules.matchKey(Self.exceptionKey(word))]
    }

    /// A capital inside the word, next to small letters, in either reading:
    /// the classifier's `mixedCase` guard, which it does not reach for a
    /// typed reading with a symbol inside ("[jhJij"). No list overrides it.
    private func isMixedCase(_ buffer: WordBuffer, _ context: AutoContext) -> Bool {
        for map in [context.typed, context.other] {
            guard let word = Self.text(of: buffer.entries, in: map) else { continue }
            let core = Self.core(of: word)
            if core.dropFirst().contains(where: \.isUppercase), core.contains(where: \.isLowercase) { return true }
        }
        return false
    }

    /// Some always-fix word starts with the word so far as typed: do not
    /// switch it away early.
    private func isAlwaysFixPrefix(_ buffer: WordBuffer, in map: LayoutMap, _ settings: Settings) -> Bool {
        guard !settings.alwaysFix.isEmpty, let word = Self.text(of: buffer.entries, in: map) else { return false }
        let prefix = WordRules.matchKey(Self.exceptionKey(word))
        return settings.alwaysFix.keys.contains { $0.hasPrefix(prefix) }
    }

    /// The keys that type `spelling` in `map` in place of the word's core,
    /// keeping the case the user typed and the keys around the core. Nil when
    /// the keys type it already, or when it cannot be typed one key per letter.
    static func spell(_ spelling: String, _ entries: [WordBuffer.Entry], in map: LayoutMap) -> [KeyStroke]? {
        var strokes: [KeyStroke] = []
        var characters: [Character] = []
        for entry in entries {
            guard !entry.isSpace, let text = map.text(for: entry.stroke), text.count == 1, let character = text.first
            else { return nil }
            strokes.append(entry.stroke)
            characters.append(character)
        }
        guard let start = characters.firstIndex(where: isWordPart) else { return nil }
        var changed = false
        for (offset, wanted) in spelling.enumerated() {
            let index = start + offset
            guard index < characters.count else { return nil }
            let now = characters[index]
            guard now.lowercased() != String(wanted) else { continue }
            let cased = now.isUppercase ? Character(wanted.uppercased()) : wanted
            guard let stroke = map.stroke(for: cased), !stroke.modifiers.contains(.option) else { return nil }
            strokes[index] = stroke
            changed = true
        }
        return changed ? strokes : nil
    }

    /// The word's keys with the last `count` typing in `map` the marks they
    /// type in `typed`: "ytn," on ABC gives the keys of "нет," in Russian,
    /// where the comma is Shift+6 or Shift+/. Nil when `map` has no key for
    /// a mark without ⌥.
    static func keepingMarks(_ count: Int, _ entries: [WordBuffer.Entry], from typed: LayoutMap,
                             in map: LayoutMap) -> [KeyStroke]?
    {
        guard count <= entries.count, !entries.contains(where: \.isSpace) else { return nil }
        var strokes = entries.map(\.stroke)
        for index in strokes.count - count..<strokes.count {
            guard let text = typed.text(for: strokes[index]), text.count == 1, let mark = text.first,
                  let stroke = map.stroke(for: mark), !stroke.modifiers.contains(.option)
            else { return nil }
            strokes[index] = stroke
        }
        return strokes
    }

    static func text(of entries: [WordBuffer.Entry], in map: LayoutMap) -> String? {
        var text = ""
        for entry in entries where !entry.isSpace {
            guard let typed = map.text(for: entry.stroke) else { return nil }
            text += typed
        }
        return text
    }

    /// The word as `WordRules` stores it, without the punctuation around it.
    static func exceptionKey(_ word: String) -> String {
        WordRules.normalize(String(core(of: word)))
    }

    /// The word without the punctuation around it.
    static func core(of word: String) -> Substring {
        var text = Substring(word)
        while let first = text.first, !isWordPart(first) { text.removeFirst() }
        while let last = text.last, !isWordPart(last) { text.removeLast() }
        return text
    }

    private static func isWordPart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    // MARK: - Word ends

    /// Return and Tab end the line, not only the word.
    static func endsLine(_ key: KeyEvent) -> Bool {
        key.keyCode == KeyCode.return || key.keyCode == KeyCode.tab || key.keyCode == KeyCode.keypadEnter
    }

    /// Whether `entries` are one letter and a period: "J." of "J. R. R.
    /// Tolkien", "т." of "т. д.". The period after an initial or such an
    /// abbreviation ends no sentence for the rule of short words
    /// (`Classifier.Options.shortWordSentenceStart`): the "R" after "J. " is
    /// in the middle of a name.
    static func isInitial(_ entries: ArraySlice<WordBuffer.Entry>?, layouts: LayoutState) -> Bool {
        guard let entries else { return false }
        var letters = 0
        var period = false
        for entry in entries where !entry.isGap {
            guard let text = layouts[entry.layout]?.text(for: entry.stroke) else { return false }
            for scalar in text.unicodeScalars {
                if scalar == "." {
                    period = true
                } else if isLetter(scalar), !period {
                    letters += 1
                } else {
                    return false
                }
            }
        }
        return letters == 1 && period
    }

    /// The word is a number: digits, with the marks inside it ("15:30", "3,5"), no letter, and it ends in a
    /// digit or a percent sign: "1." is a list marker, "5." the end of a sentence.
    static func isNumber(_ entries: ArraySlice<WordBuffer.Entry>?, layouts: LayoutState) -> Bool {
        guard let entries else { return false }
        var digits = 0
        var last: Unicode.Scalar?
        for entry in entries where !entry.isGap {
            guard let text = layouts[entry.layout]?.text(for: entry.stroke) else { return false }
            for scalar in text.unicodeScalars {
                if Reading.isDigit(scalar.value) {
                    digits += 1
                } else if !".,:-/%".unicodeScalars.contains(scalar) {
                    return false
                }
                last = scalar
            }
        }
        guard digits > 0, let last else { return false }
        return Reading.isDigit(last.value) || last == "%"
    }

    /// Whether the stroke ends a sentence in this layout: `. ! ? …`.
    static func endsSentence(_ stroke: KeyStroke, in map: LayoutMap) -> Bool {
        guard !stroke.modifiers.contains(.option), let text = map.text(for: stroke) else { return false }
        var scalars = text.unicodeScalars.makeIterator()
        guard let scalar = scalars.next(), scalars.next() == nil else { return false }
        switch scalar.value {
        case 0x2E, 0x21, 0x3F, 0x2026: return true
        default: return false
        }
    }

    /// Whether the stroke types sentence punctuation in this layout:
    /// `. , ! ? ; : " ) » …`. Symbols of code and URLs (`/ @ - _ =`) are not:
    /// they stay in the token, and the classifier keeps it at the next space.
    static func isPunctuation(_ stroke: KeyStroke, in map: LayoutMap) -> Bool {
        guard !stroke.modifiers.contains(.option), let text = map.text(for: stroke) else { return false }
        var scalars = text.unicodeScalars.makeIterator()
        guard let scalar = scalars.next(), scalars.next() == nil else { return false }
        switch scalar.value {
        case 0x2E, 0x2C, 0x21, 0x3F, 0x3B, 0x3A, 0x22, 0x29, 0xBB, 0x2026: return true
        default: return false
        }
    }

    /// Whether the stroke types "/" in this layout, without ⌥.
    static func typesSlash(_ stroke: KeyStroke, in map: LayoutMap) -> Bool {
        !stroke.modifiers.contains(.option) && map.text(for: stroke) == "/"
    }

    /// Whether a "/" ends the part of a token typed before it, to be judged
    /// as a word: "vtytl;th/" becomes "менеджер/", and the keys after the "/"
    /// make a word of their own (`WordBuffer.Entry.endsPart`). The key types
    /// "/" in the typed layout and in every layout the word may switch to, so
    /// it comes back as "/" after a switch: not on Russian – PC, where "/" is
    /// Shift+\, nor next to Ukrainian – PC, where the key of "/" types ".".
    /// The part is three keys or more, a word in one of the readings, with no
    /// capital past its first key. A shorter part ("B/C", "вк/") reads as a word too
    /// rarely to judge alone, and a capital inside ("UX/", "ghBdtn/") may be
    /// an abbreviation or a password: the token stays whole, as one with
    /// symbols of code does ("github.com/", "~/").
    static func endsPart(_ stroke: KeyStroke, _ entries: [WordBuffer.Entry], typed: LayoutMap,
                         candidates: [LayoutMap]) -> Bool
    {
        guard typesSlash(stroke, in: typed), !candidates.isEmpty,
              candidates.allSatisfy({ typesSlash(stroke, in: $0) }), entries.count >= 3,
              !entries.dropFirst().contains(where: { $0.stroke.modifiers.contains(.shift) })
        else { return false }
        return ([typed] + candidates).contains { map in isWord(entries) { _ in map } }
    }

    /// Whether the keys type a word in the layouts `map` gives for them:
    /// letters, with "-" and "'" inside. "/" ends a part only after one.
    static func isWord(_ entries: some Collection<WordBuffer.Entry>,
                       in map: (WordBuffer.Entry) -> LayoutMap?) -> Bool
    {
        guard !entries.isEmpty else { return false }
        for (index, entry) in entries.enumerated() {
            guard !entry.isGap, !entry.stroke.modifiers.contains(.option),
                  let text = map(entry)?.text(for: entry.stroke), text.count == 1, let character = text.first,
                  character.isLetter || index > 0 && (character == "-" || character == "'")
            else { return false }
        }
        return true
    }

    /// Whether a key ends the word typed before it: a space, or punctuation in
    /// the typed layout that is no letter or digit in the other one. "," on the
    /// ABC keys is "б" in Russian, so it stays in the word ("ghbdtn," may be
    /// "приветб", and the classifier weighs "привет," too); Shift+1 is "!" in
    /// both and ends it.
    static func endsWord(_ stroke: KeyStroke, typed: LayoutMap, other: LayoutMap) -> Bool {
        if stroke.keyCode == KeyCode.space { return true }
        guard isPunctuation(stroke, in: typed) else { return false }
        guard let otherText = other.text(for: stroke) else { return true }
        return !otherText.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
    }
}
