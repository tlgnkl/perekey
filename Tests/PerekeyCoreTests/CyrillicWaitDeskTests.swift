// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import PerekeyCore

/// A word typed in Cyrillic waits for its end (`Classifier.Options.cyrillicPrefixBits`),
/// through the machine: the text the field holds and the layout after it.
@Suite struct CyrillicWaitDeskTests {
    /// The fixture plus an English word that starts like the Latin reading of
    /// "ентити" ("tynbnb"), a loanword the Russian words of the fixture do not start like.
    static let model = ModelFixture.model(withEnglishWords: [("tyne", 90), ("http", 150)], russianWords: [], russianPairs: [])

    private func desk(prefix: Double, end: Double = 0) -> Desk {
        var options = Classifier.Options()
        options.personalNoiseCost = .infinity
        options.cyrillicPrefixBits = prefix
        options.cyrillicEndBits = end
        return Desk(current: Fixture.russian.id, classifier: Classifier(model: Self.model, options: options))
    }

    @Test func offTheLoanwordSwitchesInsideTheWordAsOnMain() {
        var desk = desk(prefix: 0)
        desk.type("ент", on: Fixture.russian)
        #expect(desk.text == "tyn")
        #expect(desk.appLayout == Fixture.abc.id)
    }

    @Test func onTheLoanwordStaysRussian() {
        var desk = desk(prefix: 1000, end: 20)
        desk.type("ентити ", on: Fixture.russian)
        #expect(desk.text == "ентити ")
        #expect(desk.appLayout == Fixture.russian.id)
        #expect(desk.corrections.isEmpty)
    }

    /// The English word typed on the Russian keys ("руддщ" is "hello") goes at the space, not before it.
    @Test(arguments: [("руддщ ", "hello "), ("цщкдв ", "world ")])
    func onTheEnglishWordSwitchesAtItsEnd(typed: String, expected: String) {
        var desk = desk(prefix: 1000, end: 20)
        desk.type(String(typed.dropLast()), on: Fixture.russian)
        #expect(desk.corrections.isEmpty)
        #expect(desk.appLayout == Fixture.russian.id)
        desk.type(" ", on: Fixture.russian)
        #expect(desk.text == expected)
        #expect(desk.appLayout == Fixture.abc.id)
    }

    /// Return is an end of the word too: the last word needs no space.
    @Test func onReturnEndsTheWord() {
        var desk = desk(prefix: 1000, end: 20)
        desk.type("руддщ", on: Fixture.russian)
        desk.press(KeyCode.return)
        #expect(desk.text == "hello\n")
    }

    /// A URL has no word to weigh at its end: the start decides there.
    @Test func onTheAddressSwitchesAtItsEnd() {
        var desk = desk(prefix: 1000, end: 20)
        let typed = Fixture.russian.type(Fixture.abc.strokes("hello/world "))
        desk.type(typed, on: Fixture.russian)
        #expect(desk.text == "hello/world ")
    }

    /// The rule is for Cyrillic alone: Russian typed on ABC still switches on the third key.
    @Test func onEnglishTypingIsUntouched() {
        var options = Classifier.Options()
        options.cyrillicPrefixBits = 1000
        var desk = Desk(classifier: Classifier(model: Self.model, options: options))
        desk.type("ghb")
        #expect(desk.text == "при")
    }

    // MARK: - With the numbers of the measure (docs/classifier.md)

    /// Types the keys of `latin` on the Russian layout, then `end`.
    private func typedRussian(_ latin: String, end: String = " ") -> Desk {
        var desk = desk(prefix: 30, end: 20)
        desk.type(Fixture.russian.type(Fixture.abc.strokes(latin)) + end, on: Fixture.russian)
        return desk
    }

    /// An English word, a domain ("руддщюсщь" has a mark only in Latin), a URL, a word with a digit after a
    /// mark: each goes to English whole.
    @Test(arguments: ["hello", "hello.com", "hello.com/world", "hello-4", "http://"])
    func withTheNumbersEnglishTextSwitches(text: String) {
        let desk = typedRussian(text)
        #expect(desk.text == text + " ")
        #expect(desk.appLayout == Fixture.abc.id)
    }

    /// Letters and then digits and marks: a switch inside the word would be given back
    /// (`WordJudge.revertAfterSwitch`), so the end does not switch it either.
    @Test func lettersThenDigitsStay() {
        let desk = typedRussian("hello123!")
        #expect(desk.text == Fixture.russian.type(Fixture.abc.strokes("hello123! ")))
        #expect(desk.appLayout == Fixture.russian.id)
    }

    /// Two capitals inside: the guard of mixed case keeps it, and the word that waited goes past it.
    @Test func capitalsInsideDoNotKeepAWordThatWaited() {
        #expect(typedRussian("keyBoArd").text == "keyBoArd ")
        var options = Classifier.Options()
        options.personalNoiseCost = .infinity
        options.cyrillicPrefixBits = 30
        let kept = Classifier(model: Self.model, options: options)
        let decision = kept.classify(Fixture.abc.strokes("keyBoArd"), typed: Fixture.russian, other: Fixture.abc)
        #expect(decision.verdict == .keep && decision.reason == .mixedCase, "without the end rule")
    }

    /// The word that waited gets the word corrections in its new layout.
    @Test func theCorrectorSeesTheWordThatWaited() {
        #expect(typedRussian("othre", end: "").appLayout == Fixture.russian.id, "it waited")
        #expect(typedRussian("othre").text == "other ")
    }

    /// One Backspace takes the switch at the end back.
    @Test func theSwitchAtTheEndCanBeUndone() {
        var desk = typedRussian("hello")
        #expect(desk.corrections.first?.undoable == true)
        desk.press(KeyCode.delete)
        #expect(desk.text == Fixture.russian.type(Fixture.abc.strokes("hello ")))
        #expect(desk.appLayout == Fixture.russian.id)
    }
}
