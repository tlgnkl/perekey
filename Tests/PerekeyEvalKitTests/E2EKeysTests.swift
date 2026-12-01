// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import PerekeyEvalKit

/// The events `perekey-e2e type` would post, built and compared; none is posted.
@Suite struct E2EKeysTests {
    @Test func aLetterIsOneKeyWithoutFlags() {
        #expect(E2EKeys.events(for: "a") == [.init(keyCode: 0, down: true), .init(keyCode: 0, down: false)])
    }

    @Test(arguments: [("!", 18), ("?", 44), (":", 41), ("\"", 39), ("A", 0), ("_", 27), ("~", 50), ("|", 42)] as [(String, UInt16)])
    func aShiftedCharacterIsShiftAroundItsKey(typed: String, keyCode: UInt16) {
        let character = Character(typed)
        let shift = E2EKeys.shiftFlag
        #expect(E2EKeys.events(for: character) == [
            .init(keyCode: 56, down: true, flags: shift, isModifier: true),
            .init(keyCode: keyCode, down: true, flags: shift),
            .init(keyCode: keyCode, down: false, flags: shift),
            .init(keyCode: 56, down: false, flags: 0, isModifier: true),
        ])
    }

    @Test func theShiftFlagIsTheSystemsMask() {
        #expect(E2EKeys.shiftFlag == 1 << 17, "CGEventFlags.maskShift")
    }

    @Test func everyCharacterOfABCHasAKey() {
        let all = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 `~!@#$%^&*()-_=+[{]}\\|;:'\",<.>/?"
        for character in all { #expect(E2EKeys.events(for: character) != nil, "\(character)") }
    }

    @Test func aCharacterOfNoKeyIsNil() {
        #expect(E2EKeys.events(for: "п") == nil)
        #expect(E2EKeys.events(for: "€") == nil)
    }

    @Test func theKeysAreTheOnesOfTheirBaseCharacters() {
        for (shifted, base) in [("!", "1"), ("+", "="), ("{", "["), ("<", ","), (">", "."), ("?", "/")] as [(Character, Character)] {
            #expect(E2EKeys.key(for: shifted)?.keyCode == E2EKeys.key(for: base)?.keyCode)
            #expect(E2EKeys.key(for: shifted)?.shift == true)
            #expect(E2EKeys.key(for: base)?.shift == false)
        }
    }
}
