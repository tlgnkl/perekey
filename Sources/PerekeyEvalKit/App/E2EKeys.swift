// SPDX-License-Identifier: GPL-3.0-or-later

/// The keys `perekey-e2e type` presses for a text, as plain values: which key
/// code, down or up, with which flags. The tool turns them into CGEvents and
/// posts them; nothing here posts, so the plan is tested without a session.
public enum E2EKeys {
    /// `CGEventFlags.maskShift`.
    public static let shiftFlag: UInt64 = 0x20000
    /// The left Shift key.
    public static let shiftKeyCode: UInt16 = 56

    public struct Event: Equatable, Sendable {
        public var keyCode: UInt16
        public var down: Bool
        public var flags: UInt64
        /// A change of a modifier (`flagsChanged`), not a key.
        public var isModifier: Bool

        public init(keyCode: UInt16, down: Bool, flags: UInt64 = 0, isModifier: Bool = false) {
            self.keyCode = keyCode
            self.down = down
            self.flags = flags
            self.isModifier = isModifier
        }
    }

    private static let unshifted: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45,
        "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "0": 29,
        ",": 43, ".": 47, ";": 41, "'": 39, "[": 33, "]": 30, "-": 27, "=": 24, "/": 44, "`": 50, "\\": 42,
        " ": 49,
    ]

    /// The characters of the Shift level of the ABC layout, each on the key of its base character.
    private static let shifted: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
    ]

    /// The key code of a character and whether it needs Shift; nil when ABC has no key for it.
    public static func key(for character: Character) -> (keyCode: UInt16, shift: Bool)? {
        if let code = unshifted[character] { return (code, false) }
        if let base = shifted[character], let code = unshifted[base] { return (code, true) }
        if character.isUppercase, character.isASCII, let code = unshifted[Character(character.lowercased())] {
            return (code, true)
        }
        return nil
    }

    /// What a person does for one character: Shift down, the key down and up
    /// with the Shift flag, Shift up. Without Shift, the key alone.
    public static func events(for character: Character) -> [Event]? {
        guard let (code, shift) = key(for: character) else { return nil }
        guard shift else { return [Event(keyCode: code, down: true), Event(keyCode: code, down: false)] }
        return [
            Event(keyCode: shiftKeyCode, down: true, flags: shiftFlag, isModifier: true),
            Event(keyCode: code, down: true, flags: shiftFlag),
            Event(keyCode: code, down: false, flags: shiftFlag),
            Event(keyCode: shiftKeyCode, down: false, flags: 0, isModifier: true),
        ]
    }
}
