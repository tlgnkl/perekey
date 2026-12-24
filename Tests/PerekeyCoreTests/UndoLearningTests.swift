// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import PerekeyCore

/// Learning from undos by evidence (docs/classifier.md, «Обучение»).
@Suite struct UndoLearningTests {
    static let textEdit = "com.apple.TextEdit"
    static let notes = "com.apple.Notes"
    static let day = 20_000.0 * 86_400

    static func report(_ channel: UndoChannel = .button, _ followUp: UndoFollowUp = .none, word: String = "jrtq",
                       app: String? = textEdit, threshold: Int = 2) -> UndoReport
    {
        UndoReport(word: word, app: app, channel: channel, followUp: followUp, threshold: threshold,
                   facts: UndoFacts(kind: .layout, decision: nil))
    }

    /// Counts `report` at `seconds`, numbering days from 1970 as the app does.
    @discardableResult
    static func count(_ report: UndoReport, in words: inout WordRules, at seconds: Double = day,
                      options: LearningOptions = LearningOptions()) -> LearningStep
    {
        words.count(report, at: seconds, day: Int(seconds / 86_400), options: options)
    }

    /// No word is learned without an answer: for the tests of the question and the pane.
    static var askOnly: LearningOptions {
        var options = LearningOptions()
        options.undosToLearn = .max
        return options
    }

    // MARK: - Weights and thresholds

    @Test func weights() {
        let options = LearningOptions()
        #expect(options.weight(.button, .none) == 2)
        #expect(options.weight(.shortcut, .none) == 2)
        #expect(options.weight(.backspace, .continued) == 1)
        for followUp in [UndoFollowUp.punctuation, .retyped, .edited, .unknown] {
            #expect(options.weight(.backspace, followUp) == 0)
        }
    }

    @Test func thresholdFollowsTheUndoneDecision() {
        let options = LearningOptions()
        func decision(typed: Classifier.Form, otherRank: UInt8?) -> Classifier.Decision {
            var decision = Classifier.Decision(verdict: .switch(to: Fixture.russian.id), score: 20, reason: .compared,
                                               language: "ru", typedForm: typed, otherForm: .known)
            decision.otherRank = otherRank
            return decision
        }
        #expect(options.threshold(for: decision(typed: .known, otherRank: 200), frequentRank: 160) == 1,
                "the typed reading is a word: likely meant")
        #expect(options.threshold(for: decision(typed: .rare, otherRank: 100), frequentRank: 160) == 1)
        #expect(options.threshold(for: decision(typed: .unknown, otherRank: 120), frequentRank: 160) == 2)
        #expect(options.threshold(for: decision(typed: .notWord, otherRank: 160), frequentRank: 160) == 3,
                "the other reading is frequent: the switch was likely right")
        #expect(options.threshold(for: nil, frequentRank: 160) == 2, "a typo or «ё» has no decision")
    }

    @Test func explainedDecisionCarriesTheRanks() {
        let decision = Desk.classifier.classify(Fixture.abc.strokes("ghbdtn"), typed: Fixture.abc,
                                                other: Fixture.russian, explaining: true)
        #expect(decision.otherRank != nil, "«привет» is in the dictionary")
        #expect(decision.typedRank == nil)
    }

    // MARK: - Counting

    @Test func oneButtonUndoOfAFrequentWordAsksNothingTwoLearn() {
        // «окей»: the other reading is frequent, so it takes 3.
        var words = WordRules()
        let first = Self.count(Self.report(threshold: 3), in: &words)
        #expect(first.outcome == .counted && first.evidence == 2 && first.oldRule == .learn)
        #expect(words.learned.isEmpty, "nothing is learned without asking")
        let second = Self.count(Self.report(threshold: 3), in: &words, at: Self.day + 60)
        #expect(second.outcome == .learned && second.evidence == 4 && second.question == nil)
        #expect(second.learned == LearnedWord(word: "jrtq", learnedAt: Self.day, undoCount: 2,
                                              lastUndoneAt: Self.day + 60, app: Self.textEdit))
        #expect(words.learned == second.learned.map { [$0] })
        #expect(words.candidates.isEmpty)
    }

    @Test func backspaceCountsOnlyWhenTheWordWasKept() {
        var words = WordRules()
        for followUp in [UndoFollowUp.punctuation, .retyped, .edited, .unknown] {
            let step = Self.count(Self.report(.backspace, followUp), in: &words)
            #expect(step.outcome == .noEvidence && step.oldRule == .learn)
        }
        #expect(words.candidates.isEmpty)
        let kept = Self.count(Self.report(.backspace, .continued), in: &words)
        #expect(kept.outcome == .counted && kept.evidence == 1)
        let again = Self.count(Self.report(.backspace, .continued), in: &words, at: Self.day + 60)
        #expect(again.outcome == .learned && again.evidence == 2)
    }

    @Test func anotherDayAddsOne() {
        var words = WordRules()
        Self.count(Self.report(.backspace, .continued, threshold: 3), in: &words)
        let next = Self.count(Self.report(.backspace, .continued, threshold: 3), in: &words, at: Self.day + 86_400)
        #expect(next.evidence == 3 && next.outcome == .learned)
    }

    @Test func aSecondCountedUndoLearnsAfterAnUnansweredQuestion() {
        var words = WordRules()
        #expect(Self.count(Self.report(), in: &words).outcome == .ask)
        #expect(words.candidates.count == 1 && words.learned.isEmpty, "one undo never learns by itself")
        #expect(Self.count(Self.report(.backspace, .punctuation), in: &words).outcome == .noEvidence,
                "only a counted undo learns")
        let again = Self.count(Self.report(.backspace, .continued), in: &words, at: Self.day + 10)
        #expect(again.outcome == .learned && again.evidence == 3)
        #expect(words.isLearned("jrtq", in: Self.textEdit) && !words.isLearned("jrtq", in: Self.notes))
    }

    @Test func theNumberOfUndosToLearnIsAnOption() {
        var options = LearningOptions()
        options.undosToLearn = 3
        var words = WordRules()
        #expect(Self.count(Self.report(), in: &words, options: options).outcome == .ask)
        #expect(Self.count(Self.report(), in: &words, options: options).outcome == .ask)
        #expect(Self.count(Self.report(), in: &words, options: options).outcome == .learned)
    }

    @Test func belowTheThresholdTwoUndosLearnNothing() {
        var words = WordRules()
        for _ in 0..<2 {
            #expect(Self.count(Self.report(.backspace, .continued, threshold: 3), in: &words).outcome == .counted)
        }
        #expect(words.learned.isEmpty)
    }

    @Test func aSecondAppAtItsThresholdLearnsEverywhereWithoutAQuestion() {
        var words = WordRules()
        Self.count(Self.report(), in: &words)
        #expect(Self.count(Self.report(), in: &words).learned?.app == Self.textEdit)
        // One undo in the other app asks, two learn: and two apps are everywhere.
        #expect(Self.count(Self.report(app: Self.notes), in: &words).outcome == .ask)
        let second = Self.count(Self.report(app: Self.notes), in: &words)
        #expect(second.outcome == .learned && second.learned?.app == nil)
        #expect(words.learned.map(\.app) == [nil] && words.candidates.isEmpty)
    }

    @Test func aWordRipeInAnotherAppIsLearnedEverywhere() {
        var words = WordRules()
        Self.count(Self.report(), in: &words) // ripe in TextEdit, not answered
        Self.count(Self.report(app: Self.notes), in: &words)
        #expect(Self.count(Self.report(app: Self.notes), in: &words).learned?.app == nil)
    }

    @Test func noStartsTheUndosOver() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        words.answer(question, .no, at: Self.day)
        #expect(words.candidates.first?.evidence == 0 && words.candidates.first?.undoCount == 0)
        #expect(Self.count(Self.report(), in: &words).outcome == .ask, "one undo after «Нет» is the first again")
        #expect(Self.count(Self.report(), in: &words).outcome == .learned)
    }

    @Test func theUndosAnOlderNoLeftDoNotCount() throws {
        // 0.3.0 zeroed the evidence on «Нет» and kept the undos.
        let json = #"{"learning":2,"candidates":[{"word":"jrtq","app":"com.apple.TextEdit","evidence":0,"threshold":2,"undoCount":2,"firstUndoneAt":1728000000,"lastCountedAt":1728000000,"lastCountedDay":19999}]}"#
        var words = try JSONDecoder().decode(WordRules.self, from: Data(json.utf8))
        let first = Self.count(Self.report(), in: &words)
        #expect(first.outcome == .ask && first.evidence == 2, "no bonus for another day either")
        #expect(words.learned.isEmpty && words.candidates.first?.undoCount == 1)
        #expect(Self.count(Self.report(), in: &words).outcome == .learned)
    }

    /// Learned in TextEdit, then by two undos in Notes, which makes it everywhere.
    static func promoted() -> (words: WordRules, before: WordRules, entry: LearnedWord) {
        var words = WordRules()
        count(report(), in: &words)
        count(report(), in: &words)
        count(report(app: notes), in: &words)
        count(report(.backspace, .continued, app: "other"), in: &words)
        let before = words
        let entry = count(report(app: notes), in: &words, at: day + 1).learned!
        return (words, before, entry)
    }

    @Test func forgetAfterAPromotionKeepsTheEarlierLearning() {
        var (words, before, entry) = Self.promoted()
        #expect(entry.app == nil && words.candidates.isEmpty)
        #expect(words.takeBack(entry, taughtIn: Self.notes, before: before) == entry)
        #expect(words.learned.map(\.app) == [Self.textEdit])
        #expect(words.learned == before.learned)
        #expect(words.candidates.map(\.app) == ["other"], "the count in Notes starts over")
    }

    @Test func aWordForgottenIsLearnedAgain() {
        var (words, before, entry) = Self.promoted()
        words.takeBack(entry, taughtIn: Self.notes, before: before)
        #expect(Self.count(Self.report(app: Self.notes), in: &words).outcome == .ask)
        #expect(Self.count(Self.report(app: Self.notes), in: &words).learned?.app == nil)
    }

    @Test func forgetOfAWordForOneAppLeavesNothingBehind() {
        var words = WordRules()
        Self.count(Self.report(), in: &words)
        let before = words
        let entry = Self.count(Self.report(), in: &words).learned!
        words.takeBack(entry, taughtIn: Self.textEdit, before: before)
        #expect(words.learned.isEmpty && words.candidates.isEmpty)
    }

    @Test func forgetAfterAnAnswerGivesTheOtherAppsBack() throws {
        var words = WordRules()
        Self.count(Self.report(.backspace, .continued, app: Self.notes), in: &words)
        let question = try #require(Self.count(Self.report(), in: &words).question)
        let before = words
        let answered = words.answer(question, .everywhere, at: Self.day)
        let entry = try #require(answered)
        words.takeBack(entry, taughtIn: question.app, before: before)
        #expect(words.learned.isEmpty && words.candidates.map(\.app) == [Self.notes])
    }

    @Test func forgetRestoresNothingOverALaterChange() {
        var (words, before, entry) = Self.promoted()
        Self.count(Self.report(), in: &words, at: Self.day + 9) // one more undo of the learned word
        #expect(words.takeBack(entry, taughtIn: Self.notes, before: before)?.undoCount == entry.undoCount + 1)
        #expect(words.learned.isEmpty && words.candidates.isEmpty)

        var (gone, earlier, taught) = Self.promoted()
        gone.add("jrtq")
        let kept = gone
        #expect(gone.takeBack(taught, taughtIn: Self.notes, before: earlier) == nil)
        #expect(gone == kept)
    }

    @Test func journalLinksAWordMadeEverywhereInSettings() throws {
        var words = WordRules()
        Self.count(Self.report(), in: &words)
        Self.count(Self.report(), in: &words, at: Self.day + 5)
        let merged = words.learnEverywhere("jrtq", at: Self.day + 100)
        let learned = try #require(merged)
        let answer = LearningJournal.Entry(answer: .everywhere, to: LearningQuestion(word: "jrtq", app: Self.textEdit),
                                           learned: learned, at: Self.day + 100)
        let forgot = LearningJournal.Entry(forgot: learned, at: Self.day + 200)
        #expect(forgot.learnedTime == answer.learnedTime && answer.learnedTime == Self.day + 5)
    }

    @Test func anAutoLearnedWordRetypedByHandIsForgotten() {
        var words = WordRules()
        Self.count(Self.report(), in: &words)
        Self.count(Self.report(), in: &words)
        #expect(words.unlearn(typed: "jrtq", retyped: "окей", app: Self.textEdit)
            == Unlearned(word: "jrtq", app: Self.textEdit))
        #expect(words.learned.isEmpty && words.candidates.isEmpty)
    }

    @Test func wordsAlreadyWaitingAreLearnedByTheNextUndoNotByTheUpdate() throws {
        // As 0.3.0 left it: ripe after two undos, not answered.
        let json = #"{"learning":2,"candidates":[{"word":"jrtq","app":"com.apple.TextEdit","evidence":4,"threshold":2,"undoCount":2,"firstUndoneAt":1728000000,"lastCountedAt":1728000000,"lastCountedDay":20000}]}"#
        var words = try JSONDecoder().decode(WordRules.self, from: Data(json.utf8))
        #expect(words.learned.isEmpty && words.pendingCandidates.map(\.word) == ["jrtq"])
        #expect(Self.count(Self.report(), in: &words).outcome == .learned)
    }

    @Test func candidatesAreCountedPerApp() {
        var words = WordRules()
        Self.count(Self.report(.backspace, .continued), in: &words)
        let elsewhere = Self.count(Self.report(.backspace, .continued, app: Self.notes), in: &words)
        #expect(elsewhere.outcome == .counted && elsewhere.evidence == 1)
        #expect(words.candidates.map(\.app) == [Self.textEdit, Self.notes])
    }

    @Test func candidatesGoAfterThirtyDays() {
        var words = WordRules()
        Self.count(Self.report(.backspace, .continued), in: &words)
        Self.count(Self.report(.backspace, .continued, word: "ytn"), in: &words, at: Self.day + 20 * 86_400)
        let late = Self.count(Self.report(.backspace, .continued), in: &words, at: Self.day + 31 * 86_400)
        #expect(late.evidence == 1, "the old evidence is gone")
        words.expireCandidates(at: Self.day + 51 * 86_400)
        #expect(words.candidates.map(\.word) == ["jrtq"])
    }

    @Test func learningOffCountsNothing() {
        var words = WordRules(learnFromUndos: false)
        let step = Self.count(Self.report(), in: &words)
        #expect(step.outcome == .off && step.oldRule == .nothing)
        #expect(words.candidates.isEmpty && words.learned.isEmpty)
    }

    @Test func wordsOfMineAreNotCounted() {
        var words = WordRules(mine: ["jrtq"])
        #expect(Self.count(Self.report(), in: &words).outcome == .notLearnable)
        #expect(Self.count(Self.report(word: "two words"), in: &words).outcome == .notLearnable)
        #expect(words.candidates.isEmpty)
    }

    // MARK: - Answers and scopes

    @Test func hereLearnsForTheAppOnly() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        let learned = words.answer(question, .here, at: Self.day + 1)
        #expect(learned == LearnedWord(word: "jrtq", learnedAt: Self.day, undoCount: 1, lastUndoneAt: Self.day + 1,
                                       app: Self.textEdit))
        #expect(words.candidates.isEmpty)
        #expect(words.isLearned("jrtq", in: Self.textEdit) && !words.isLearned("jrtq", in: Self.notes))
        let snapshot = AppSettings(words: words).snapshot
        #expect(snapshot.exceptions.isEmpty)
        #expect(snapshot.appExceptions == [Self.textEdit: ["jrtq"]])
        #expect(Self.count(Self.report(), in: &words).outcome == .alreadyLearned)
        #expect(Self.count(Self.report(app: Self.notes), in: &words).outcome == .ask,
                "another app counts on its own")
    }

    @Test func hereInASecondAppLearnsEverywhere() throws {
        var words = WordRules()
        let first = try #require(Self.count(Self.report(), in: &words).question)
        words.answer(first, .here, at: Self.day)
        let second = try #require(Self.count(Self.report(app: Self.notes), in: &words).question)
        #expect(second.reachedElsewhere)
        let learned = words.answer(second, .here, at: Self.day + 5)
        #expect(learned?.app == nil && learned?.undoCount == 2)
        #expect(words.learned.count == 1 && words.candidates.isEmpty)
        #expect(AppSettings(words: words).snapshot.exceptions == ["jrtq"])
    }

    @Test func ripeInTwoAppsLearnsEverywhereOnHere() throws {
        var words = WordRules()
        Self.count(Self.report(), in: &words) // asked, not answered
        let second = try #require(Self.count(Self.report(app: Self.notes), in: &words).question)
        #expect(second.reachedElsewhere)
        #expect(words.answer(second, .here, at: Self.day)?.app == nil)
    }

    @Test func everywhereLearnsGlobally() throws {
        var words = WordRules()
        Self.count(Self.report(.backspace, .continued, app: Self.notes), in: &words)
        let question = try #require(Self.count(Self.report(), in: &words).question)
        let learned = words.answer(question, .everywhere, at: Self.day)
        #expect(learned?.app == nil && learned?.undoCount == 2)
        #expect(words.candidates.isEmpty)
        #expect(words.isLearned("jrtq", in: Self.notes) && words.isLearned("jrtq", in: nil))
    }

    @Test func noStartsTheEvidenceOver() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        #expect(words.answer(question, .no, at: Self.day) == nil)
        #expect(words.learned.isEmpty && words.candidates.first?.evidence == 0)
        let next = Self.count(Self.report(.backspace, .continued), in: &words, at: Self.day + 1)
        #expect(next.outcome == .counted && next.evidence == 1)
    }

    @Test func answeringTwiceKeepsOneEntry() throws {
        var words = WordRules()
        let first = try #require(Self.count(Self.report(), in: &words).question)
        let second = try #require(Self.count(Self.report(), in: &words, at: Self.day + 1, options: Self.askOnly).question)
        words.answer(first, .here, at: Self.day + 2)
        words.answer(second, .here, at: Self.day + 3)
        #expect(words.learned.count == 1)
        #expect(words.learned.first?.undoCount == 2)
    }

    @Test func undoWithoutAnAppCountsNothing() {
        var words = WordRules()
        let step = Self.count(Self.report(app: nil), in: &words)
        #expect(step.outcome == .noEvidence && step.question == nil)
        #expect(words.candidates.isEmpty && words.learned.isEmpty)
    }

    @Test func staleAnswerLearnsNothing() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        words.forget("jrtq")
        #expect(words.answer(question, .here, at: Self.day) == nil)
        #expect(words.answer(question, .everywhere, at: Self.day) == nil)
        #expect(words.learned.isEmpty)
        var other = WordRules()
        let asked = try #require(Self.count(Self.report(), in: &other).question)
        other.learned = [LearnedWord(word: "jrtq", learnedAt: 1)]
        #expect(other.answer(asked, .here, at: Self.day) == nil)
        #expect(other.learned == [LearnedWord(word: "jrtq", learnedAt: 1)], "no app entry next to the global one")
    }

    @Test func wordOnAlwaysFixIsNotLearnable() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        words.always = ["Jrtq"]
        #expect(words.answer(question, .here, at: Self.day) == nil)
        #expect(words.learned.isEmpty)
    }

    @Test func answerForAWordListedMeanwhileDoesNothing() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        words.add("jrtq")
        #expect(words.answer(question, .here, at: Self.day) == nil)
        #expect(words.learned.isEmpty && words.mine == ["jrtq"])
    }

    // MARK: - Unlearning

    @Test func retypeByHandForgetsTheWordInItsScope() throws {
        var words = WordRules(learned: [LearnedWord(word: "jrtq", learnedAt: 1, app: Self.textEdit),
                                        LearnedWord(word: "ytn", learnedAt: 1),
                                        LearnedWord(word: "выбор", learnedAt: 1)])
        #expect(words.unlearn(typed: "jrtq", retyped: "окей", app: Self.notes) == nil, "learned for another app")
        #expect(words.unlearn(typed: "Jrtq,", retyped: "окей,", app: Self.textEdit)
            == Unlearned(word: "jrtq", app: Self.textEdit))
        #expect(words.unlearn(typed: "нет", retyped: "ytn", app: Self.notes) == nil,
                "retyped into the learned word: the user wants it")
        #expect(words.unlearn(typed: "ytn", retyped: "нет", app: Self.notes) == Unlearned(word: "ytn", app: nil),
                "a word learned everywhere goes everywhere")
        #expect(words.unlearn(typed: "ds,jh", retyped: "выбор", app: nil) == Unlearned(word: "выбор", app: nil),
                "learned as its other reading")
        #expect(words.learned.isEmpty)
    }

    @Test func retypeByHandDropsTheCandidate() {
        var words = WordRules()
        Self.count(Self.report(.backspace, .continued), in: &words)
        #expect(words.unlearn(typed: "jrtq", retyped: "окей", app: Self.textEdit) == nil)
        #expect(words.candidates.isEmpty)
    }

    // MARK: - Settings file

    // MARK: - The hint's question and the pane

    @Test func hintOffersHereOnlyWhereItMeansHere() throws {
        var words = WordRules()
        let first = try #require(Self.count(Self.report(), in: &words).question)
        #expect(first.choices == [.here, .everywhere, .no])
        #expect(LearningQuestion(word: "jrtq", app: nil).choices == [.everywhere, .no])
        let second = try #require(Self.count(Self.report(app: Self.notes), in: &words).question)
        #expect(second.reachedElsewhere && second.choices == [.everywhere, .no])
    }

    @Test func anUnansweredQuestionLeavesTheCandidatePending() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        #expect(words.learned.isEmpty)
        #expect(words.pendingCandidates.map(\.word) == ["jrtq"])
        let again = try #require(Self.count(Self.report(), in: &words, at: Self.day + 1, options: Self.askOnly).question)
        #expect(again == question)
    }

    @Test func answerNoTakesTheWordOffThePendingList() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        words.answer(question, .no, at: Self.day)
        #expect(words.pendingCandidates.isEmpty && words.candidates.count == 1)
    }

    @Test func candidateBelowItsThresholdIsNotListed() throws {
        var words = WordRules()
        Self.count(Self.report(.backspace, .continued, threshold: 3), in: &words)
        #expect(words.candidates.count == 1 && words.pendingCandidates.isEmpty)
        Self.count(Self.report(.button, threshold: 3), in: &words, at: Self.day + 1, options: Self.askOnly)
        #expect(words.pendingCandidates.map(\.word) == ["jrtq"])
    }

    @Test func decideForAMissingCandidateIsNil() {
        var words = WordRules()
        let missing = LearningCandidate(word: "jrtq", app: Self.textEdit, evidence: 2, threshold: 2, undoCount: 1,
                                       firstUndoneAt: Self.day, lastCountedDay: 20_000)
        #expect(words.decide(missing, .here, at: Self.day) == nil)
        #expect(words.decide(missing, .no, at: Self.day) == nil)
        #expect(words.learned.isEmpty && words.candidates.isEmpty)
    }

    @Test func decideThatLearnsNothingLeavesTheEvidence() throws {
        var words = WordRules()
        Self.count(Self.report(.backspace, .continued, threshold: 3), in: &words)
        let before = try #require(words.candidates.first)
        // Not learnable: the word is on "Мои".
        words.mine = ["jrtq"]
        for answer in [LearningAnswer.here, .everywhere] {
            #expect(words.decide(before, answer, at: Self.day + 1) == nil)
            #expect(words.candidates.first?.evidence == before.evidence)
        }
        // Already learned everywhere.
        words.mine = []
        words.learned = [LearnedWord(word: "jrtq", learnedAt: Self.day, app: nil)]
        for answer in [LearningAnswer.here, .everywhere] {
            #expect(words.decide(before, answer, at: Self.day + 1) == nil)
            #expect(words.candidates.first?.evidence == before.evidence)
        }
    }

    @Test func learnEverywhereEdges() throws {
        var words = WordRules()
        #expect(words.learnEverywhere("jrtq", at: Self.day) == nil)
        let question = try #require(Self.count(Self.report(), in: &words).question)
        words.answer(question, .here, at: Self.day)
        Self.count(Self.report(app: Self.notes), in: &words)
        #expect(!words.candidates.filter { $0.word == "jrtq" }.isEmpty)
        #expect(words.learnEverywhere("jrtq", at: Self.day + 1) != nil)
        #expect(words.candidates.filter { $0.word == "jrtq" }.isEmpty)
        #expect(words.learnEverywhere("jrtq", at: Self.day + 2) == nil)
    }

    @Test func questionWithoutAnAppOffersOnlyEverywhere() {
        #expect(LearningQuestion(word: "jrtq", app: nil, reachedElsewhere: true).choices == [.everywhere, .no])
        #expect(LearningQuestion(word: "jrtq", app: nil).choices == [.everywhere, .no])
    }

    @Test func paneEverywhereLearnsGlobally() throws {
        var words = WordRules()
        Self.count(Self.report(), in: &words)
        let candidate = try #require(words.pendingCandidates.first)
        #expect(words.decide(candidate, .everywhere, at: Self.day)?.app == nil)
        #expect(words.isLearned("jrtq", in: Self.notes))
    }

    @Test func paneRemoveDropsTheCandidateAndLearnsNothing() throws {
        var words = WordRules()
        Self.count(Self.report(), in: &words)
        Self.count(Self.report(app: Self.notes), in: &words)
        let candidate = try #require(words.pendingCandidates.first { $0.app == Self.textEdit })
        #expect(words.decide(candidate, .no, at: Self.day) == nil)
        #expect(words.learned.isEmpty && words.pendingCandidates.map(\.app) == [Self.notes])
    }

    @Test func paneHereInASecondAppIsEverywhere() throws {
        var words = WordRules()
        let first = try #require(Self.count(Self.report(), in: &words).question)
        words.answer(first, .here, at: Self.day)
        Self.count(Self.report(app: Self.notes), in: &words)
        let candidate = try #require(words.pendingCandidates.first)
        #expect(words.question(for: candidate).choices == [.everywhere, .no])
        #expect(words.decide(candidate, .here, at: Self.day + 1)?.app == nil)
        #expect(words.learned.count == 1)
    }

    @Test func paneEverywhereForAPerAppWordMergesTheEntries() throws {
        var words = WordRules()
        let question = try #require(Self.count(Self.report(), in: &words).question)
        words.answer(question, .here, at: Self.day)
        let learned = words.learnEverywhere("jrtq", at: Self.day + 9)
        #expect(learned?.app == nil && learned?.undoCount == 1 && words.learned.count == 1)
        #expect(words.isLearned("jrtq", in: Self.notes))
        #expect(words.learnEverywhere("jrtq", at: Self.day + 10) == nil, "already everywhere")
        #expect(words.learnEverywhere("other", at: Self.day) == nil)
    }

    @Test func olderFilesMigrate() throws {
        let json = #"{"words":{"learned":[{"word":"jrtq","learnedAt":5},{"word":"ghbdtn","learnedAt":6,"undoCount":2}]}}"#
        let decoder = JSONDecoder()
        decoder.userInfo[WordRules.migratedAtKey] = Self.day
        let words = try decoder.decode(AppSettings.self, from: Data(json.utf8)).words
        #expect(words.learned == [LearnedWord(word: "ghbdtn", learnedAt: 6, undoCount: 2)])
        let migrated = try #require(words.candidates.first)
        #expect(words.candidates.count == 1 && migrated.word == "jrtq" && migrated.app == nil && migrated.evidence == 1)
        #expect(migrated.firstUndoneAt == 5 && migrated.lastCountedAt == Self.day, "counted from the migration")
        // Saved again, nothing migrates twice: a word learned after one undo stays learned.
        var learnedOnce = words
        learnedOnce.learned.append(LearnedWord(word: "ytn", learnedAt: 7, app: Self.textEdit))
        let again = try JSONDecoder().decode(WordRules.self, from: JSONEncoder().encode(learnedOnce))
        #expect(again == learnedOnce)
    }

    @Test func migratedCandidateCountsInEveryApp() throws {
        var words = WordRules(candidates: [LearningCandidate(word: "jrtq", app: nil, evidence: 1, threshold: 2,
                                                             undoCount: 1, firstUndoneAt: Self.day - 10,
                                                             lastCountedDay: 20_000)])
        let step = Self.count(Self.report(.backspace, .continued, app: Self.notes), in: &words)
        #expect(step.outcome == .ask && step.question?.app == Self.notes)
        #expect(words.candidates.map(\.app) == [Self.notes], "nothing stays global")
        #expect(words.learned.isEmpty, "the undo of the older version is of no known app: it asks")
        let second = Self.count(Self.report(.backspace, .continued, app: Self.notes), in: &words)
        #expect(second.outcome == .learned && second.learned?.app == Self.notes && second.learned?.undoCount == 3)
        #expect(words.candidates.isEmpty)
    }

    @Test func wordLearnedForTwoScopesDecodesOnce() throws {
        let json = #"{"learning":2,"learned":[{"word":"x","learnedAt":1,"app":"a"},{"word":"x","learnedAt":2,"app":"a"},{"word":"x","learnedAt":3},{"word":"y","learnedAt":4,"app":"a"},{"word":"y","learnedAt":5,"app":"b"}],"candidates":[{"word":"y","app":"c","evidence":1,"threshold":2,"undoCount":1,"firstUndoneAt":1,"lastCountedAt":1,"lastCountedDay":0},{"word":"y","app":"a","evidence":1,"threshold":2,"undoCount":1,"firstUndoneAt":1,"lastCountedAt":1,"lastCountedDay":0}]}"#
        let words = try JSONDecoder().decode(WordRules.self, from: Data(json.utf8))
        #expect(words.learned.map { [$0.word, $0.app ?? "*"] } == [["x", "*"], ["y", "a"], ["y", "b"]])
        #expect(words.candidates.map(\.app) == ["c"], "learned for «a» already")
    }

    // MARK: - Journal

    @Test func journalRecordsAWordLearnedWithoutAQuestion() throws {
        var words = WordRules()
        Self.count(Self.report(), in: &words)
        let report = Self.report()
        let entry = LearningJournal.Entry(undo: report, step: Self.count(report, in: &words), at: 2)
        #expect(entry.outcome == .learned && entry.everywhere == false)
        let journal = LearningJournal(entries: [entry])
        #expect(try JSONDecoder().decode(LearningJournal.self, from: JSONEncoder().encode(journal)) == journal)
    }

    @Test func journalLinksAForgottenWordToTheEntryThatLearnedIt() throws {
        var words = WordRules()
        Self.count(Self.report(), in: &words)
        let report = Self.report()
        let taught = LearningJournal.Entry(undo: report, step: Self.count(report, in: &words, at: Self.day + 5),
                                           at: Self.day + 5)
        let forgot = LearningJournal.Entry(forgot: try #require(words.learned.first), at: Self.day + 60)
        #expect(forgot.event == .forget && forgot.app == Self.textEdit && forgot.everywhere == false)
        #expect(forgot.learnedTime == taught.time)
        let journal = LearningJournal(entries: [taught, forgot])
        let data = try JSONEncoder().encode(journal)
        #expect(!String(decoding: data, as: UTF8.self).contains("jrtq"))
        #expect(try JSONDecoder().decode(LearningJournal.self, from: data) == journal)
    }

    @Test func journalOfTheOlderVersionReads() throws {
        let json = #"{"entries":[{"event":"undo","time":1,"app":"a","channel":"button","followUp":"none","threshold":2,"evidence":2,"outcome":"ask","oldRule":"learn"},{"event":"answer","time":2,"app":"a","answer":"no"}]}"#
        let journal = try JSONDecoder().decode(LearningJournal.self, from: Data(json.utf8))
        #expect(journal.entries.map(\.outcome) == [.ask, nil])
    }

    @Test func journalKeepsTheLatestEntriesAndNoWord() throws {
        var journal = LearningJournal()
        let report = Self.report(.backspace, .continued, word: "секрет")
        for index in 0..<(LearningJournal.capacity + 3) {
            journal.append(LearningJournal.Entry(undo: report, step: LearningStep(outcome: .counted, oldRule: .learn),
                                                 at: Double(index)))
        }
        #expect(journal.entries.count == LearningJournal.capacity)
        #expect(journal.entries.first?.time == 3)
        let data = try JSONEncoder().encode(journal)
        #expect(!String(decoding: data, as: UTF8.self).contains("секрет"))
        #expect(try JSONDecoder().decode(LearningJournal.self, from: data) == journal)
    }
}

/// What the key after a Backspace undo says, in the machine.
@Suite struct UndoWatchTests {
    @Test func backspaceForTheSpaceThenPunctuationLearnsNothing() throws {
        // "jrtq " came out "окей "; the user pressed Backspace to put a comma
        // after the word, and that undid the switch. It must teach nothing.
        var desk = Desk()
        desk.type("[jhjij ")
        #expect(desk.text == "хорошо ")
        desk.press(KeyCode.delete)
        #expect(desk.text == "[jhjij ")
        #expect(desk.undoReports.isEmpty, "a Backspace waits for the next key")
        desk.press(KeyCode.delete)
        desk.type(",")
        let report = try #require(desk.undoReports.first)
        #expect(report.channel == .backspace && report.followUp == .punctuation)
        #expect(desk.learned.isEmpty)
        var words = WordRules()
        let step = UndoLearningTests.count(report, in: &words)
        #expect(step.outcome == .noEvidence && step.oldRule == .learn, "the old rule learned it")
        #expect(words.learned.isEmpty && words.candidates.isEmpty)
    }

    @Test func typingOnCounts() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.type("v")
        let report = try #require(desk.undoReports.first)
        #expect(report.followUp == .continued && report.word == "jhjij")
        #expect(report.app == Desk.textEdit.bundleID)
        #expect(report.facts.kind == "layout" && report.facts.otherForm != nil)
    }

    @Test func spaceAgainAfterDeletingItCounts() {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.press(KeyCode.delete)
        desk.type(" ")
        #expect(desk.undoReports.map(\.followUp) == [.continued])
    }

    @Test func deletingIntoTheWordCountsNothing() {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.press(KeyCode.delete)
        desk.press(KeyCode.delete)
        #expect(desk.undoReports.map(\.followUp) == [.edited])
        #expect(desk.learned.isEmpty)
    }

    @Test func returnAfterTheWordCounts() {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.press(KeyCode.delete)
        desk.press(KeyCode.return)
        #expect(desk.undoReports.map(\.followUp) == [.continued])
    }

    @Test func optionBackspaceDeletesTheWordAndCountsNothing() {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.press(KeyCode.delete, flags: Keyboard.leftOption)
        desk.type(" ")
        #expect(desk.undoReports.map(\.followUp) == [.edited])
    }

    @Test func lettersOntoTheWordCountNothing() {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.press(KeyCode.delete)
        desk.type("f")
        #expect(desk.undoReports.map(\.followUp) == [.edited])
    }

    @Test func keysThatTypeNothingCountNothing() {
        for keyCode in [KeyCode.escape, KeyCode.f18, 114] { // Esc, F18, Help
            var desk = Desk()
            desk.type("[jhjij ")
            desk.press(KeyCode.delete)
            desk.press(keyCode)
            #expect(desk.undoReports.map(\.followUp) == [.unknown], "key \(keyCode)")
        }
    }

    @Test func anyKeyThatIsNoLetterIsPunctuationAfterTheSpaceIsGone() {
        for mark in ["-", "(", "/", "'", "]"] {
            var desk = Desk()
            desk.type("[jhjij ")
            desk.press(KeyCode.delete)
            desk.press(KeyCode.delete)
            desk.type(mark)
            #expect(desk.undoReports.map(\.followUp) == [.punctuation], "\(mark)")
        }
    }

    @Test func aMarkAfterTheSpaceIsTheNextWord() {
        for mark in ["(", "-", "/"] {
            var desk = Desk()
            desk.type("[jhjij ")
            desk.press(KeyCode.delete)
            desk.type(mark)
            #expect(desk.undoReports.map(\.followUp) == [.continued], "\(mark)")
        }
    }

    @Test func backspaceInsideAnOpenWordCountsNothing() {
        var kept = Desk()
        kept.type("ghb")
        kept.press(KeyCode.delete)
        kept.type("dtn ")
        #expect(kept.undoReports.map(\.followUp) == [.continued])
        var edited = Desk()
        edited.type("ghb")
        edited.press(KeyCode.delete)
        edited.press(KeyCode.delete)
        edited.type("b")
        edited.type("dtn ")
        #expect(edited.undoReports.map(\.followUp) == [.unknown])
    }

    @Test func retypeShortcutCountsNothing() {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.tapOption()
        #expect(desk.undoReports.map(\.followUp) == [.retyped])
    }

    @Test func clickOrFocusChangeCountsNothing() {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.send(.click(time: desk.time, onHint: false))
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.send(.focusChanged(Focus(bundleID: "com.apple.Notes"), .moved))
        #expect(desk.undoReports.map(\.followUp) == [.unknown, .unknown])
    }

    @Test func hintButtonReportsAtOnce() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.send(.click(time: desk.time, onHint: true))
        desk.send(.undoLastCorrection(seq: seq, time: desk.time))
        desk.settle()
        let report = try #require(desk.undoReports.first)
        #expect(report.channel == .button && report.followUp == .none)
        #expect(desk.learned == ["jhjij"])
    }

    @Test func learningOffReportsNothing() {
        var desk = Desk(Settings(learnFromUndos: false))
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        desk.type("v")
        #expect(desk.undoReports.isEmpty)
    }

    @Test func wordLearnedForAnAppIsLeftAloneThereOnly() {
        let settings = Settings(appExceptions: ["com.apple.TextEdit": ["jhjij"]])
        var desk = Desk(settings)
        desk.type("[jhjij ")
        #expect(desk.text == "[jhjij ")
        var elsewhere = Desk(settings, focus: Focus(bundleID: "com.apple.Notes"))
        elsewhere.type("[jhjij ")
        #expect(elsewhere.text == "хорошо ")
    }
}
