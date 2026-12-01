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
        object["personalWordsMigrated"] = nil
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }

    private static func object(_ url: URL) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    @Test func newInstallHasItOnAndWritesNoChoice() throws {
        let (file, _, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(file.load().personalWords)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any])
        #expect(object["personalWords"] == nil, "no choice is written: a later default reaches this user")
    }

    @Test func oldFileWithOffAndNoLexiconIsTheOldDefault() throws {
        let (file, _, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Self.writeOld(personalWords: false, to: file.url)
        let loaded = file.load()
        #expect(loaded.personalWords)
        #expect(loaded.personalWordsChoice == nil)
        #expect(try Self.object(file.url)["personalWordsMigrated"] as? Bool == true, "the mark is in the file")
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

    /// The mark is in the file: an explicit off stays off with the defaults reset, or with another bundle id's
    /// defaults (dev, RECORD) on the same folder, though there is no lexicon file.
    @Test func theMarkInTheFileKeepsAnExplicitOffWhateverTheDefaults() throws {
        let (file, _, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        var off = AppSettings()
        off.personalWords = false
        try file.save(off)
        for suite in ["perekey.tests.other-\(UUID().uuidString)", "perekey.tests.other-\(UUID().uuidString)"] {
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let loaded = SettingsFile(url: file.url, defaults: defaults).load()
            #expect(loaded.personalWordsChoice == false)
            #expect(!loaded.personalWords)
        }
    }

    @Test func aFileWithoutTheMarkMigratesOnce() throws {
        let (file, _, directory) = try SettingsFileMigrationTests.fileAndDefaults()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Self.writeOld(personalWords: false, to: file.url)
        #expect(try Self.object(file.url)["personalWordsMigrated"] == nil)
        #expect(file.load().personalWordsChoice == nil)
        #expect(try Self.object(file.url)["personalWordsMigrated"] as? Bool == true)
        // The defaults are wiped and the choice made off: the second load takes it as it is.
        var chosen = file.load()
        chosen.personalWords = false
        try file.save(chosen)
        let reset = try #require(UserDefaults(suiteName: "perekey.tests.reset-\(UUID().uuidString)"))
        #expect(SettingsFile(url: file.url, defaults: reset).load().personalWordsChoice == false)
    }

    /// An export of a build before the default has `personalWords: false` for everyone: no mark, no
    /// migration (there is no lexicon to look at), so it is read as the choice «off». A known limit.
    @Test func anOldExportWithOffIsTheChoiceOff() throws {
        let old = try SettingsTransfer.importSettings(from: Data(#"{"autoswitch":true,"personalWords":false}"#.utf8))
        #expect(old.personalWordsChoice == false)
        #expect(!old.personalWords)
    }
}
