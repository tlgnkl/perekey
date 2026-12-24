// SPDX-License-Identifier: GPL-3.0-or-later

/// Decides whether a word was typed in the wrong layout.
///
/// The word is key strokes, read twice: as the layout that was active types
/// them and as the other layout would. Each reading gets a cost in bits from
/// its language's character n-grams, minus a bonus when it is a known word
/// form. The reading with the lower cost wins when it wins by enough.
///
/// Rules before the comparison (docs/classifier.md): digits, code, URLs,
/// password-like and random strings are never switched. No allocation on the
/// hot path: two readings of 64 strokes take microseconds.
public struct Classifier: Sendable {
    public struct Options: Hashable, Sendable {
        /// Bits the other reading must win by. The default comes from the ROC
        /// sweep of `perekey-eval`.
        public var threshold: Double = 10
        /// Bits a reading of a different text must beat the reading the
        /// context prefers by, when two candidates of one script compete:
        /// "ghbdsn" is "привыт" in Russian and "привіт" in Ukrainian. Chosen
        /// with `perekey-eval cyrillic`.
        public var readingMargin: Double = 10
        /// Extra bits the other reading must win by when it is not a known
        /// form: a rare form or a name, but also a random string.
        public var unknownWordExtra: Double = 6
        /// Bits per letter above which a reading is noise unless it is a word form.
        public var noiseCost: Double = 7
        /// The same bound for a reading that must carry a switch on its own,
        /// without the dictionary.
        public var unknownNoiseCost: Double = 5
        /// Bits for each leading quote or bracket of the typed reading that
        /// is a letter in the other: "'nj" starts with "э".
        public var openerBonus: Double = 3
        /// Bonus of a known word form: `dictionaryBonus` bits plus `rankBonus`
        /// per unit of Zipf frequency (`rank / 32`) above 1.5, so the junk at
        /// the bottom of the frequency lists earns almost nothing. A form
        /// without a frequency (rank 0) counts as Zipf 2.5.
        public var dictionaryBonus: Double = 1
        public var rankBonus: Double = 2.5
        /// Below this rank (Zipf 2.5) a frequency-list token is not a known
        /// form: it does not lower the margin for a switch.
        public var knownRank: UInt8 = 80
        /// A capital inside a word (one, with small letters around) switches
        /// only to a form at least this frequent (Zipf 4): "НщгЕгиу" is
        /// "YouTube", "оФТУ" is noise. Two capitals inside never switch.
        public var mixedCaseRank: UInt8 = 128
        /// Bits in favour of the language of the previous word.
        public var contextBonus: Double = 3
        /// How much each earlier word of the sentence counts against the one
        /// after it: the word before the previous one counts `contextDecay`
        /// times as much, the one before that `contextDecay²`
        /// (`RecentLanguages`). Zero judges by the previous word alone. When
        /// the words before are in both languages, the sentence mixes them:
        /// only the previous word counts, and a short word is judged as
        /// without context. From the sweep of `perekey-eval --context-sweep`.
        public var contextDecay: Double = 1
        /// The app's or site's language prior (`LanguagePrior`) moves the
        /// score by `priorScale` times its lean, at most this many bits
        /// either way.
        public var priorLimit: Double = 2
        public var priorScale: Double = 1
        /// A 1–2 letter word switches only to a form at least this frequent
        /// (160 is Zipf 5: "а", "и", "в", "a", "i"), never after a word in its
        /// own language, after a word in the other language if the typed
        /// reading is rarer, and without context only if it is rarer by a
        /// unit of Zipf.
        public var shortWordRank: UInt8 = 160
        /// The rank a word of the personal lexicon reads with when the model
        /// does not know it (`PersonalLexicon`): 128 is Zipf 4, a bonus of
        /// 7.25 bits. From `perekey-eval personal --personal-rank-sweep` over
        /// 0, 80, 96, 128 (docs/classifier.md, «Личный словарь»): 128 brings
        /// the names back 90 % of the time against 87 % at 0 (a form without
        /// a frequency, as Hunspell's), with no false switch, and no category
        /// of the corpus, 50 k or 1 M words, worse than at 0.
        public var personalRank: UInt8 = 128
        /// The most n-gram cost per letter (bits, over the letters + 1 as
        /// `noiseCost` counts) a word may have to become a candidate of the
        /// personal lexicon: a random string costs more, a name costs less.
        /// From `perekey-eval personal --personal-noise-sweep` (docs/classifier.md,
        /// «Личный словарь»): at 11 the names still come back 90 % of the
        /// time, as with no limit, and 65 % of the random strings that stood
        /// the other rules are cut off; at 10 the recall is 88 %.
        public var personalNoiseCost = 11.0
        /// The most bits the word before may move a decision, either way
        /// (`wordContext`): the lift of the pair (previous word, other
        /// reading) over the lift of the pair (previous word, typed reading),
        /// each counted only when the previous word is in the language of
        /// that reading. It acts on the 1–2 letter words and on the band of
        /// doubt (`0 < score < margin`) and nowhere else. Zero looks no pair
        /// up: the output is as it was. From `perekey-eval run
        /// --word-context-sweep` (docs/classifier.md, «Слова в контексте»).
        public var wordContextLimit = 0.0
        /// A 1–2 letter word that starts a sentence (`Context.startsSentence`)
        /// is judged as without context: the language of the sentence before
        /// neither keeps it nor lowers the bar. After "Hello. " a "d" may be
        /// the "в" of a sentence typed on the wrong layout: the rule without
        /// context switches it when "в" is more frequent by a unit of Zipf.
        /// After "Привет. " a "в" typed on Russian on purpose stays unless "d"
        /// is that much more frequent. Off judges it by the sentence before,
        /// as in the middle of one. On from `perekey-eval play` over the
        /// `ci` suites (docs/classifier.md, «Короткие слова»): misses of
        /// short words in `slip.warm` fall, harm nowhere grows.
        public var shortWordSentenceStart = true
        /// How many 1–2 letter words, kept by the rule of short words right
        /// before a word that switches, go with it in one retype when they
        /// would switch after a word in its language (`carriesShortWord`):
        /// "d ghbdtn" becomes "в привет", not "d привет". 0 carries none.
        /// 2 from the same measure as `shortWordSentenceStart`: one word
        /// leaves "z yt" of "я не" half done.
        public var shortWordsCarried = 2
        /// A word of 3–4 letters that is two neighbouring letters swapped
        /// from a word of its own language with at least this rank is not switched inside the
        /// word, even when no word of its language starts like it: "hte" is
        /// "the", and its other reading "реу" is no better. The end of the
        /// word decides as it always did. 0 is off, the default: the output is
        /// as it was; 160 is what `perekey-eval` measured (docs/classifier.md, «Опечатка своего языка»).
        public var typoWordRank: UInt8 = 0
        /// How far above the typed word the common word must stand, in rank
        /// units (32 per unit of Zipf).
        public var typoWordGap: UInt8 = 64
        /// A word typed in a Cyrillic layout switches to Latin inside the word
        /// only when its first 3–4 keys cost at least this many bits less read
        /// as Latin; else its end decides. 0 is off: the first letters alone
        /// decide. On from `perekey-eval play` (docs/classifier.md, «Набранное
        /// кириллицей ждёт конца слова»): corrections that spoil a word fall
        /// by a third.
        public var cyrillicPrefixBits = 30.0
        /// The other half of that rule: a word that waited, starts like no word
        /// of its language and reads at least this many bits cheaper in Latin
        /// switches at its end even where the guards of noise and capitals
        /// would keep it ("ziri", "JavaScript"). Any lead is enough for a
        /// reading in the dictionary that looks like a word ("gpt"), or when the
        /// typed one has no vowel (`cheaperIsEnough`). A domain or a path leads
        /// by this much in its runs of letters (`startDecides`). Read only with
        /// `cyrillicPrefixBits` above 0; 0 is off. 20 from the same measure.
        public var cyrillicEndBits = 20.0

        public init() {}
    }

    public enum Mode: Hashable, Sendable {
        /// Perekey decides on its own: every guard applies.
        case automatic
        /// The user asked which reading is right: compare, guards off.
        case manual
    }

    public struct Context: Hashable, Sendable {
        /// The languages the last words of the sentence were judged to be
        /// in, the latest first.
        public var recent: RecentLanguages
        /// What the app or site says about the language, if anything.
        public var prior: LanguagePrior
        public var mode: Mode
        /// The words the user keeps typing, as keyed fingerprints; `.off`
        /// looks nothing up.
        public var personal: PersonalLexicon
        /// The word before the one judged, with the language it was typed in;
        /// nil when it is not known (`PreviousWord`). Looked up only when
        /// `Options.wordContextLimit` is above 0.
        public var previousWord: PreviousWordRef?
        /// The word starts a sentence: after `. ! ?`, a line end, or at the
        /// start of a field. Read by `Options.shortWordSentenceStart` only.
        public var startsSentence = false
        /// The word before is a number ("205", "15:30", "3,5"): the word judged may be its unit ("шт", "гб", "руб").
        /// Read by the rule of short words only, and only for a Cyrillic word whose other reading is English
        /// (`Classifier.isUnit`): a Latin letter after a number ("241 b" is "241 и") and any other short word
        /// ("10 ещ 20" is "10 to 20") decide as before.
        public var followsNumber = false

        /// The language the previous word was judged to be in, e.g. "ru".
        public var previousLanguage: String? { recent.latest }

        public init(previousLanguage: String? = nil, mode: Mode = .automatic) {
            self.init(recent: previousLanguage.map { RecentLanguages([$0]) } ?? RecentLanguages(), mode: mode)
        }

        public init(recent: RecentLanguages, prior: LanguagePrior = LanguagePrior(), mode: Mode = .automatic,
                    personal: PersonalLexicon = .off, previousWord: PreviousWordRef? = nil)
        {
            self.previousWord = previousWord
            self.recent = recent
            self.prior = prior
            self.mode = mode
            self.personal = personal
        }
    }

    /// The word before: its language and its folded fingerprint
    /// (`PreviousWord.fingerprint(of:)`), the key of a pair of the model.
    public struct PreviousWordRef: Hashable, Sendable {
        public var language: String
        public var fingerprint: UInt64

        public init(language: String, fingerprint: UInt64) {
            self.language = language
            self.fingerprint = fingerprint
        }
    }

    public enum Verdict: Hashable, Sendable {
        case keep
        case `switch`(to: LayoutID)
        /// The other reading looks better, but not by enough.
        case unsure
    }

    public enum Reason: Hashable, Sendable, CaseIterable {
        case empty
        /// Languages unknown to the model, or the same language in both layouts.
        case unsupported
        /// Longer than a word can be.
        case tooLong
        case digits
        /// On the never-switch list: "iPhone", "Wi-Fi", "ГОСТ".
        case kept
        case passwordLike
        /// Neither reading is a word: code, URL, path, e-mail, symbols.
        case codeLike
        /// Neither reading is probable and neither is a known form: captcha.
        case noise
        /// Capitals inside the word and no frequent form to switch to: "taToG".
        case mixedCase
        /// The other reading is unknown and the typed one reads fine in its
        /// own language: nothing says it is wrong.
        case bothPlausible
        /// A 1–2 letter word, decided by the dictionary alone.
        case shortWord
        /// Decided by the costs: `score` says how.
        case compared
    }

    /// What a reading is worth as a word of its language, for explaining a
    /// decision (`Explanation`).
    public enum Form: Hashable, Sendable {
        /// Symbols, digits or no letters: no word to measure.
        case notWord
        /// Shaped like a word, but not in the dictionary.
        case unknown
        /// In the dictionary, rarely.
        case rare
        /// A frequent word, or a known form.
        case known
    }

    public struct Decision: Hashable, Sendable {
        public var verdict: Verdict
        /// Bits in favour of the other reading; `-infinity` when it is no word.
        public var score: Double
        public var reason: Reason
        /// The language the word is in, if the classifier is sure.
        public var language: String?
        /// The score the switch needed: the threshold, raised for an unknown
        /// other reading. Set by every judgement of two readings.
        public var margin: Double = 0
        /// What the typed reading and the other one are as words.
        public var typedForm = Form.notWord
        public var otherForm = Form.notWord
        /// The dictionary ranks of the two readings (Zipf × 32; 0 is a form
        /// without a frequency), nil when not in the dictionary. Filled with
        /// the forms: learning picks its threshold by them (`LearningOptions.threshold`).
        public var typedRank: UInt8?
        public var otherRank: UInt8?
        /// The reading is a word of the personal lexicon the model does not
        /// know: «a word you often type». Filled by every judgement of two
        /// readings, explained or not.
        public var typedPersonal = false
        public var otherPersonal = false
        /// The reading is a known form of the model, the personal lexicon
        /// aside: a word the lexicon need not observe. Set by every judgement.
        var typedKnown = false
        var otherKnown = false
        /// The fingerprints of the personal readings (`typedPersonal`,
        /// `otherPersonal`): the word judge counts the word with them.
        var typedPersonalWord: UInt64 = 0
        var otherPersonalWord: UInt64 = 0
        /// The languages of the two layouts, e.g. "en" and "ru".
        public var typedLanguage: String?
        public var otherLanguage: String?
        /// The last keys of the word are punctuation as typed, not letters
        /// of the other layout: "ytn," goes to Russian as "нет,", not
        /// "нетб". The switch retypes them as the same marks there.
        public var punctuationKeys = 0

        public init(verdict: Verdict, score: Double, reason: Reason, language: String?, margin: Double = 0,
                    typedForm: Form = .notWord, otherForm: Form = .notWord, typedLanguage: String? = nil,
                    otherLanguage: String? = nil)
        {
            self.verdict = verdict
            self.score = score
            self.reason = reason
            self.language = language
            self.margin = margin
            self.typedForm = typedForm
            self.otherForm = otherForm
            self.typedLanguage = typedLanguage
            self.otherLanguage = otherLanguage
        }
    }

    /// A word longer than this is no word.
    public static let maxScalars = 128

    public let model: LanguageModel
    public var options: Options
    /// `TypoCorrector.Options.contextWeight` of the corrector over this model
    /// (`WordJudge` builds it from here). One number and not the options: a
    /// `Classifier` is copied on the tap thread, and the options hold a set.
    public var typoContextWeight = 0.0

    public init(model: LanguageModel, options: Options = Options()) {
        self.model = model
        self.options = options
    }

    /// Judges a word. Trailing spaces are ignored.
    /// - Parameters:
    ///   - typed: the layout that was active while typing.
    ///   - other: the layout the word may have been meant for.
    /// - Parameter explaining: also fill in `margin`, the forms and the
    ///   languages of the decision, for «why?». Costs a little, so the
    ///   per-word path leaves it off and asks again when it needs the facts.
    public func classify(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, other: LayoutMap,
                         context: Context = Context(), explaining: Bool = false) -> Decision
    {
        var decision = judgeWord(strokes, typed: typed, other: other, context: context, explaining: explaining)
        if startDecides(strokes, typed: typed, other: other, context: context, decision: decision) {
            decision.verdict = .switch(to: other.id)
            decision.reason = .compared
            decision.language = other.language
        }
        return punctuated(strokes, typed: typed, candidates: CollectionOfOne(other), context: context) { word in
            judgeWord(word, typed: typed, other: other, context: context, explaining: explaining)
        } ?? decision
    }

    /// A word typed in Cyrillic that waited for its end (`Options.cyrillicPrefixBits`)
    /// and cannot be weighed there as one word: a URL, a domain, a path, a
    /// token with digits ("реезЖ//" is "http://", "пшергиюсщь" is
    /// "github.com"). The start decides, as it would have inside the word.
    /// What `WordJudge.revertAfterSwitch` would give back after such a
    /// switch stays ("Ghbdtn123!").
    private func startDecides(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, other: LayoutMap,
                              context: Context, decision: Decision) -> Bool
    {
        guard options.cyrillicPrefixBits > 0, context.mode == .automatic, decision.verdict == .keep,
              !decision.typedPersonal, typed.language.flatMap(Script.init(language:)) == .cyrillic
        else { return false }
        // The Latin reading is no word: a mark inside it ("github.com").
        let marksInside = decision.reason == .compared && decision.score == -.infinity
        let guarded = decision.reason == .digits || decision.reason == .passwordLike
        guard marksInside || guarded || decision.reason == .codeLike else { return false }
        let word = strokes.prefix(Self.wordLength(strokes))
        if guarded, Self.isLettersThenDigits(word, typed: typed, shown: other) == true { return false }
        let startsElsewhere = (3...4).contains { length in
            strokes.count >= length
                && impossiblePrefix(strokes.prefix(length), typed: typed, other: other, guardingSlips: true,
                                    waiting: false)
        }
        guard startsElsewhere else { return false }
        // All letters as typed, so it may be a loanword whose "б" or "ю" is a
        // mark in Latin: the letters between the marks must read clearly better
        // there.
        return !marksInside || latinRunsLead(word, typed: typed, other: other) >= options.cyrillicEndBits
    }

    /// Bits the runs of Latin letters of the word cost less than the same keys
    /// read in the typed layout.
    private func latinRunsLead(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, other: LayoutMap) -> Double {
        var lead = 0.0
        var run: [KeyStroke] = []
        func close() {
            guard !run.isEmpty, let latin = cost(run, in: other) else { run.removeAll(); return }
            lead += (cost(run, in: typed) ?? Double(run.count) * options.noiseCost) - latin
            run.removeAll()
        }
        for stroke in strokes {
            if other.text(for: stroke)?.allSatisfy(\.isLetter) == true {
                run.append(stroke)
            } else {
                close()
            }
        }
        close()
        return lead
    }

    /// The n-gram cost of the strokes read in `layout`; nil when they are no word there.
    private func cost(_ strokes: [KeyStroke], in layout: LayoutMap) -> Double? {
        guard let code = layout.language, let language = model.language(code) else { return nil }
        return withUnsafeTemporaryAllocation(of: UInt32.self, capacity: Self.maxScalars) { scalars in
            withUnsafeTemporaryAllocation(of: UInt8.self, capacity: Self.maxScalars) { symbols in
                Reading(strokes, count: strokes.count, in: layout, language: language, scalars: scalars[...],
                        symbols: symbols[...]).flatMap { $0.isWord ? $0.cost : nil }
            }
        }
    }

    /// Letters as `shown` reads them, then digits and marks, and no letter
    /// after them: «Ghbdtn123!», «wowSeems+», «Других60» («Lheub[60»: the `[`
    /// is «х»). After the letters a key counts as a letter only when both
    /// readings read it as one: the marks `, . ; ' [ ]` are letters in the
    /// Russian reading («Ghbdtn123;» ends in «ж»), and no word ends there. A
    /// URL, a path or «Covid-19» has a mark between the letters and the digits.
    /// Nil when a key types nothing.
    static func isLettersThenDigits(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, shown: LayoutMap) -> Bool? {
        var headLength = 0
        var inHead = true
        var digits = false
        var firstAfterHead: Character?
        for stroke in strokes {
            guard let typedText = typed.text(for: stroke), let shownText = shown.text(for: stroke) else { return nil }
            let shownLetter = shownText.allSatisfy(\.isLetter)
            if inHead, shownLetter {
                headLength += 1
                continue
            }
            if inHead {
                inHead = false
                firstAfterHead = typedText.first
            }
            if shownLetter, typedText.allSatisfy(\.isLetter) { return false }
            if typedText.allSatisfy({ $0.isASCII && $0.isNumber }) { digits = true }
        }
        let digitFirst = firstAfterHead.map { $0.isASCII && $0.isNumber } ?? false
        return headLength > 0 && !inHead && (digitFirst || !digits)
    }

    private func judgeWord(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, other: LayoutMap,
                           context: Context, explaining: Bool) -> Decision
    {
        let count = Self.wordLength(strokes)
        guard count > 0 else { return Decision(verdict: .keep, score: 0, reason: .empty, language: nil) }
        guard let typedCode = typed.language, let otherCode = other.language, typedCode != otherCode,
              let typedLanguage = model.language(typedCode), let otherLanguage = model.language(otherCode)
        else { return Decision(verdict: .keep, score: 0, reason: .unsupported, language: nil) }

        return withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 2 * Self.maxScalars) { scalars in
            withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 2 * Self.maxScalars) { symbols in
                let half = Self.maxScalars
                guard var typedReading = Reading(strokes, count: count, in: typed, language: typedLanguage,
                                                 scalars: scalars[0..<half], symbols: symbols[0..<half],
                                                 shortStart: options.cyrillicPrefixBits > 0),
                      var otherReading = Reading(strokes, count: count, in: other, language: otherLanguage,
                                                 scalars: scalars[half...], symbols: symbols[half...],
                                                 shortStart: options.cyrillicPrefixBits > 0)
                else { return Decision(verdict: .keep, score: 0, reason: .tooLong, language: nil) }
                markPersonal(&typedReading, language: typedCode, scalars: scalars[0..<half], context.personal)
                markPersonal(&otherReading, language: otherCode, scalars: scalars[half...], context.personal)
                return decide(typedReading, otherReading, typed: typed, other: other,
                              languages: (typedLanguage, otherLanguage), context: context, explaining: explaining)
            }
        }
    }

    /// Judges a word against every layout it may have been meant for and
    /// answers for one reading. With one candidate it is
    /// `classify(_:typed:other:context:)`.
    ///
    /// A candidate competes only when its language has a model and differs
    /// from the typed one, and, in `.automatic` mode, when it is written in
    /// another script (`switchesAutomatically`): ru ↔ uk never switches by
    /// itself. The competing readings are then of one script, and the model
    /// alone must not pick among them: a Russian word typed on ABC reads the
    /// same, or nearly, in Ukrainian, and a wrong pick leaves the user in a
    /// layout nothing switches back from. So the context picks
    /// (`preferredReading`: the words before, the app's prior, the layout
    /// used last), and another reading wins only when its text differs and
    /// it beats the preferred one by `Options.readingMargin`, scores without
    /// the context's lean: the context counts once, in the pick. `explaining`
    /// fills in the facts of the reading chosen, as for a pair.
    public func classify(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, candidates: [LayoutMap],
                         context: Context = Context(), explaining: Bool = false) -> Decision
    {
        let automatic = context.mode == .automatic
        if candidates.count == 1 {
            let other = candidates[0]
            if automatic, let typedCode = typed.language, let otherCode = other.language,
               !Self.switchesAutomatically(from: typedCode, to: otherCode)
            {
                return Decision(verdict: .keep, score: 0, reason: .unsupported, language: nil)
            }
            return classify(strokes, typed: typed, other: other, context: context, explaining: explaining)
        }
        let decision = judgeWord(strokes, typed: typed, candidates: candidates, context: context,
                                 explaining: explaining)
        return punctuated(strokes, typed: typed, candidates: candidates, context: context) { word in
            judgeWord(word, typed: typed, candidates: candidates, context: context, explaining: explaining)
        } ?? decision
    }

    private func judgeWord(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, candidates: [LayoutMap],
                           context: Context, explaining: Bool) -> Decision
    {
        let automatic = context.mode == .automatic
        let count = Self.wordLength(strokes)
        guard count > 0 else { return Decision(verdict: .keep, score: 0, reason: .empty, language: nil) }
        guard let typedCode = typed.language, let typedLanguage = model.language(typedCode) else {
            return Decision(verdict: .keep, score: 0, reason: .unsupported, language: nil)
        }
        return withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 2 * Self.maxScalars) { scalars in
            withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 2 * Self.maxScalars) { symbols in
                let half = Self.maxScalars
                guard var typedReading = Reading(strokes, count: count, in: typed, language: typedLanguage,
                                                 scalars: scalars[0..<half], symbols: symbols[0..<half],
                                                 shortStart: options.cyrillicPrefixBits > 0)
                else { return Decision(verdict: .keep, score: 0, reason: .tooLong, language: nil) }
                markPersonal(&typedReading, language: typedCode, scalars: scalars[0..<half], context.personal)
                // `bare`: the score without the context, which picks the
                // preferred reading and must not count a second time.
                var readings: [(decision: Decision, language: String, text: UInt64, bare: Double)] = []
                readings.reserveCapacity(candidates.count)
                for other in candidates {
                    guard let otherCode = other.language, otherCode != typedCode,
                          !automatic || Self.switchesAutomatically(from: typedCode, to: otherCode),
                          let otherLanguage = model.language(otherCode)
                    else { continue }
                    // The other half is reused: a decision keeps no pointer into it.
                    guard var otherReading = Reading(strokes, count: count, in: other, language: otherLanguage,
                                                     scalars: scalars[half...], symbols: symbols[half...],
                                                     shortStart: options.cyrillicPrefixBits > 0)
                    else { return Decision(verdict: .keep, score: 0, reason: .tooLong, language: nil) }
                    markPersonal(&otherReading, language: otherCode, scalars: scalars[half...], context.personal)
                    let decision = decide(typedReading, otherReading, typed: typed, other: other,
                                          languages: (typedLanguage, otherLanguage), context: context,
                                          explaining: explaining)
                    readings.append((decision, otherCode, otherReading.exactFingerprint ^ UInt64(otherReading.count),
                                     decision.score - lean(context, toward: otherCode, from: typedCode)))
                }
                guard !readings.isEmpty else {
                    return Decision(verdict: .keep, score: 0, reason: .unsupported, language: nil)
                }
                let preferred = Self.preferredReading(readings.map(\.language), context: context)
                var chosen = preferred
                for index in readings.indices where index != preferred {
                    // The same text is a tie: the context decided it already.
                    guard readings[index].text != readings[preferred].text,
                          readings[index].bare >= readings[preferred].bare + options.readingMargin,
                          readings[index].bare > readings[chosen].bare || chosen == preferred
                    else { continue }
                    chosen = index
                }
                return readings[chosen].decision
            }
        }
    }

    /// "ytn," is "нет," typed on ABC with the comma where ABC has it, and
    /// Russian reads that key as "б": "нетб" is no word, so the whole word
    /// stays, or goes to Russian as "нетб". When it ends in marks the other
    /// layout reads as letters and no candidate has the whole reading in its
    /// dictionary ("[kt," is "хлеб"), `judge` weighs the word without them. A switch
    /// to a known form wins over the decision on the whole word and keeps
    /// the marks (`Decision.punctuationKeys`). Automatic only: a manual
    /// retype converts every key it is given.
    private func punctuated<Strokes: Collection<KeyStroke>>(
        _ strokes: Strokes, typed: LayoutMap, candidates: some Collection<LayoutMap>, context: Context,
        judge: (Strokes.SubSequence) -> Decision
    ) -> Decision? {
        guard context.mode == .automatic else { return nil }
        let count = Self.wordLength(strokes)
        let marks = Self.trailingMarks(strokes, typed: typed, candidates: candidates)
        guard marks > 0 else { return nil }
        // A form the dictionary has, however rare, keeps its last letter:
        // "e;byf." is "ужинаю", not "ужина.".
        for other in candidates where other.language != typed.language {
            if lookUp(strokes, count: count, in: other, personal: context.personal)?.rank != nil { return nil }
        }
        var decision = judge(strokes.prefix(count - marks))
        guard case let .switch(to: id) = decision.verdict, let target = candidates.first(where: { $0.id == id }),
              isKnownWord(strokes, count: count - marks, in: target, personal: context.personal)
        else { return nil }
        decision.punctuationKeys = marks
        return decision
    }

    /// The word in `layout`, switched there inside it from `source`
    /// (`impossiblePrefix`): how many letters at its end `source` types as
    /// marks and are marks. "ytn" went to Russian as "нет", and the comma
    /// typed next on the ABC comma key is "б" there: "нетб" is no known form
    /// and "нет" is, so 1. "хлеб" is a word: 0. A word of `personal` is a
    /// known form here too: "Lfirf," gives "Дашка,".
    public func marksAfterSwitch(_ strokes: some Collection<KeyStroke>, in layout: LayoutMap,
                                 from source: LayoutMap, personal: PersonalLexicon = .off) -> Int
    {
        let marks = Self.trailingMarks(strokes, typed: source, candidates: CollectionOfOne(layout))
        let count = Self.wordLength(strokes)
        // The letters were typed in `layout` and read there as typed, so
        // they win unless the dictionary has never seen the word at all:
        // "ужинаю" is rare, but there.
        guard marks > 0, lookUp(strokes, count: count, in: layout, personal: personal)?.rank == nil,
              isKnownWord(strokes, count: count - marks, in: layout, personal: personal)
        else { return 0 }
        return marks
    }

    /// Whether a 1–2 letter word kept by the rule of short words goes to
    /// `other` with the word after it, which switched there
    /// (`Options.shortWordsCarried`). The word after says the words before
    /// it may be in its language too, and lifts what kept the short word:
    /// the word before it in the typed language. So the short word is
    /// judged again as without context: it goes when its reading there is a
    /// frequent form (`Options.shortWordRank`) more frequent than the typed
    /// one by a unit of Zipf, by every guard before the rule, and ends in no
    /// mark. "d" before "ghbdtn" is "в"; "I" before it stays: "Ш" is no
    /// frequent word; "N" before "xtkjdtr" stays too: "т" is not that much
    /// more frequent than "n".
    public func carriesShortWord(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, other: LayoutMap,
                                 personal: PersonalLexicon = .off) -> Bool
    {
        let decision = classify(strokes, typed: typed, other: other,
                                context: Context(recent: RecentLanguages(), personal: personal))
        return decision.verdict == .switch(to: other.id) && decision.reason == .shortWord
            && decision.punctuationKeys == 0
    }

    /// "..." and no more.
    static let maxPunctuationKeys = 3

    /// How many keys at the end of the word type marks in `typed` and
    /// letters in some candidate (`isMarkOnLetter`), with a letter before
    /// them: one mark, or the same one again ("..."). "Uj:;'" is no sentence
    /// end, but noise: 0.
    private static func trailingMarks(_ strokes: some Collection<KeyStroke>, typed: LayoutMap,
                              candidates: some Collection<LayoutMap>) -> Int
    {
        let count = wordLength(strokes)
        var marks = 0
        var mark: KeyStroke?
        var mixed = false
        var index = 0
        for stroke in strokes {
            guard index < count else { break }
            index += 1
            if isMarkOnLetter(stroke, typed: typed, candidates: candidates) {
                if marks > 0, stroke != mark { mixed = true }
                mark = stroke
                marks += 1
            } else {
                marks = 0
                mixed = false
            }
        }
        guard !mixed, marks <= maxPunctuationKeys, marks < count else { return 0 }
        return marks
    }

    /// The key types a mark that ends a word in a sentence in `typed`
    /// (`, . ; :`) and a letter in some candidate ("б" "ю" "ж" "Ж"). Not a
    /// quote or a bracket: "kjc\"" is no "лос", but noise.
    private static func isMarkOnLetter(_ stroke: KeyStroke, typed: LayoutMap,
                                       candidates: some Collection<LayoutMap>) -> Bool
    {
        guard !stroke.modifiers.contains(.option), let text = typed.text(for: stroke) else { return false }
        var scalars = text.unicodeScalars.makeIterator()
        guard let scalar = scalars.next(), scalars.next() == nil else { return false }
        switch scalar.value {
        case 0x2C, 0x2E, 0x3B, 0x3A: break
        default: return false
        }
        for other in candidates where other.language != typed.language {
            guard let otherText = other.text(for: stroke) else { continue }
            if otherText.unicodeScalars.allSatisfy(\.properties.isAlphabetic) { return true }
        }
        return false
    }

    /// The first `count` strokes read in `layout` as a known form of its
    /// language, or a word of `personal`.
    private func isKnownWord(_ strokes: some Collection<KeyStroke>, count: Int, in layout: LayoutMap,
                             personal: PersonalLexicon) -> Bool
    {
        guard let form = lookUp(strokes, count: count, in: layout, personal: personal), form.isWord else {
            return false
        }
        return form.rank.map { $0 == 0 || $0 >= options.knownRank } ?? false
    }

    /// The first `count` strokes read in `layout`: a word or not, and its
    /// rank in the dictionary, nil when it is not there; a word of
    /// `personal` the model does not know has `Options.personalRank`. Nil
    /// when the language has no model.
    private func lookUp(_ strokes: some Collection<KeyStroke>, count: Int, in layout: LayoutMap,
                        personal: PersonalLexicon) -> (isWord: Bool, rank: UInt8?)?
    {
        guard let code = layout.language, let language = model.language(code) else { return nil }
        return withUnsafeTemporaryAllocation(of: UInt32.self, capacity: Self.maxScalars) { scalars in
            withUnsafeTemporaryAllocation(of: UInt8.self, capacity: Self.maxScalars) { symbols in
                guard var reading = Reading(strokes, count: count, in: layout, language: language,
                                            scalars: scalars[...], symbols: symbols[...])
                else { return nil }
                markPersonal(&reading, language: code, scalars: scalars[...], personal)
                return (reading.isWord, reading.rank)
            }
        }
    }

    /// The candidates in the order a manual retype walks them: the most
    /// plausible reading first (`.manual` scores with the word's context),
    /// a candidate without a model after the scored ones, ties in the given
    /// order.
    public func ranked(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, candidates: [LayoutMap],
                       context: Context = Context(mode: .manual)) -> [LayoutMap]
    {
        guard candidates.count > 1 else { return candidates }
        var context = context
        context.mode = .manual
        let scored = candidates.enumerated().map { index, other -> (index: Int, score: Double) in
            guard other.language != typed.language, let code = other.language, model.language(code) != nil else {
                return (index, -.infinity)
            }
            let decision = classify(strokes, typed: typed, other: other, context: context)
            return (index, decision.reason == .compared ? decision.score : -.infinity)
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .map { candidates[$0.index] }
    }

    /// Which of the competing languages the context points to: the latest
    /// of the words before that is one of them, else the language the app's
    /// prior leans to, else the first candidate (`LayoutState` lists the
    /// layout used last first).
    static func preferredReading(_ languages: [String], context: Context) -> Int {
        for index in 0..<context.recent.count {
            if let language = context.recent[index], let found = languages.firstIndex(of: language) { return found }
        }
        var best = 0
        if !context.prior.isEmpty {
            for index in languages.indices.dropFirst()
                where context.prior.lean(toward: languages[index], from: languages[best]) > 0
            {
                best = index
            }
        }
        return best
    }

    /// The script of a language's alphabet, for the rule of automatic switching.
    public enum Script: Hashable, Sendable {
        case latin, cyrillic

        static let cyrillicLanguages: Set<String> = ["ru", "uk", "be", "bg", "kk", "ky", "mk", "mn", "sr", "tg", "tt"]
        static let latinLanguages: Set<String> = [
            "en", "de", "fr", "es", "it", "pt", "nl", "pl", "cs", "sk", "sl", "hr", "ro", "hu", "sv", "nb", "nn",
            "no", "da", "fi", "et", "lv", "lt", "tr", "az", "uz", "ca", "ga", "is", "mt", "sq", "id", "ms", "vi",
        ]

        public init?(language: String) {
            if Self.cyrillicLanguages.contains(language) {
                self = .cyrillic
            } else if Self.latinLanguages.contains(language) {
                self = .latin
            } else {
                return nil
            }
        }
    }

    /// Whether automatic switching may go from a word in `typed` to `other`:
    /// only between a Latin and a Cyrillic language (docs/PLAN.md, stage 8,
    /// «ru ↔ uk автоматически»). ru and uk differ in a few keys (ы/і, э/є,
    /// ъ/ї); telling them apart is language detection, not a wrong layout.
    /// A manual retype goes between any two.
    public static func switchesAutomatically(from typed: String, to other: String) -> Bool {
        guard let from = Script(language: typed), let to = Script(language: other) else { return false }
        return from != to
    }

    /// Whether the word so far cannot start a word in the active layout's
    /// language, but can in the other's: "ghb" is no English start, "при" is a
    /// Russian one. Cheap enough for every key stroke; needs 3 or 4 letters.
    public func impossiblePrefix(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, other: LayoutMap) -> Bool {
        impossiblePrefix(strokes, typed: typed, other: other, guardingSlips: true)
    }

    /// `impossiblePrefix`; with `guardingSlips` false it ignores the slip
    /// guard (`isSlipOfCommonWord`): what the answer would be without it.
    func impossiblePrefix(_ strokes: some Collection<KeyStroke>, typed: LayoutMap, other: LayoutMap,
                          guardingSlips: Bool, waiting: Bool = true) -> Bool {
        let count = Self.wordLength(strokes)
        guard count >= 3, let typedCode = typed.language, let otherCode = other.language, typedCode != otherCode,
              let typedLanguage = model.language(typedCode), let otherLanguage = model.language(otherCode)
        else { return false }
        return withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 2 * Self.maxScalars) { scalars in
            withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 2 * Self.maxScalars) { symbols in
                let half = Self.maxScalars
                guard let typedReading = Reading(strokes, count: count, in: typed, language: typedLanguage,
                                                 scalars: scalars[0..<half], symbols: symbols[0..<half]),
                      let otherReading = Reading(strokes, count: count, in: other, language: otherLanguage,
                                                 scalars: scalars[half...], symbols: symbols[half...]),
                      typedReading.isWord, otherReading.isWord,
                      typedReading.coreStart == 0, typedReading.letters == typedReading.count,
                      otherReading.coreStart == 0, otherReading.letters == otherReading.count,
                      typedReading.upperInside == 0
                else { return false }
                let length = min(4, typedReading.letters)
                let typedPrefix = UnsafeBufferPointer(rebasing: symbols[0..<length])
                let otherPrefix = UnsafeBufferPointer(rebasing: symbols[half..<half + length])
                guard !typedLanguage.isPossiblePrefix(typedPrefix), otherLanguage.isPossiblePrefix(otherPrefix) else {
                    return false
                }
                // Typed in Cyrillic: a loanword or a typo starts like no word
                // too, so the Latin reading must be clearly the likelier one.
                if waiting, options.cyrillicPrefixBits > 0, Script(language: typedCode) == .cyrillic,
                   typedReading.cost - otherReading.cost < options.cyrillicPrefixBits
                {
                    return false
                }
                // A slip of a common word of its own language: let the end of the word decide.
                return !guardingSlips || !isSlipOfCommonWord(strokes, in: typed)
            }
        }
    }

    /// A word of this many letters or fewer is a short word: `compare` decides
    /// it by the rule of short words (`Options.shortWordRank`, `Reason.shortWord`),
    /// and the personal lexicon leaves it alone (`PersonalOptions.minLetters`).
    static let shortWordLetters = 2
    /// The rank from which the typed reading of a short word at a sentence
    /// start, after a sentence in its own language, stays whatever the other
    /// reading is (Zipf 3, the lowest of `class.short`). Checked on sets the
    /// bar never saw (words of Zipf 2,5–3, other sentences) against 64 to 128:
    /// lower keeps more wrong-layout words as typed, for a harm that weighs
    /// next to nothing (docs/classifier.md, «Короткие слова»).
    static let sentenceStartKeepRank = 96

    /// Strokes up to the last one that is not a space.
    static func wordLength(_ strokes: some Collection<KeyStroke>) -> Int {
        var length = 0
        var index = 0
        for stroke in strokes {
            index += 1
            if stroke.keyCode != KeyCode.space { length = index }
        }
        return length
    }

    private func decide(_ typed: Reading, _ other: Reading, typed typedLayout: LayoutMap, other otherLayout: LayoutMap,
                        languages: (typed: LanguageModel.Language, other: LanguageModel.Language),
                        context: Context, explaining: Bool) -> Decision
    {
        var decision = compare(typed, other, typed: typedLayout, other: otherLayout, languages: languages,
                               context: context)
        // Always: the word judge leaves a personal word to no typo step,
        // and asking again would cost a reading of the word.
        decision.typedPersonal = typed.personal
        decision.otherPersonal = other.personal
        // Only for a lexicon that is on: the word judge asks for nothing else.
        if context.personal.isOn {
            decision.typedPersonalWord = typed.personalFingerprint
            decision.otherPersonalWord = other.personalFingerprint
            decision.typedKnown = !typed.personal && typed.isWord && isKnown(typed)
            decision.otherKnown = !other.personal && other.isWord && isKnown(other)
        }
        guard explaining else { return decision }
        decision.margin = isKnown(other) ? options.threshold : options.threshold + options.unknownWordExtra
        decision.typedForm = form(of: typed)
        decision.otherForm = form(of: other)
        decision.typedRank = typed.rank
        decision.otherRank = other.rank
        decision.typedLanguage = typedLayout.language
        decision.otherLanguage = otherLayout.language
        return decision
    }

    private func form(of reading: Reading) -> Form {
        guard reading.isWord else { return .notWord }
        if isKnown(reading) { return .known }
        return reading.rank == nil ? .unknown : .rare
    }

    /// The lowest Russian rank of a unit of measure ("тб" 107, "мг" 128); the words without a vowel that
    /// read as English function words stand lower ("ьн" is "my" 45, "тщ" "no" 61, "фт" "an" 89) or are no
    /// word at all ("щк" is "or", "фь" "am"). Checked on the model: no unit is under it, and no English word
    /// but "a", "i" and "in" (Russian "ф", "ш", "шт" are frequent) is over it.
    static let unitMinRank = 100

    /// A unit of measure typed in a Cyrillic layout, after a number: a word without a vowel that the
    /// Russian model knows as frequent ("шт", "кг", "мб", "гб", "см", "мл", "дн", "г", "л"), or a word the
    /// model knows as frequent whose English reading ends in a mark in place of a letter ("руб" is "he,":
    /// the short-word rule would switch it). A word with a vowel and no mark ("ещ" is "to", "ща" is "of",
    /// "га") is no unit, and neither is a vowelless word the model does not know or knows as rare
    /// ("щк" is "or", "ьн" is "my"): those are English typed on Russian keys.
    private func isUnit(_ typed: Reading, _ other: Reading) -> Bool {
        typed.isWord && Int(typed.rank ?? 0) >= Self.unitMinRank && (typed.vowels == 0 || other.symbols > 0)
    }

    /// What lets a word that waited switch on any lead of the Latin reading:
    /// that reading is in the dictionary and reads like a word ("github",
    /// "gpt"), or the typed one has no vowel and no capital inside, as no word
    /// of its language ("зтзь" is "pnpm").
    private func cheaperIsEnough(_ typed: Reading, _ other: Reading) -> Bool {
        other.rank != nil && plausible(other) || typed.vowels == 0 && typed.upperInside == 0
    }

    private func compare(_ typed: Reading, _ other: Reading, typed typedLayout: LayoutMap, other otherLayout: LayoutMap,
                         languages: (typed: LanguageModel.Language, other: LanguageModel.Language),
                         context: Context) -> Decision
    {
        let typedCode = typedLayout.language
        let otherCode = otherLayout.language
        let automatic = context.mode == .automatic

        if automatic, typed.digits > 0 || other.digits > 0 {
            return Decision(verdict: .keep, score: 0, reason: .digits, language: nil)
        }
        if automatic, model.isKept(typed.exactFingerprint) {
            return Decision(verdict: .keep, score: 0, reason: .kept, language: nil)
        }
        // Both readings must look like a password: a closing quote typed in
        // the wrong layout reads as a capital in the other ("water?\"" is "цфеук?Э").
        if automatic, typed.isPasswordLike, other.isPasswordLike {
            return Decision(verdict: .keep, score: 0, reason: .passwordLike, language: nil)
        }
        guard other.isWord else {
            // The other reading is no word, so there is nothing to switch to.
            let language = typed.isWord && plausible(typed) ? typedCode : nil
            return Decision(verdict: .keep, score: -.infinity, reason: typed.isWord ? .compared : .codeLike,
                            language: language)
        }

        // Costs in bits. A typed reading that is no word costs as much as noise.
        let typedCost = typed.isWord ? typed.cost - bonus(typed) : Double(typed.count) * options.noiseCost
        let otherCost = other.cost - bonus(other)
        var score = typedCost - otherCost
        score += options.openerBonus * Double(typed.openers - other.openers)
        score += lean(context, toward: otherCode, from: typedCode)

        guard automatic else {
            let wins = !typed.isWord || score > 0
            return Decision(verdict: wins ? .switch(to: otherLayout.id) : .keep, score: score, reason: .compared,
                            language: wins ? otherCode : typedCode)
        }

        // The end of a word that waited (`Options.cyrillicEndBits`).
        // It goes when the Latin reading is far cheaper, or is cheaper at all
        // and `cheaperIsEnough`.
        let startsElsewhere = options.cyrillicPrefixBits > 0 && options.cyrillicEndBits > 0
            && typed.isWord && !typed.personal && other.letters > Self.shortWordLetters
            && typedCode.flatMap(Script.init(language:)) == .cyrillic
            && (!typed.shortStartPossible && other.shortStartPossible || !typed.prefixPossible && other.prefixPossible)
            && (score >= options.cyrillicEndBits && plausible(other) || score > 0 && cheaperIsEnough(typed, other))
        guard startsElsewhere || plausible(other, carries: true) else {
            let typedPlausible = typed.isWord && plausible(typed)
            return Decision(verdict: .keep, score: score, reason: typedPlausible ? .compared : .noise,
                            language: typedPlausible ? typedCode : nil)
        }
        let known = isKnown(other)
        let margin = known ? options.threshold : options.threshold + options.unknownWordExtra
        if other.letters <= Self.shortWordLetters {
            // Too short for the n-grams: the dictionary and the context decide.
            // The typed reading may carry a symbol ("t`" is "её") but must
            // have a letter: "{" is no reason to type "х".
            let frequent = (other.rank ?? 0) >= options.shortWordRank
            let typedRank = typed.isWord ? (typed.rank ?? 0) : 0
            // The pairs of the model move the rank the other reading counts
            // for: `wordContext` bits are `rankUnitsPerBit` units each. Asked
            // only where the rank is compared, and not at all while the
            // limit is 0.
            func shift() -> Int {
                Int((wordContext(typed, other, languages: languages, typedCode: typedCode, otherCode: otherCode,
                                 context: context) * TypoCorrector.Options.rankUnitsPerBit).rounded())
            }
            // A sentence start judged as without context: the sentence before
            // says little about the language of the next one.
            let fresh = options.shortWordSentenceStart && context.startsSentence
            let wins: Bool
            if typed.letters == 0 || (context.followsNumber && otherCode == "en" && isUnit(typed, other))
                || (!fresh && context.previousLanguage == typedCode && !isMixed(context.recent, typedCode, otherCode))
            {
                wins = false
            } else if !fresh, context.previousLanguage == otherCode {
                wins = frequent && Int(typedRank) < Int(other.rank ?? 0) + shift()
            } else {
                // A sentence start after a sentence in the typed language: a
                // correct short word of it ("C", "vs", "to") would pass the
                // bar of an empty field, so a word the dictionary knows as
                // frequent stays (`Self.sentenceStartKeepRank`).
                let sameLanguage = fresh && context.previousLanguage == typedCode
                    && Int(typedRank) >= Self.sentenceStartKeepRank
                wins = !sameLanguage && frequent && Int(typedRank) + 32 <= Int(other.rank ?? 0) + shift()
            }
            return Decision(verdict: wins ? .switch(to: otherLayout.id) : .keep, score: score, reason: .shortWord,
                            language: wins ? otherCode : (typed.isWord && plausible(typed) ? typedCode : nil))
        }
        if !typed.isWord {
            // "ghbdtn^" against "привет,": the typed reading has a symbol, so
            // the other one must carry the switch by itself.
            let wins = score >= margin
            return Decision(verdict: wins ? .switch(to: otherLayout.id) : .keep, score: score, reason: .compared,
                            language: wins ? otherCode : nil)
        }
        if !startsElsewhere, typed.upperInside > 0, typed.lower > 0,
           typed.upperInside > 1 || other.personal || (other.rank ?? 0) < options.mixedCaseRank
        {
            // Shift inside a word, and nothing frequent to switch to: a captcha,
            // a product name, an identifier. A word of the personal lexicon
            // is no frequent form here, whatever `personalRank` says.
            return Decision(verdict: .keep, score: score, reason: .mixedCase, language: nil)
        }
        if !startsElsewhere, !known, typed.cost / Double(typed.letters + 1) < options.noiseCost {
            // Switching to an unknown word needs the typed reading to be noise
            // in its own language: "cokef" reads like English, so it stays.
            return Decision(verdict: .keep, score: score, reason: .bothPlausible, language: nil)
        }
        if score >= margin || startsElsewhere {
            return Decision(verdict: .switch(to: otherLayout.id), score: score, reason: .compared, language: otherCode)
        }
        if score > 0 {
            // The band of doubt: the word before may tip it either way, never
            // further than the limit, and never outside the band.
            let moved = score + wordContext(typed, other, languages: languages, typedCode: typedCode,
                                            otherCode: otherCode, context: context)
            if moved >= margin {
                return Decision(verdict: .switch(to: otherLayout.id), score: score, reason: .compared,
                                language: otherCode)
            }
            if moved > 0 {
                return Decision(verdict: .unsure, score: score, reason: .compared, language: nil)
            }
        }
        return Decision(verdict: .keep, score: score, reason: .compared,
                        language: plausible(typed) ? typedCode : nil)
    }

    /// Bits the word before gives the other reading over the typed one: the
    /// lift of the pair (previous word, other) minus that of (previous word,
    /// typed), each only when the previous word is in the language of that
    /// reading and the model has the pair; between `±wordContextLimit`.
    /// A pair that is not in the table says nothing (`Language.pairLift`),
    /// so it counts 0. No lookup at all while the limit is 0.
    private func wordContext(_ typed: Reading, _ other: Reading,
                             languages: (typed: LanguageModel.Language, other: LanguageModel.Language),
                             typedCode: String?, otherCode: String?, context: Context) -> Double
    {
        let limit = options.wordContextLimit
        guard limit > 0, context.mode == .automatic, let previous = context.previousWord else { return 0 }
        func bits(_ reading: Reading, _ code: String?, _ language: LanguageModel.Language) -> Double {
            guard reading.isWord, code == previous.language,
                  let lift = language.pairLift(previous: previous.fingerprint, word: reading.fingerprint)
            else { return 0 }
            return Double(lift) / 8
        }
        return min(limit, max(-limit, bits(other, otherCode, languages.other) - bits(typed, typedCode, languages.typed)))
    }

    /// Bits the words before give the other reading: `contextBonus` for the
    /// previous word in the other language, `contextDecay` times less for
    /// each word further back; in a mixed sentence the previous word alone.
    /// What the words before and the app's prior add to the score of `other`.
    private func lean(_ context: Context, toward other: String?, from typed: String?) -> Double {
        var lean = contextLean(context.recent, toward: other, from: typed)
        if !context.prior.isEmpty {
            let prior = options.priorScale * context.prior.lean(toward: other, from: typed)
            lean += min(options.priorLimit, max(-options.priorLimit, prior))
        }
        return lean
    }

    private func contextLean(_ recent: RecentLanguages, toward other: String?, from typed: String?) -> Double {
        if isMixed(recent, typed, other) {
            if recent.latest == other { return options.contextBonus }
            if recent.latest == typed { return -options.contextBonus }
            return 0
        }
        var lean = 0.0
        var weight = options.contextBonus
        for index in 0..<recent.count {
            if let language = recent[index] {
                if language == other { lean += weight }
                if language == typed { lean -= weight }
            }
            weight *= options.contextDecay
            if weight == 0 { break }
        }
        return lean
    }

    /// The words before are in both languages: the sentence mixes them.
    private func isMixed(_ recent: RecentLanguages, _ typed: String?, _ other: String?) -> Bool {
        guard recent.count > 1, let typed, let other else { return false }
        var seenTyped = false
        var seenOther = false
        for index in 0..<recent.count {
            let language = recent[index]
            if language == typed { seenTyped = true }
            if language == other { seenOther = true }
        }
        return seenTyped && seenOther
    }

    /// A known form, or cheap enough per letter not to be noise. A reading
    /// that `carries` a switch without the dictionary must be cheaper still
    /// and start like some word of the language.
    private func plausible(_ reading: Reading, carries: Bool = false) -> Bool {
        if isKnown(reading) { return true }
        let bound = carries ? options.unknownNoiseCost : options.noiseCost
        // Unknown and short: too little to go on.
        if carries, !reading.prefixPossible || reading.letters < 4 { return false }
        return reading.cost / Double(reading.letters + 1) <= bound
    }

    /// In the dictionary with a frequency worth the name, or a form without one.
    func isKnown(_ reading: Reading) -> Bool {
        guard let rank = reading.rank else { return false }
        return rank == 0 || rank >= options.knownRank
    }

    private func bonus(_ reading: Reading) -> Double {
        guard let rank = reading.rank else { return 0 }
        let zipf = rank == 0 ? 2.5 : Double(rank) / 32
        return options.dictionaryBonus + options.rankBonus * max(0, zipf - 1.5)
    }
}

/// One reading of the strokes: the text a layout types for them, measured
/// against one language.
struct Reading {
    /// Scalars typed, wrappers included.
    var count = 0
    /// The word without wrapping quotes, brackets and trailing punctuation.
    var coreStart = 0
    var coreEnd = 0
    /// Letters and joiners of the language inside the core.
    var letters = 0
    /// Characters inside the core that are neither letters nor digits.
    var coreSymbols = 0
    /// Characters anywhere that are neither letters nor digits, wrappers included.
    var symbols = 0
    /// Quotes and brackets stripped from the start.
    var openers = 0
    var digits = 0
    /// Cyrillic vowels among the letters ("шт" has none): the mark of an abbreviation.
    var vowels = 0
    var upper = 0
    var lower = 0
    /// Capitals after the first character of the core.
    var upperInside = 0
    /// Folded fingerprint of the core, for the dictionary.
    var fingerprint: UInt64 = 0
    /// Exact fingerprint of the core, for the never-switch list.
    var exactFingerprint: UInt64 = 0
    /// n-gram cost in bits; meaningful when `isWord` and `measured`.
    var cost = 0.0
    /// Whether `cost` was measured (`init(…, measuring:)`).
    private(set) var measured = false
    var rank: UInt8?
    /// Whether some word of the language starts with its first 3–4 letters.
    var prefixPossible = true
    /// The same of the first 3 letters alone.
    var shortStartPossible = true
    /// A word of the personal lexicon the model does not know: `rank` is
    /// `Classifier.Options.personalRank` then (`Classifier.markPersonal`).
    var personal = false
    /// Its fingerprint in the lexicon, when `personal`: the observation of
    /// the word takes it instead of hashing the word a second time.
    var personalFingerprint: UInt64 = 0

    /// The ASCII digits "0" to "9".
    static func isDigit(_ scalar: UInt32) -> Bool {
        scalar >= 0x30 && scalar <= 0x39
    }

    /// The vowels of the Cyrillic alphabets of the model (ru, uk, be, kk), folded to lower case.
    static func isCyrillicVowel(_ scalar: UInt32) -> Bool {
        switch scalar {
        case 0x430, 0x435, 0x451, 0x438, 0x43E, 0x443, 0x44B, 0x44D, 0x44E, 0x44F, 0x456, 0x457, 0x454, 0x4E9, 0x4B1,
             0x4AF, 0x4D9, 0x4E3: true
        default: false
        }
    }

    /// The hyphen-minus, which joins the parts of a word.
    static let hyphen: UInt32 = 0x2D

    /// Only letters (and digits, which the automatic mode refuses earlier)
    /// inside the core: a word the model can measure.
    var isWord: Bool { letters > 0 && coreSymbols == 0 }

    /// Longer than 6, a capital after the first character, small letters and
    /// a symbol: the plan's rule for a password in an ordinary field. A
    /// capital only at the start is a sentence start, not a password.
    var isPasswordLike: Bool { count > 6 && upperInside > 0 && lower > 0 && symbols > 0 }

    /// Leading and trailing characters that wrap a word in text. A character
    /// that is a letter of the language (`[` is `х` in Russian) is not a wrapper.
    private static func isOpening(_ scalar: UInt32) -> Bool {
        switch scalar {
        case 0x22, 0x27, 0x28, 0x5B, 0x7B, 0xAB, 0x2018, 0x201C, 0x201E, 0x2039, 0xBF, 0xA1: true
        default: false
        }
    }

    private static func isClosing(_ scalar: UInt32) -> Bool {
        switch scalar {
        case 0x22, 0x27, 0x29, 0x5D, 0x7D, 0xBB, 0x2019, 0x201D, 0x203A, 0x2C, 0x2E, 0x3B, 0x3A, 0x21, 0x3F, 0x2026: true
        default: false
        }
    }

    /// Reads `count` strokes. `nil` when they type more scalars than fit.
    /// - Parameter measuring: also its n-gram `cost` and `prefixPossible`;
    ///   without, only what the form and the rank need (the personal
    ///   lexicon's checks, on every word).
    init?(_ strokes: some Collection<KeyStroke>, count: Int, in layout: LayoutMap, language: LanguageModel.Language,
          scalars: Slice<UnsafeMutableBufferPointer<UInt32>>, symbols: Slice<UnsafeMutableBufferPointer<UInt8>>,
          measuring: Bool = true, shortStart: Bool = false)
    {
        let scalars = UnsafeMutableBufferPointer(rebasing: scalars)
        let symbols = UnsafeMutableBufferPointer(rebasing: symbols)
        var index = 0
        for stroke in strokes.prefix(count) {
            if let text = layout.text(for: stroke) {
                for scalar in text.unicodeScalars {
                    guard index < scalars.count else { return nil }
                    scalars[index] = scalar.value
                    index += 1
                }
            } else {
                // A dead key or a key that types nothing: not a letter.
                guard index < scalars.count else { return nil }
                scalars[index] = 0xFFFF
                index += 1
            }
        }
        self.count = index
        coreEnd = index
        // An apostrophe is a letter inside an English word ("don't") but a
        // quote at its edge ('verb').
        func isWrapper(_ scalar: UInt32, opening: Bool) -> Bool {
            guard opening ? Self.isOpening(scalar) : Self.isClosing(scalar) else { return false }
            return scalar == 0x27 || !language.isLetter(scalar)
        }
        while coreStart < coreEnd, isWrapper(scalars[coreStart], opening: true) {
            coreStart += 1
            self.symbols += 1
            openers += 1
        }
        while coreEnd > coreStart, isWrapper(scalars[coreEnd - 1], opening: false) {
            coreEnd -= 1
            self.symbols += 1
        }

        var folded = ModelFormat.Fingerprint()
        var exact = ModelFormat.Fingerprint()
        for position in coreStart..<coreEnd {
            let scalar = scalars[position]
            let foldedScalar = ModelFormat.fold(scalar)
            folded.add(foldedScalar)
            exact.add(scalar)
            if Self.isDigit(scalar) {
                digits += 1
                continue
            }
            let symbol = language.symbol(scalar)
            if symbol >= 2 {
                symbols[letters] = symbol
                if Self.isCyrillicVowel(foldedScalar) { vowels += 1 }
                letters += 1
                if foldedScalar != scalar {
                    upper += 1
                    if position > coreStart { upperInside += 1 }
                } else {
                    lower += 1
                }
            } else {
                coreSymbols += 1
                self.symbols += 1
            }
        }
        fingerprint = folded.value
        exactFingerprint = exact.value
        guard isWord else { return }
        rank = language.rank(of: fingerprint)
        measured = measuring
        if measuring, letters >= 3 {
            prefixPossible = language.isPossiblePrefix(UnsafeBufferPointer(rebasing: symbols[0..<min(4, letters)]))
            shortStartPossible = !shortStart || letters == 3 ? prefixPossible
                : language.isPossiblePrefix(UnsafeBufferPointer(rebasing: symbols[0..<3]))
        }

        // Hyphens join words: "кто-то", "out-of-date". The word lists rarely
        // have them, so each part is measured and looked up on its own.
        let hyphen = language.symbol(Self.hyphen)
        var start = 0
        var parts = 0
        var partRank: UInt8 = 255
        var partsKnown = true
        for position in 0...letters where position == letters || symbols[position] == hyphen {
            if position > start {
                if measuring { cost += language.cost(UnsafeBufferPointer(rebasing: symbols[start..<position])) }
                parts += 1
                if rank == nil, partsKnown {
                    var part = ModelFormat.Fingerprint()
                    var index = coreStart
                    var seen = 0
                    while index < coreEnd, seen < position {
                        let scalar = ModelFormat.fold(scalars[index])
                        if language.symbol(scalar) >= 2 {
                            if seen >= start { part.add(scalar) }
                            seen += 1
                        }
                        index += 1
                    }
                    if let known = language.rank(of: part.value) {
                        partRank = min(partRank, known)
                    } else {
                        partsKnown = false
                    }
                }
            }
            start = position + 1
        }
        if rank == nil, parts >= 2, partsKnown { rank = partRank }
    }
}

/// The session format records the options of the classifier it ran with
/// (`ClassifierSpec`), and `perekey-eval replay compare --candidate-options`
/// reads a candidate's. A key left out keeps its default, so a candidate
/// names only what it changes: `{"threshold": 12}`.
extension Classifier.Options: Codable {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case threshold, readingMargin, unknownWordExtra, noiseCost, unknownNoiseCost, openerBonus, dictionaryBonus,
             rankBonus, knownRank, mixedCaseRank, contextBonus, contextDecay, priorLimit, priorScale, shortWordRank,
             personalRank, personalNoiseCost, wordContextLimit, shortWordSentenceStart, shortWordsCarried,
             typoWordRank, typoWordGap, cyrillicPrefixBits, cyrillicEndBits
    }

    /// The keys the file format knows, one per stored property (a test holds
    /// them to `Mirror`). `--candidate-options` rejects any other key.
    public static var codingKeyNames: [String] { CodingKeys.allCases.map(\.rawValue) }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        func read<Value: Decodable>(_ key: CodingKeys, _ value: inout Value) throws {
            if let found = try container.decodeIfPresent(Value.self, forKey: key) { value = found }
        }
        try read(.threshold, &threshold)
        try read(.readingMargin, &readingMargin)
        try read(.unknownWordExtra, &unknownWordExtra)
        try read(.noiseCost, &noiseCost)
        try read(.unknownNoiseCost, &unknownNoiseCost)
        try read(.openerBonus, &openerBonus)
        try read(.dictionaryBonus, &dictionaryBonus)
        try read(.rankBonus, &rankBonus)
        try read(.knownRank, &knownRank)
        try read(.mixedCaseRank, &mixedCaseRank)
        try read(.contextBonus, &contextBonus)
        try read(.contextDecay, &contextDecay)
        try read(.priorLimit, &priorLimit)
        try read(.priorScale, &priorScale)
        try read(.shortWordRank, &shortWordRank)
        try read(.personalRank, &personalRank)
        try read(.personalNoiseCost, &personalNoiseCost)
        try read(.wordContextLimit, &wordContextLimit)
        try read(.shortWordSentenceStart, &shortWordSentenceStart)
        try read(.shortWordsCarried, &shortWordsCarried)
        try read(.typoWordRank, &typoWordRank)
        try read(.typoWordGap, &typoWordGap)
        try read(.cyrillicPrefixBits, &cyrillicPrefixBits)
        try read(.cyrillicEndBits, &cyrillicEndBits)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(threshold, forKey: .threshold)
        try container.encode(readingMargin, forKey: .readingMargin)
        try container.encode(unknownWordExtra, forKey: .unknownWordExtra)
        try container.encode(noiseCost, forKey: .noiseCost)
        try container.encode(unknownNoiseCost, forKey: .unknownNoiseCost)
        try container.encode(openerBonus, forKey: .openerBonus)
        try container.encode(dictionaryBonus, forKey: .dictionaryBonus)
        try container.encode(rankBonus, forKey: .rankBonus)
        try container.encode(knownRank, forKey: .knownRank)
        try container.encode(mixedCaseRank, forKey: .mixedCaseRank)
        try container.encode(contextBonus, forKey: .contextBonus)
        try container.encode(contextDecay, forKey: .contextDecay)
        try container.encode(priorLimit, forKey: .priorLimit)
        try container.encode(priorScale, forKey: .priorScale)
        try container.encode(shortWordRank, forKey: .shortWordRank)
        try container.encode(personalRank, forKey: .personalRank)
        try container.encode(personalNoiseCost, forKey: .personalNoiseCost)
        // Written only when on: the file of a limit of 0 is the file of
        // before the word context, byte for byte.
        if wordContextLimit != 0 { try container.encode(wordContextLimit, forKey: .wordContextLimit) }
        // The rules that are on by default always, whatever their value: a
        // session records the options it ran with, and a record without these
        // keys is one from before the rules (`ClassifierSpec` reads it as off).
        try container.encode(shortWordSentenceStart, forKey: .shortWordSentenceStart)
        try container.encode(shortWordsCarried, forKey: .shortWordsCarried)
        try container.encode(cyrillicPrefixBits, forKey: .cyrillicPrefixBits)
        try container.encode(cyrillicEndBits, forKey: .cyrillicEndBits)
        // Written only when on, as the word context.
        if typoWordRank != 0 {
            try container.encode(typoWordRank, forKey: .typoWordRank)
            try container.encode(typoWordGap, forKey: .typoWordGap)
        }
    }
}
