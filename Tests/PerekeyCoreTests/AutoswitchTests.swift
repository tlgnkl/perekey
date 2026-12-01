// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import PerekeyCore

private let en = Fixture.abc.id
private let ru = Fixture.russian.id

@Suite struct AutoswitchTests {
    @Test func wordEndSwitches() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        #expect(desk.text == "хорошо ")
        #expect(desk.appLayout == ru)
        let correction = try #require(desk.corrections.first)
        #expect(correction.original == "[jhjij")
        #expect(correction.replacement == "хорошо")
        #expect(correction.source == en)
        #expect(correction.target == ru)
        #expect(correction.undoable)
        #expect(desk.corrections.count == 1)
    }

    @Test func russianPunctuationKeysStayInTheWord() {
        var desk = Desk()
        desk.type(",eltn ")
        #expect(desk.text == "будет ")
    }

    /// "yt," switches at its end; "ytn" switches inside, before the comma,
    /// and the comma key is "б" in Russian then: the end gives it back.
    @Test(arguments: [("yt, ", "не, "), ("yf. ", "на. "), ("yt, vbh ", "не, мир "), ("ytn, ", "нет, "),
                      ("ytn. ", "нет. "), ("ghbdtn, vbh ", "привет, мир "), ("ytn... ", "нет... "),
                      ("[kt, ", "хлеб "), ("yj; ", "нож "), ("b[ ", "их ")])
    func punctuationOnARussianLetterKeyStaysPunctuation(typed: String, expected: String) {
        for russian in [Fixture.russian, Fixture.russianPC] {
            var desk = Desk(layouts: [Fixture.abc, russian])
            desk.type(typed)
            #expect(desk.text == expected, "\(russian.id)")
            #expect(desk.appLayout == russian.id)
        }
    }

    /// "Ghb" starts a Russian word and switches at the third key; the digits and the symbol come later and
    /// show a password: the whole word goes back to the layout it was typed in. The tails `; . [ '` are
    /// letters in the Russian reading («ж», «ю», «х», «э»): the shape is read by what both readings call a letter.
    @Test(arguments: ["Ghbdtn123! ", "Gthdjt227 ", "Cntgtyb709 ", "Ghbdtn123; ", "Ghbdtn123. ", "Ghbdtn123[ ",
                      "Ghbdtn123' ", "Ghbdtn123, ", "Ghbdtn123] ", "Lheub[60 ", "Pfve;108 ", "Gkj[j826 "])
    func aPasswordSwitchedInsideTheWordGoesBack(typed: String) {
        var desk = Desk()
        desk.type(typed)
        #expect(desk.text == typed)
        #expect(desk.appLayout == en)
    }

    /// One correction for the switch inside the word and its return: the hint and the count are not doubled.
    @Test func aReturnIsOneCorrectionAndItsUndoIsNotOffered() throws {
        var desk = Desk()
        desk.type("Ghbdtn123! ")
        #expect(desk.text == "Ghbdtn123! ")
        #expect(desk.corrections.count <= 1)
        for correction in desk.corrections {
            #expect(correction.target == en)
            #expect(!correction.undoable)
        }
    }

    @Test(arguments: [("ghbdtn ", "привет "), ("ghbdtn! ", "привет! "), ("ghbdtn, ", "привет, "), ("ghbdtn... ", "привет... "),
                      ("ghbdtn. ", "привет. "), ("1. ghbdtn ", "1. привет ")])
    func aWordWithoutDigitsStillSwitchesInside(typed: String, expected: String) {
        var desk = Desk()
        desk.type(typed)
        #expect(desk.text == expected)
        #expect(desk.appLayout == ru)
    }

    /// A mark between the letters and the digits is no password: the word switches inside, as «Covid-19»
    /// does, and the end keeps it switched.
    @Test(arguments: [("ghbdtn-19 ", "привет-19 "), ("ghbdtn/a1 ", "привет/ф1 ")])
    func aMarkBeforeTheDigitsIsNotAPassword(typed: String, expected: String) {
        var desk = Desk()
        desk.type(typed)
        #expect(desk.text == expected)
        #expect(desk.appLayout == ru)
    }

    @Test func backspaceRightAfterAReturnErasesOneKey() {
        var desk = Desk()
        desk.type("Ghbdtn123! ")
        desk.press(KeyCode.delete)
        #expect(desk.text == "Ghbdtn123!")
        #expect(desk.appLayout == en)
    }

    @Test func anOptionTapRightAfterAReturnDoesNotBreakTheText() {
        var desk = Desk()
        desk.type("Ghbdtn123! ")
        desk.tapOption()
        #expect(desk.text == "Привет123! ", "the retype by hand still works after a return")
    }

    @Test func aUnitAfterANumberStaysAsTyped() {
        var desk = Desk(current: Fixture.russian.id)
        desk.type("205 шт ", on: Fixture.russian)
        #expect(desk.text == "205 шт ")
        #expect(desk.appLayout == ru)
    }

    /// A short Russian word with a vowel after a number is no unit: "10 ещ 20" is "10 to 20".
    @Test(arguments: [("10 ещ 20 ", "10 to 20 "), ("5 шы 1 ", "5 is 1 "), ("3 фе 4 ", "3 at 4 "), ("7 ща 8 ", "7 of 8 ")])
    func aShortWordAfterANumberThatIsNoUnitStillSwitches(typed: String, expected: String) {
        var desk = Desk(current: Fixture.russian.id)
        desk.type(typed, on: Fixture.russian)
        #expect(desk.text == expected)
    }

    @Test(arguments: ["5 шт ", "5 кг ", "5 мб ", "5 гб ", "5 см "])
    func aUnitAfterANumberOfEveryKindStays(typed: String) {
        var desk = Desk(current: Fixture.russian.id)
        desk.type(typed, on: Fixture.russian)
        #expect(desk.text == typed)
    }

    /// «руб» is "he,": its English reading ends in a mark, and the short-word rule would switch it, so the
    /// second part of `isUnit` is reached (without it «5 руб» is «5 he,»). «га» has a vowel and no mark: it is
    /// no unit, and it stays by the ranks alone, not by `isUnit`: "ha" (97, as in the real model) is behind
    /// «га» (146), so the rule of short words keeps it with or without a number before it.
    @Test(arguments: ["5 руб ", "10 га "])
    func aFrequentWordAfterANumberStaysWhenTheEnglishReadingIsNotAhead(typed: String) {
        var desk = Desk(current: Fixture.russian.id)
        desk.type(typed, on: Fixture.russian)
        #expect(desk.text == typed)
    }

    /// English function words typed on the Russian keys after a number have no vowel in the Russian reading,
    /// but the model does not know them as Russian ("щк" is "or") or knows them as rare ("ьн" is "my"): they switch.
    @Test(arguments: [("10 щк 20 ", "10 or 20 "), ("3 щт ", "3 on "), ("7 фь ", "7 am "), ("5 ьн ", "5 my "),
                      ("5 тщ ", "5 no "), ("5 вщ ", "5 do "), ("5 пщ ", "5 go "), ("5 гз ", "5 up "), ("5 фт ", "5 an ")])
    func anEnglishWordAfterANumberOnTheRussianKeysSwitches(typed: String, expected: String) {
        var desk = Desk(current: Fixture.russian.id)
        desk.type(typed, on: Fixture.russian)
        #expect(desk.text == expected)
    }

    @Test(arguments: ["5 тб ", "5 мл ", "5 дн "])
    func aRarerUnitAfterANumberStays(typed: String) {
        var desk = Desk(current: Fixture.russian.id)
        desk.type(typed, on: Fixture.russian)
        #expect(desk.text == typed)
    }

    /// The same units against an English reading that is frequent (a made-up one, ahead of the unit by more than
    /// the margin of a short word): without a number before them the rule of short words switches them, so it is
    /// `isUnit` that keeps them after a number, and not the ranks. «руб» is "he," in the fixture (rank 214 as
    /// in the real model).
    @Test(arguments: ["тб", "мл", "дн", "шт", "кг", "руб"])
    func aUnitIsKeptByTheRuleAndNotByTheRanks(word: String) {
        let model = ModelFixture.model(withEnglishWords: [("n", 220), ("vk", 220), ("ly", 220), ("in", 235), ("ru", 220),
                                                          ("he", 214)], russianPairs: [])
        let classifier = Classifier(model: model)
        var context = Classifier.Context()
        let strokes = Fixture.russian.strokes(word)
        #expect(classifier.classify(strokes, typed: Fixture.russian, other: Fixture.abc, context: context).verdict
            == .switch(to: Fixture.abc.id), "\(word) without a number")
        context.followsNumber = true
        #expect(classifier.classify(strokes, typed: Fixture.russian, other: Fixture.abc, context: context).verdict
            == .keep, "\(word) after a number")
    }

    /// The tail "1, " is a mark in both readings: the password shape is read by both.
    @Test func aPasswordWithOneDigitAndACommaStaysAsTyped() {
        var desk = Desk()
        desk.type("ghbdtn1, ")
        #expect(desk.text == "ghbdtn1, ")
        #expect(desk.appLayout == en)
    }

    /// A letter after the digits shows no password in both readings: the switch inside the word is not returned.
    @Test func aWordWithALetterAfterTheDigitsIsNotReturned() {
        var desk = Desk()
        desk.type("Ghbdtn123a ")
        #expect(desk.text == "Привет123ф ")
        #expect(desk.appLayout == ru)
    }

    @Test func aLatinLetterAfterANumberSwitchesAsBefore() {
        var desk = Desk()
        desk.type("5 d ")
        #expect(desk.text == "5 в ")
    }

    @Test func markAfterASwitchInsideTheWordIsOneCorrection() throws {
        var desk = Desk()
        desk.type("ytn, ")
        #expect(desk.corrections.count == 1)
        let correction = try #require(desk.corrections.first)
        #expect(correction.original == "ytn,")
        #expect(correction.replacement == "нет,")
        #expect(correction.source == en)
        desk.press(KeyCode.delete)
        #expect(desk.text == "ytn, ")
        #expect(desk.appLayout == en)
        #expect(desk.undone == [correction.seq])
    }

    /// Several Cyrillic layouts: the classifier walks its candidates.
    @Test(arguments: [("yt, ", "не, "), ("ytn, ", "нет, ")])
    func punctuationStaysWithSeveralCyrillicLayouts(typed: String, expected: String) {
        var desk = Desk(layouts: [Fixture.abc, Fixture.russian, Fixture.ukrainianPC])
        desk.type(typed)
        #expect(desk.text == expected)
        #expect(desk.appLayout == ru)
    }

    @Test func returnAfterASwitchInsideTheWordKeepsTheMark() throws {
        var desk = Desk()
        desk.type("ytn,")
        desk.press(KeyCode.return)
        #expect(desk.text == "нет,\n")
        #expect(try #require(desk.corrections.first).undoable == false)
    }

    @Test func cancelledMarkRetypeLeavesTheWordAsTyped() {
        var desk = Desk()
        desk.type("ytn")
        #expect(desk.text == "нет")
        // The caret check fails for the retype at the word's end.
        desk.cancelRetypes = true
        desk.type(", ")
        #expect(desk.text == "нетб ")
        #expect(desk.appLayout == ru)
        desk.cancelRetypes = false
        desk.type("vbh ")
        #expect(desk.text == "нетб мир ")
    }

    @Test func russianWordEndingInALetterOnAMarkKeyStaysAfterASwitchInsideIt() {
        // "ckjdj" switches inside; "слово" is a word, so "ю" after "слов" stays.
        var desk = Desk()
        desk.type("ckjdj ")
        #expect(desk.text == "слово ")
        desk = Desk()
        desk.type("ckjd. ")
        #expect(desk.text == "словю ", "\"слов\" is no known form: nothing to give the mark back to")
    }

    @Test func markKeptBySwitchIsUndoneWithTheWord() throws {
        var desk = Desk()
        desk.type("yt, ")
        let correction = try #require(desk.corrections.first)
        #expect(correction.original == "yt,")
        #expect(correction.replacement == "не,")
        desk.press(KeyCode.delete)
        #expect(desk.text == "yt, ")
        #expect(desk.appLayout == en)
        #expect(desk.undone == [correction.seq])
    }

    @Test func englishTypedInRussianSwitches() {
        var desk = Desk(current: ru)
        desk.type("руддщ ", on: Fixture.russian)
        #expect(desk.text == "hello ")
        #expect(desk.appLayout == en)
    }

    @Test func punctuationEndsTheWordAndLandsInTheNewLayout() {
        var desk = Desk()
        desk.type("[jhjij!")
        #expect(desk.text == "хорошо!")
        desk = Desk()
        desk.type("[jhjij?") // Shift+/ is "?" in both
        #expect(desk.text == "хорошо?")
    }

    @Test func returnEndsTheWordButCannotBeUndone() throws {
        var desk = Desk()
        desk.type("[jhjij")
        desk.press(KeyCode.return)
        #expect(desk.text == "хорошо\n")
        #expect(try #require(desk.corrections.first).undoable == false)
        desk.press(KeyCode.delete)
        #expect(desk.text == "хорошо")
        #expect(desk.undone.isEmpty)
    }

    @Test func impossiblePrefixSwitchesInsideTheWord() throws {
        var desk = Desk()
        desk.type("ghb")
        #expect(desk.text == "при")
        #expect(desk.appLayout == ru)
        #expect(desk.corrections.isEmpty, "reported when the word ends")
        desk.type("dtn ")
        #expect(desk.text == "привет ")
        let correction = try #require(desk.corrections.first)
        #expect(correction.original == "ghbdtn")
        #expect(correction.replacement == "привет")
        #expect(desk.corrections.count == 1)
    }

    @Test(arguments: ["ghbdtn vbh", "[jhjij vbh", "ghbdtn! vbh", "[jhjij! ,eltn"])
    func fastTypingKeepsOrderAndLayout(typed: String) {
        // The main thread lags behind the whole word: letters after the
        // switch must wait for the new layout, not go to the old one.
        var desk = Desk()
        desk.type(typed, settling: false)
        #expect(!desk.held.isEmpty, "the fence holds what follows the switch")
        desk.settle()
        let expected = Fixture.russian.type(Fixture.abc.strokes(typed))
        #expect(desk.text == expected)
    }

    @Test func fastTypingKeepsTheCommaAfterASwitchInsideTheWord() {
        var desk = Desk()
        desk.type("ghbdtn, vbh ", settling: false)
        desk.settle()
        #expect(desk.text == "привет, мир ")
    }

    @Test func fastTypingGivesPrivetMir() {
        var desk = Desk()
        desk.type("ghbdtn vbh", settling: false)
        desk.settle()
        #expect(desk.text == "привет мир")
    }

    @Test(arguments: ["hello ", "keyboard layout ", "https://example.com/path ", "print(x) ", "user@mail.ru ",
                      "ghBdtn!x ", "xkqzp ", "iPhone ", "a "])
    func keepCases(typed: String) {
        var desk = Desk()
        desk.type(typed)
        #expect(desk.text == typed)
        #expect(desk.corrections.isEmpty)
        #expect(desk.appLayout == en)
    }

    @Test func russianStaysRussian() {
        var desk = Desk(current: ru)
        desk.type("привет мир ", on: Fixture.russian)
        #expect(desk.text == "привет мир ")
        #expect(desk.corrections.isEmpty)
    }

    @Test(arguments: ["ghbdtn", "привет", "GHBDTN"])
    func exceptionsInEitherReadingAreKept(word: String) {
        let exception = WordRules.normalize(word)
        var desk = Desk(Settings(exceptions: [exception]))
        desk.type("ghbdtn ")
        #expect(desk.text == "ghbdtn ")
        #expect(desk.corrections.isEmpty)
        // Other words still switch.
        desk.type("[jhjij ")
        #expect(desk.text == "ghbdtn хорошо ")
    }

    @Test func previousWordIsContext() {
        // "f" alone after a Russian word is "а"; after an English one it stays.
        var desk = Desk(current: ru)
        desk.type("привет ", on: Fixture.russian)
        desk.tapShift() // the user switches to English by hand
        desk.type("f ")
        #expect(desk.text == "привет а ")

        desk = Desk()
        desk.type("hello f ")
        #expect(desk.text == "hello f ")
    }
}

@Suite struct AutoswitchGateTests {
    @Test(arguments: [AppMode.manualOnly, AppMode.off])
    func appModeKeepsItQuiet(mode: AppMode) {
        var desk = Desk()
        desk.send(.appModeChanged(mode))
        desk.type("ghbdtn [jhjij ")
        #expect(desk.text == "ghbdtn [jhjij ")
        #expect(desk.corrections.isEmpty)
        desk.send(.appModeChanged(.auto))
        desk.type("vbh ")
        #expect(desk.text == "ghbdtn [jhjij мир ")
    }

    @Test func manualRetypeWorksInManualOnly() {
        var desk = Desk()
        desk.send(.appModeChanged(.manualOnly))
        desk.type("ghbdtn")
        desk.tapOption()
        #expect(desk.text == "привет")
    }

    @Test func unknownFocusKeepsItQuiet() {
        var desk = Desk(focus: nil)
        desk.type("ghbdtn ")
        #expect(desk.text == "ghbdtn ")
        desk.send(.focusChanged(.unknown(bundleID: "com.apple.Safari")))
        desk.type("[jhjij ")
        #expect(desk.text == "ghbdtn [jhjij ")
        // A manual retype still works on an unknown focus.
        desk.tapOption()
        #expect(desk.text == "ghbdtn хорошо ")
    }

    @Test func passwordFieldKeepsItQuiet() {
        var desk = Desk(focus: Focus(bundleID: "com.apple.Safari", isSecureField: true))
        desk.type("ghbdtn ")
        #expect(desk.text == "ghbdtn ")
    }

    @Test func secureInputKeepsItQuiet() {
        var desk = Desk()
        desk.send(.secureInputChanged(true))
        desk.type("ghbdtn ")
        #expect(desk.text == "ghbdtn ")
        desk.send(.secureInputChanged(false))
        desk.type("[jhjij ")
        #expect(desk.text == "ghbdtn хорошо ")
    }

    @Test func ownMenuKeepsItQuiet() {
        // The menu's panel takes the keys while another app is in front: they
        // are no typing, so no word is judged and no correction is written.
        var desk = Desk()
        desk.send(.ownMenuChanged(true))
        desk.type("ntcn ")
        #expect(desk.text == "ntcn ")
        #expect(desk.log.isEmpty)
        desk.send(.ownMenuChanged(false))
        desk.type("[jhjij ")
        #expect(desk.text == "ntcn хорошо ")
    }

    @Test func settingToggle() {
        var desk = Desk(Settings(autoswitch: false))
        desk.type("ghbdtn ")
        #expect(desk.text == "ghbdtn ")
        desk.send(.settingsChanged(Settings(autoswitch: true)))
        desk.type("[jhjij ")
        #expect(desk.text == "ghbdtn хорошо ")
    }

    @Test func bothShiftsTurnItOff() {
        var desk = Desk()
        desk.time += 0.3
        for (keyCode, flags) in [(UInt16(56), Keyboard.leftShift), (60, Keyboard.leftShift | Keyboard.rightShift),
                                 (56, Keyboard.rightShift), (60, 0)]
        {
            desk.time += 0.01
            desk.send(.flagsChanged(keyCode: keyCode, flags: flags, origin: .user, time: desk.time))
        }
        #expect(desk.log == [.autoswitchChanged(false)])
        desk.type("ghbdtn ")
        #expect(desk.text == "ghbdtn ")
    }

    @Test func noClassifierNoSwitch() {
        var desk = Desk(classifier: nil)
        desk.type("ghbdtn ")
        #expect(desk.text == "ghbdtn ")
        desk.send(.classifierChanged(Desk.classifier))
        desk.type("[jhjij ")
        #expect(desk.text == "ghbdtn хорошо ")
    }

    @Test func cancelledSwitchLeavesTheWord() {
        var desk = Desk()
        desk.cancelRetypes = true
        desk.type("[jhjij vbh ")
        #expect(desk.text.hasPrefix("[jhjij "))
        #expect(desk.appLayout == en)
        #expect(desk.corrections.isEmpty)
    }
}

@Suite struct AutoswitchUndoTests {
    @Test func backspaceRightAfterUndoesAndLearns() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.press(KeyCode.delete)
        #expect(desk.text == "[jhjij ")
        #expect(desk.appLayout == en)
        #expect(desk.undone == [seq])
        // The next Backspace is an ordinary one.
        desk.press(KeyCode.delete)
        #expect(desk.text == "[jhjij")
        #expect(desk.undone.count == 1)
        // The space typed again says the word was meant as typed.
        desk.type(" ")
        #expect(desk.learned == ["jhjij"], "the bracket is no part of a word")
    }

    @Test func undoneWordIsNotSwitchedAgain() {
        var desk = Desk()
        desk.type("[jhjij!")
        desk.press(KeyCode.delete)
        #expect(desk.text == "[jhjij!")
        desk.type(" ")
        #expect(desk.text == "[jhjij! ")
        #expect(desk.corrections.count == 1)
        desk.type("vbh ")
        #expect(desk.text == "[jhjij! мир ")
    }

    @Test func undoAfterSwitchInsideTheWord() {
        var desk = Desk()
        desk.type("ghbdtn ")
        #expect(desk.text == "привет ")
        desk.press(KeyCode.delete)
        #expect(desk.text == "ghbdtn ")
        desk.type("vbh")
        #expect(desk.learned == ["ghbdtn"])
        #expect(desk.undone.count == 1)
    }

    @Test func backspaceRightAfterEarlySwitchUndoesAndLearnsAtWordEnd() {
        var desk = Desk()
        desk.type("ghb")
        desk.press(KeyCode.delete)
        #expect(desk.text == "ghb")
        #expect(desk.learned.isEmpty, "only the start of the word is known")
        #expect(desk.undone.isEmpty, "never reported")
        desk.type("dtn ")
        #expect(desk.text == "ghbdtn ")
        #expect(desk.learned == ["ghbdtn"])
    }

    @Test func aManualRetypeAfterAnUndoInsideTheWordLearnsNothing() {
        var desk = Desk()
        desk.type("ghb")
        desk.press(KeyCode.delete)
        desk.type("dtn")
        // The user retypes the word themselves: they want it switched after
        // all, so "do not switch" is no lesson to learn.
        desk.tapOption()
        #expect(desk.text == "привет")
        desk.type(" ")
        #expect(desk.text == "привет ")
        #expect(desk.learned.isEmpty)
    }

    @Test func backspaceInsideTheWordFixesATypo() {
        var desk = Desk()
        desk.type("ghbdtnn")
        desk.press(KeyCode.delete)
        #expect(desk.text == "привет")
        desk.type(" ")
        #expect(desk.text == "привет ")
        #expect(desk.undone.isEmpty)
    }

    @Test func noLearningWhenOff() {
        var desk = Desk(Settings(learnFromUndos: false))
        desk.type("[jhjij ")
        desk.press(KeyCode.delete)
        #expect(desk.text == "[jhjij ")
        #expect(desk.learned.isEmpty)
        #expect(desk.undone.count == 1)
    }

    @Test func anotherKeyEndsTheChance() {
        var desk = Desk()
        desk.type("[jhjij v")
        desk.press(KeyCode.delete)
        #expect(desk.text == "хорошо ")
        #expect(desk.undone.isEmpty)
    }

    @Test func undoAction() {
        let f13: UInt16 = 105
        var settings = Settings()
        settings.hotkeys.append(HotkeyBinding(.key(keyCode: f13, modifiers: []), action: .undoLastCorrection))
        var desk = Desk(settings)
        desk.type("[jhjij ")
        desk.press(f13)
        #expect(desk.text == "[jhjij ")
        #expect(desk.learned == ["jhjij"], "the bracket is no part of a word")
        // Nothing left to undo.
        desk.press(f13)
        #expect(desk.text == "[jhjij ")
    }

    @Test func hintUndoAfterClickOnIt() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.send(.click(time: desk.time, onHint: true))
        desk.send(.undoLastCorrection(seq: seq, time: desk.time))
        desk.settle()
        #expect(desk.text == "[jhjij ")
        #expect(desk.undone.count == 1)
    }

    @Test(arguments: [false, true])
    func backspaceAfterClickIsOrdinary(onHint: Bool) {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.send(.click(time: desk.time, onHint: onHint))
        desk.press(KeyCode.delete)
        #expect(desk.text == "хорошо")
        #expect(desk.undone.isEmpty)
    }

    @Test func undoEventWithoutCorrectionDoesNothing() {
        var desk = Desk()
        desk.type("hello ")
        desk.send(.undoLastCorrection(seq: 1, time: desk.time))
        desk.settle()
        #expect(desk.text == "hello ")
        #expect(desk.log.isEmpty)
    }

    @Test func focusChangeEndsTheChance() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.send(.focusChanged(Desk.textEdit))
        desk.send(.undoLastCorrection(seq: seq, time: desk.time))
        desk.settle()
        #expect(desk.text == "хорошо ")
    }
}

@Suite struct LearnableWordTests {
    @Test func readingThatTheListTakes() {
        #expect(CorrectionUndo.learnable("Ghbdtn", or: "Привет") == "ghbdtn")
        #expect(CorrectionUndo.learnable("[jhjij", or: "хорошо") == "jhjij")
        #expect(CorrectionUndo.learnable("ds,jh", or: "выбор") == "выбор")
        #expect(CorrectionUndo.learnable("a/b", or: "ф.и") == nil)
    }

    @Test func learnedWordStopsTheSwitch() {
        // What the app stores comes back in the next snapshot.
        var desk = Desk()
        desk.type("ds,jh ")
        #expect(desk.text == "выбор ")
        desk.press(KeyCode.delete)
        desk.type(" ")
        let word = desk.learned.first ?? ""
        desk.send(.settingsChanged(Settings(exceptions: [word])))
        desk.type("ds,jh ")
        #expect(desk.text == "ds,jh  ds,jh ")
    }
}

@Suite struct AppSettingsSnapshotTests {
    @Test func exceptionsAndLearningGoToTheTap() {
        var settings = AppSettings()
        settings.words.add("Ghbdtn")
        WordRulesTests.learn("vbh", in: &settings.words, at: 1)
        WordRulesTests.learn("ytn", in: &settings.words, at: 1, app: "com.apple.Notes")
        #expect(settings.snapshot.exceptions == ["ghbdtn", "vbh"])
        #expect(settings.snapshot.appExceptions == ["com.apple.Notes": ["ytn"]])
        #expect(settings.snapshot.learnFromUndos)
        settings.words.learnFromUndos = false
        #expect(!settings.snapshot.learnFromUndos)
    }
}

/// Whatever may move the caret or change the text ends the chance to undo:
/// an undo then would erase someone else's text.
@Suite struct AutoswitchUndoSafetyTests {
    @Test func clickElsewhereEndsTheHintUndo() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.send(.click(time: desk.time)) // another paragraph, no AX there
        desk.send(.undoLastCorrection(seq: seq, time: desk.time))
        desk.settle()
        #expect(desk.text == "хорошо ")
        #expect(desk.undone.isEmpty)
        #expect(desk.learned.isEmpty)
    }

    @Test func clickWhileTheSwitchIsInFlightMakesItFinal() throws {
        var desk = Desk()
        desk.type("[jhjij ", settling: false)
        desk.send(.click(time: desk.time))
        desk.settle()
        #expect(try #require(desk.corrections.first).undoable == false, "no hint with Undo")
        desk.press(KeyCode.delete)
        #expect(desk.undone.isEmpty)
    }

    @Test func clickEndsAnOpenSwitchInsideTheWord() {
        var desk = Desk()
        desk.type("ghb")
        #expect(desk.text == "при")
        desk.send(.click(time: desk.time))
        desk.type("ljv ") // "дом", somewhere else
        #expect(desk.text == "придом ")
        #expect(desk.corrections.isEmpty, "the old word is not reported with the new letters")
        desk.press(KeyCode.delete)
        #expect(desk.text == "придом")
        #expect(desk.undone.isEmpty)
    }

    @Test func clickOnTheHintKeepsAnOpenSwitchFromGrowing() {
        var desk = Desk()
        desk.type("ghb")
        desk.send(.click(time: desk.time, onHint: true)) // an older hint
        desk.type("ljv ")
        #expect(desk.corrections.isEmpty)
    }

    @Test func navigationKeyEndsAnOpenSwitch() {
        var desk = Desk()
        desk.type("ghb")
        desk.press(KeyCode.leftArrow)
        desk.type("ljv ")
        #expect(desk.corrections.isEmpty)
        desk.press(KeyCode.delete)
        #expect(desk.undone.isEmpty)
    }

    @Test(arguments: [HotkeyAction.pastePlain, .switchLayout, .selectLanguage("ru"), .toggleAutoswitch])
    func shortcutEndsTheChance(action: HotkeyAction) {
        let f13: UInt16 = 105
        var settings = Settings()
        settings.hotkeys.append(HotkeyBinding(.key(keyCode: f13, modifiers: []), action: action))
        var desk = Desk(settings)
        desk.type("[jhjij ")
        desk.press(f13) // a plain paste would put text after the word
        desk.press(KeyCode.delete)
        #expect(desk.text == "хорошо")
        #expect(desk.undone.isEmpty)
    }

    @Test func olderHintDoesNotUndoANewerSwitch() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        desk.type("руддщ ", on: Fixture.russian)
        #expect(desk.text == "хорошо hello ")
        #expect(desk.corrections.count == 2)
        let older = desk.corrections[0].seq
        let newer = desk.corrections[1].seq
        desk.send(.undoLastCorrection(seq: older, time: desk.time))
        desk.settle()
        #expect(desk.text == "хорошо hello ")
        #expect(desk.undone.isEmpty)
        desk.send(.undoLastCorrection(seq: newer, time: desk.time))
        desk.settle()
        #expect(desk.text == "хорошо руддщ ")
        #expect(desk.undone == [newer])
    }

    @Test func hintOfAWordDoesNotUndoAnOpenSwitch() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.type("руддщ ", on: Fixture.russian)
        desk.type("ghb")
        desk.send(.undoLastCorrection(seq: seq, time: desk.time))
        desk.settle()
        #expect(desk.text == "хорошо hello при")
    }

    @Test func undoReportsOnlyOncePosted() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.press(KeyCode.delete, settling: false)
        #expect(desk.undone.isEmpty)
        #expect(desk.learned.isEmpty)
        desk.settle()
        #expect(desk.text == "[jhjij ")
        #expect(desk.undone == [seq])
        desk.type(" ")
        #expect(desk.learned == ["jhjij"])
    }

    @Test func cancelledUndoKeepsTheTextAndLetsTheBackspaceThrough() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.cancelRetypes = true // the caret check finds other text
        desk.press(KeyCode.delete, settling: false)
        desk.type("ljv", settling: false) // typed while the undo is in flight
        desk.settle()
        #expect(desk.text == "хорошодом", "an ordinary Backspace, then the letters")
        #expect(desk.appLayout == ru)
        #expect(desk.undone.isEmpty)
        #expect(desk.learned.isEmpty)
        #expect(desk.log.contains(.correctionUndoFailed(seq: seq)))
    }

    @Test func cancelledHintUndoChangesNothing() throws {
        var desk = Desk()
        desk.type("[jhjij ")
        let seq = try #require(desk.corrections.first).seq
        desk.cancelRetypes = true
        desk.send(.click(time: desk.time, onHint: true))
        desk.send(.undoLastCorrection(seq: seq, time: desk.time))
        desk.settle()
        #expect(desk.text == "хорошо ")
        #expect(desk.learned.isEmpty)
        #expect(desk.log.contains(.correctionUndoFailed(seq: seq)))
    }

    @Test func switchInsideTheWordIsNotTakenBackAtItsEnd() {
        // "ghb" starts no English word, so it switches early; the whole
        // "ghbzzz" is English in this model. One retype, not two.
        let classifier = Classifier(model: ModelFixture.model(withRareEnglish: ["ghbzzz"]))
        var desk = Desk(classifier: classifier)
        desk.type("ghbzzz ")
        #expect(desk.text == Fixture.russian.type(Fixture.abc.strokes("ghbzzz ")))
        #expect(desk.appLayout == ru)
        #expect(desk.corrections.count == 1)
        #expect(desk.corrections.first?.source == en)
    }
}
