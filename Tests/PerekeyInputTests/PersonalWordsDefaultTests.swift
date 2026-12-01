// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import PerekeyCore
import Testing
@testable import PerekeyInput

/// «Мои слова» are on by default (decision Р3 of 2026-12-01): a new install and an
/// old file with no choice get it on, a choice of the user is kept.
struct PersonalWordsDefaultTests {
    /// A settings file as a build before the default wrote it: `personalWords` is always there.
    private static func writeOld(personalWords: Bool?, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoded = try JSONEncoder().encode(AppSettings())
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["personalWords"] = personalWords
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }

    @Test func newInstallHasItOnAndWritesNoChoice() throws {
        let (file, _, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(file.load().personalWords)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any])
        #expect(object["personalWords"] == nil, "no choice is written: a later default reaches this user")
    }

    @Test func oldFileWithOffAndNoLexiconIsTheOldDefault() throws {
        let (file, defaults, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Self.writeOld(personalWords: false, to: file.url)
        let loaded = file.load()
        #expect(loaded.personalWords)
        #expect(loaded.personalWordsChoice == nil)
        #expect(defaults.bool(forKey: "personalWordsDefaultMigrated"))
    }

    @Test func oldFileWithOffAndALexiconIsAChoice() throws {
        let (file, _, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Self.writeOld(personalWords: false, to: file.url)
        try Data("{}".utf8).write(to: directory.appending(path: "lexicon.json"))
        let loaded = file.load()
        #expect(!loaded.personalWords)
        #expect(loaded.personalWordsChoice == false)
    }

    @Test func oldFileWithOnStaysOn() throws {
        let (file, _, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Self.writeOld(personalWords: true, to: file.url)
        #expect(file.load().personalWordsChoice == true)
    }

    @Test func fileWithoutTheKeyIsOn() throws {
        let (file, _, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Self.writeOld(personalWords: nil, to: file.url)
        #expect(file.load().personalWords)
    }

    /// The user turns it off after the migration: the choice is read as a choice on every later load,
    /// though no lexicon file is there.
    @Test func aChoiceAfterTheMigrationIsKept() throws {
        let (file, defaults, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Self.writeOld(personalWords: false, to: file.url)
        var loaded = file.load()
        #expect(loaded.personalWords)
        loaded.personalWords = false
        try file.save(loaded)
        let again = SettingsFile(url: file.url, defaults: defaults).load()
        #expect(!again.personalWords)
        #expect(again.personalWordsChoice == false)
    }

    @Test func importKeepsAChoiceAndAMissingKeyIsOn() throws {
        var off = AppSettings()
        off.personalWords = false
        #expect(try SettingsTransfer.importSettings(from: SettingsTransfer.export(off)).personalWords == false)
        #expect(try SettingsTransfer.importSettings(from: SettingsTransfer.export(AppSettings())).personalWords)
    }
}
