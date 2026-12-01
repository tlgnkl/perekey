// SPDX-License-Identifier: GPL-3.0-or-later

@testable import PerekeyCore

/// A tiny language model built in the test: a few dozen words per language.
/// Enough for the golden cases; the real model needs the data cache.
enum ModelFixture {
    static let russian: [(String, UInt8)] = [
        ("а", 240), ("и", 240), ("в", 240), ("не", 235), ("на", 230), ("я", 225), ("что", 225), ("это", 220),
        ("он", 215), ("как", 210), ("но", 205), ("привет", 200), ("мир", 195), ("будет", 195), ("хорошо", 195),
        ("выбор", 170), ("ёлка", 150), ("ожидание", 150), ("спасибо", 190), ("пожалуйста", 180),
        ("работа", 185), ("время", 190), ("человек", 190), ("день", 190), ("слово", 180), ("дом", 185),
        ("город", 180), ("вопрос", 175), ("ответ", 175), ("сегодня", 185), ("завтра", 175), ("можно", 190),
        ("нужно", 185), ("просто", 185), ("очень", 190), ("только", 195), ("если", 195), ("когда", 190),
        ("потом", 170), ("здесь", 175), ("теперь", 175), ("делать", 180), ("сказать", 180), ("думать", 170),
        ("знать", 175), ("видеть", 170), ("хотеть", 170), ("письмо", 160), ("книга", 165), ("окно", 160),
        ("машина", 165), ("дорога", 160), ("вода", 165), ("земля", 160), ("небо", 155), ("солнце", 155),
        ("ночь", 165), ("утро", 160), ("вечер", 160), ("неделя", 160), ("месяц", 160), ("год", 185),
        ("программа", 165), ("компьютер", 160), ("телефон", 160), ("клавиатура", 140), ("раскладка", 130),
        ("переключение", 120), ("кто-то", 160), ("что-то", 170), ("почему", 175), ("потому", 170),
        ("ещё", 200), ("всё", 210), ("все", 215), ("трёхзвёздный", 60),
        // End in б, ж and х, which share their keys with ",", ";" and "[".
        ("нет", 225), ("хлеб", 160), ("нож", 150), ("их", 215),
        // Units of measure, and the Russian words that English function words read as on the Russian keys,
        // with the ranks of the real model: «ьн» is "my", «тщ» "no", «фт» "an".
        ("шт", 133), ("кг", 158), ("мб", 116), ("гб", 124), ("см", 174), ("мл", 135), ("дн", 113), ("тб", 107),
        ("руб", 164), ("га", 146), ("ьн", 45), ("тщ", 61), ("вщ", 75), ("пщ", 42), ("гз", 75), ("фт", 89),
    ]

    /// Words that take "ё" unambiguously: what the builder derives from the dictionary.
    static let yo = ["ещё", "ёлка", "трёхзвёздный"]

    /// Words people type without their hyphen: `data/ru/hyphen.txt`.
    static let hyphen = [
        "во-первых", "в-четвёртых", "что-то", "кто-то", "какого-нибудь", "кое-что", "по-моему", "по-русски",
        "из-за", "всё-таки", "чуть-чуть", "во-вторых", "кто-нибудь", "что-нибудь", "кто-либо", "что-либо",
        "кое-кому", "чём-либо",
    ]

    /// The words of `hyphen` marked `space`: typed with a space, they take
    /// the hyphen too.
    static let hyphenSpaced: Set = [
        "во-первых", "во-вторых", "какого-нибудь", "кто-нибудь", "что-нибудь", "кто-либо", "кое-что", "кое-кому",
        "чём-либо",
    ]

    /// Words the builder derives by rule (`ModelFormat.hyphenByRule`): one per rule.
    static let hyphenByRule = ["по-новому", "вообще-то", "тихо-тихо", "давай-ка", "опять-таки"]

    /// Words with a fixed case, and whether Perekey corrects to them.
    static let cased: [(String, Bool)] = [
        ("МВД", true), ("ВрИО", true), ("MP3", true), ("NASA", true), ("iPhone", false), ("ГОСТ", false),
    ]

    static let english: [(String, UInt8)] = [
        ("a", 240), ("i", 235), ("the", 245), ("to", 240), ("and", 240), ("of", 240), ("in", 235), ("is", 235),
        ("it", 230), ("you", 230), ("that", 230), ("he", 225), ("was", 225), ("for", 225), ("on", 225),
        ("are", 220), ("with", 220), ("as", 220), ("his", 215), ("they", 215), ("be", 220), ("at", 220),
        ("one", 215), ("have", 220), ("this", 220), ("from", 215), ("or", 215), ("had", 210), ("by", 215),
        ("hot", 180), ("word", 185), ("but", 220), ("what", 215), ("some", 210), ("we", 220), ("can", 215),
        ("out", 210), ("other", 205), ("were", 210), ("all", 215), ("there", 210), ("when", 210), ("up", 210),
        ("use", 195), ("your", 215), ("how", 210), ("said", 200), ("an", 215), ("each", 195), ("she", 210),
        ("which", 205), ("do", 215), ("their", 205), ("time", 210), ("if", 215), ("will", 215), ("way", 200),
        ("about", 210), ("many", 200), ("then", 205), ("them", 205), ("write", 185), ("would", 210),
        ("like", 210), ("so", 215), ("these", 200), ("her", 210), ("long", 195), ("make", 200), ("thing", 195),
        ("see", 200), ("him", 205), ("two", 200), ("has", 210), ("look", 195), ("more", 210), ("day", 200),
        ("could", 205), ("go", 205), ("come", 200), ("did", 205), ("number", 190), ("sound", 180), ("no", 215),
        ("most", 200), ("people", 205), ("my", 215), ("over", 200), ("know", 205), ("water", 190),
        ("than", 205), ("call", 190), ("first", 200), ("who", 210), ("may", 200), ("down", 200), ("side", 185),
        ("been", 205), ("now", 210), ("find", 195), ("hello", 190), ("world", 195), ("code", 185),
        ("am", 185), ("ha", 97), ("keyboard", 160), ("layout", 160), ("don't", 200), ("world's", 150), ("print", 170), ("let", 190),
        ("func", 120), ("var", 140), ("return", 170), ("switch", 170), ("iphone", 170),
    ]

    static let bytes: [UInt8] = build()

    /// The fixture plus English words whose prefixes do not count as
    /// possible: a word that starts like no English word but is one.
    static func model(withRareEnglish words: [String]) -> LanguageModel {
        try! LanguageModel(bytes: build(rareEnglish: words))
    }

    /// The fixture plus Russian forms wordfreq knows as rare typos ("чтото"):
    /// the case steps see a known word, as they do with the real model.
    static func model(withRussianForms words: [String]) -> LanguageModel {
        try! LanguageModel(bytes: build(russianForms: words))
    }

    /// The fixture plus Russian words and words of the hyphen rules.
    static func model(withRussianWords words: [(String, UInt8)], hyphenByRule extra: [String]) -> LanguageModel {
        try! LanguageModel(bytes: build(russianWords: words, hyphenByRule: extra))
    }

    /// The fixture plus pairs of English words with their lift in eighths of
    /// a bit; an empty first word is the start of a sentence.
    static func model(withEnglishPairs pairs: [(String, String, UInt8)]) -> LanguageModel {
        try! LanguageModel(bytes: build(englishPairs: pairs))
    }

    /// The fixture plus English words with their ranks and pairs of English words.
    static func model(withEnglishWords words: [(String, UInt8)],
                      pairs: [(String, String, UInt8)]) -> LanguageModel
    {
        try! LanguageModel(bytes: build(englishWords: words, englishPairs: pairs))
    }

    /// The fixture plus English words with their ranks, pairs of English
    /// words and pairs of Russian words (lift in eighths of a bit).
    static func model(withEnglishWords words: [(String, UInt8)], englishPairs: [(String, String, UInt8)] = [],
                      russianWords: [(String, UInt8)] = [],
                      russianPairs: [(String, String, UInt8)]) -> LanguageModel
    {
        try! LanguageModel(bytes: build(russianWords: russianWords, englishWords: words, englishPairs: englishPairs,
                                        russianPairs: russianPairs))
    }

    private static func build(rareEnglish: [String] = [], russianForms: [String] = [],
                              russianWords: [(String, UInt8)] = [], hyphenByRule extra: [String] = [],
                              englishWords: [(String, UInt8)] = [],
                              englishPairs: [(String, String, UInt8)] = [],
                              russianPairs: [(String, String, UInt8)] = []) -> [UInt8]
    {
        var builder = ModelBuilder()
        builder.meta = "fixture"
        builder.addLanguage("ru", alphabet: "абвгдеёжзийклмнопрстуфхцчшщъыьэюя-")
        builder.addLanguage("en", alphabet: "abcdefghijklmnopqrstuvwxyz'-")
        for (word, rank) in russian + russianWords {
            builder.addForm(word, language: "ru", rank: rank, weight: Double(rank))
        }
        for (word, rank) in english + englishWords {
            builder.addForm(word, language: "en", rank: rank, weight: Double(rank))
        }
        for word in russianForms { builder.addForm(word, language: "ru", rank: 104, weight: 0) }
        for word in rareEnglish {
            builder.addForm(word, language: "en", rank: 230, weight: 230, prefixes: false)
        }
        for word in ["iPhone", "Wi-Fi", "ГОСТ"] { builder.addKeep(word) }
        addCorrections(to: &builder)
        for word in extra { try! builder.addHyphen(word, language: "ru", byRule: true) }
        for (previous, word, lift) in englishPairs {
            builder.addPair(previous: previous.isEmpty ? ModelFormat.sentenceStart : fingerprint(previous),
                            word: fingerprint(word), lift: lift, language: "en")
        }
        for (previous, word, lift) in russianPairs {
            builder.addPair(previous: previous.isEmpty ? ModelFormat.sentenceStart : fingerprint(previous),
                            word: fingerprint(word), lift: lift, language: "ru")
        }
        return builder.build()
    }

    static func fingerprint(_ text: String) -> UInt64 {
        ModelFormat.Fingerprint.of(text.unicodeScalars, folded: true)
    }

    /// The tables of the stage 4 corrections.
    static func addCorrections(to builder: inout ModelBuilder) {
        for word in yo { builder.addYo(word, language: "ru") }
        for word in hyphen { try! builder.addHyphen(word, language: "ru", spaced: hyphenSpaced.contains(word)) }
        for word in hyphenByRule { try! builder.addHyphen(word, language: "ru", byRule: true) }
        for (form, corrects) in cased { builder.addCasedForm(form, corrects: corrects) }
    }

    static let model = try! LanguageModel(bytes: bytes)
}
