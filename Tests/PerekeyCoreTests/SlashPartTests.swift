// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import PerekeyCore

private let en = Fixture.abc.id
private let ru = Fixture.russian.id

/// A "/" between two words ends a part of the token: each part is judged as
/// a word of its own (`WordJudge.endsPart`).
@Suite struct SlashPartTests {
    @Test func aPartInTheWrongLayoutSwitchesAtTheSlash() throws {
        // No impossible start: "[jhjij" is judged at its end, here the "/".
        var desk = Desk()
        desk.type("[jhjij/")
        #expect(desk.text == "хорошо/")
        #expect(desk.appLayout == ru)
        desk.type("vbh ")
        #expect(desk.text == "хорошо/мир ")
        let correction = try #require(desk.corrections.first)
        #expect(correction.original == "[jhjij")
        #expect(correction.replacement == "хорошо")
    }

    @Test func thePartAfterTheSlashIsAWordOfItsOwn() {
        // The whole token reads as code and stays; its last part does not.
        var desk = Desk(current: ru)
        desk.type("привет/цщкдв ", on: Fixture.russian)
        #expect(desk.text == "привет/world ")
        #expect(desk.appLayout == en)
    }

    @Test(arguments: ["github.com/ghbdtn ", "b/ghbdtn ", "ghBdtn/vbh ", "~/ghbdtn ", "/ghbdtn "])
    func theTokenStaysWhole(typed: String) {
        // Code before the "/", one key, a capital inside, nothing before it.
        var desk = Desk()
        desk.type(typed)
        #expect(desk.text == typed)
        #expect(desk.corrections.isEmpty)
    }

    @Test(arguments: [[Fixture.abc, Fixture.russianPC], [Fixture.abc, Fixture.russian, Fixture.ukrainianPC]])
    func noCutWhereTheKeyOfTheSlashTypesSomethingElse(layouts: [LayoutMap]) {
        // Russian – PC types "." on the key of "/"; Ukrainian – PC too, and the
        // word may switch to it. The "/" would not come back as "/".
        var desk = Desk(layouts: layouts)
        desk.type("[jhjij/vbh ")
        #expect(desk.text == "[jhjij/vbh ")
    }

    @Test func backspaceRightAfterUndoesThePart() throws {
        var desk = Desk()
        desk.type("[jhjij/")
        #expect(desk.text == "хорошо/")
        desk.press(KeyCode.delete)
        #expect(desk.text == "[jhjij/")
        #expect(desk.appLayout == en)
        // The undone token is left alone to its end, as an undone word is.
        desk.type("vbh ")
        #expect(desk.text == "[jhjij/vbh ")
        #expect(desk.learned == ["jhjij"], "the bracket is no part of a word")
    }

    @Test func alwaysFixActsOnThePart() {
        var desk = Desk(Settings(alwaysFix: WordRules(always: ["аня"]).alwaysFixTable))
        desk.type("hello/Fyz ")
        #expect(desk.text == "hello/Аня ")
    }

    @Test func theRetypeShortcutTakesThePartThenTheToken() {
        var desk = Desk(Settings(typoCorrection: false), current: ru)
        desk.type("привет/мир", on: Fixture.russian)
        desk.tapOption()
        #expect(desk.text == "привет/vbh")
        desk.tapOption()
        #expect(desk.text == "привет/мир")
        desk.tapOption()
        #expect(desk.text == "ghbdtn/vbh")
    }

    @Test func offWithoutAutomaticSwitching() {
        var desk = Desk(Settings(autoswitch: false, typoCorrection: false))
        desk.type("[jhjij/vbh ")
        #expect(desk.text == "[jhjij/vbh ")
    }
}

/// The mark after a switched word is what the other layout types on that
/// key: "ghbdtn/" is "привет/" where the key types "/" (Russian) and
/// "привет." where it types "." (Russian – PC). Not a gap: the key of "/"
/// is no key of a sentence mark in both, and the rule is the same for every
/// key of the group `/ ? , . ; ' [ ] \` ` and their Shift forms.
@Suite struct MarkAfterSwitchTests {
    /// Sentence marks, `, . ; :` and `!`, stay what they were typed.
    @Test(arguments: [Fixture.russian, Fixture.russianPC],
          [("ghbdtn, ", "привет, "), ("ghbdtn. ", "привет. "), ("ghbdtn; ", "привет; "),
           ("ghbdtn: ", "привет: "), ("ghbdtn! ", "привет! ")])
    func aSentenceMarkStays(layout: LayoutMap, pair: (typed: String, expected: String)) {
        var desk = Desk(layouts: [Fixture.abc, layout])
        desk.type(pair.typed)
        #expect(desk.text == pair.expected)
    }

    /// Every other key of the group types what the layout has on it.
    @Test(arguments: [
        (Fixture.russian, "ghbdtn/ ", "привет/ "), (Fixture.russianPC, "ghbdtn/ ", "привет. "),
        (Fixture.russian, "ghbdtn? ", "привет? "), (Fixture.russianPC, "ghbdtn? ", "привет, "),
        (Fixture.russian, "ghbdtn' ", "приветэ "), (Fixture.russianPC, "ghbdtn' ", "приветэ "),
        (Fixture.russian, "ghbdtn[ ", "приветх "), (Fixture.russianPC, "ghbdtn] ", "приветъ "),
        (Fixture.russian, "ghbdtn` ", "привет] "), (Fixture.russianPC, "ghbdtn` ", "приветё "),
        (Fixture.russian, "ghbdtn\\ ", "приветё "), (Fixture.russianPC, "ghbdtn| ", "привет/ "),
        // The Shift forms: " { } ~ |. Russian – PC has a Latin Ë (U+00CB) on Shift+`, as the system layout does.
        (Fixture.russian, "ghbdtn\" ", "приветЭ "), (Fixture.russianPC, "ghbdtn\" ", "приветЭ "),
        (Fixture.russian, "ghbdtn{ ", "приветХ "), (Fixture.russianPC, "ghbdtn{ ", "приветХ "),
        (Fixture.russian, "ghbdtn} ", "приветЪ "), (Fixture.russianPC, "ghbdtn} ", "приветЪ "),
        (Fixture.russian, "ghbdtn~ ", "привет[ "), (Fixture.russianPC, "ghbdtn~ ", "приветË "),
        (Fixture.russian, "ghbdtn| ", "приветЁ "),
    ])
    func theKeyTypesWhatTheLayoutHasOnIt(layout: LayoutMap, typed: String, expected: String) {
        var desk = Desk(layouts: [Fixture.abc, layout])
        desk.type(typed)
        #expect(desk.text == expected)
    }

    /// A path stays a path where the "/" would become ".".
    @Test(arguments: [Fixture.russian, Fixture.russianPC])
    func aPathStaysAPath(layout: LayoutMap) {
        var desk = Desk(layouts: [Fixture.abc, layout])
        desk.type("usr/local ")
        #expect(desk.text == "usr/local ")
    }

    /// The part rule does not cut where the key does not come back as "/";
    /// the token is judged whole, and its keys read as the layout types them.
    /// Known limit, not a goal: "привет.мир" typed on Russian – PC reads the
    /// "/" key as ".", so a path-like Russian token is not cut there.
    @Test func aSlashInsideReadsAsTheLayoutTypesIt() {
        var desk = Desk(layouts: [Fixture.abc, Fixture.russianPC])
        desk.type("ghbdtn/vbh ")
        #expect(desk.text == "привет.мир ")
    }
}
