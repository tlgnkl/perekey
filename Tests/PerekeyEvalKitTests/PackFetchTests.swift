// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing

/// `scripts/fetch-pack.sh` and `scripts/quality.sh --pack`: a published pack is read only when its SHA-256 matches.
/// The pack here is a local file; nothing touches the network.
@Suite struct PackFetchTests {
    struct Result {
        var status: Int32
        var out: String
        var err: String
    }

    static func run(_ script: String, _ arguments: [String], environment extra: [String: String] = [:]) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [Repo.path(script)] + arguments
        var environment = ProcessInfo.processInfo.environment
        for key in ["QUALITY_BASE", "QUALITY_PACK_URL", "QUALITY_PACK_SHA256", "GITHUB_EVENT_NAME", "GITHUB_ACTIONS"] { environment[key] = nil }
        environment.merge(extra) { $1 }
        process.environment = environment
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, out: String(decoding: outData, as: UTF8.self),
                      err: String(decoding: errData, as: UTF8.self))
    }

    /// A folder to work in and a small pack `<name>/cases/a.jsonl` in it, as `.tar.zst`; returns the folder, the file and its hash.
    static func makePack(content: String = UUID().uuidString) throws -> (folder: URL, file: URL, sha256: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fetch-pack-\(UUID().uuidString)")
        let inner = folder.appendingPathComponent("layoutbench-test/cases")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try (content + "\n").write(to: inner.appendingPathComponent("a.jsonl"), atomically: true, encoding: .utf8)
        let file = folder.appendingPathComponent("layoutbench-test.tar.zst")
        let made = try Self.shell("cd '\(folder.path)' && tar -cf - layoutbench-test | zstd -q -19 -o '\(file.path)'")
        #expect(made.status == 0, "\(made.err)")
        let hash = try Self.shell("shasum -a 256 '\(file.path)' | cut -d' ' -f1")
        return (folder, file, hash.out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test func aPackWithItsHashIsUnpackedAndItsCasesAreNamed() throws {
        let pack = try Self.makePack()
        defer { try? FileManager.default.removeItem(at: pack.folder) }
        let cache = pack.folder.appendingPathComponent("cache").path
        let result = try Self.run("scripts/fetch-pack.sh", [pack.file.path, pack.sha256, cache])
        #expect(result.status == 0, "\(result.err)")
        #expect(result.out.trimmingCharacters(in: .whitespacesAndNewlines) == "\(cache)/\(pack.sha256)/cases")
        #expect(FileManager.default.fileExists(atPath: "\(cache)/\(pack.sha256)/cases/a.jsonl"))
        // A second call reads the cache.
        let again = try Self.run("scripts/fetch-pack.sh", ["/no/such/file.tar.zst", pack.sha256, cache])
        #expect(again.status == 0, "\(again.err)")
    }

    @Test func aPackThatDoesNotMatchItsHashIsNotUsed() throws {
        let pack = try Self.makePack()
        defer { try? FileManager.default.removeItem(at: pack.folder) }
        let cache = pack.folder.appendingPathComponent("cache").path
        let wrong = String(repeating: "0", count: 64)
        let result = try Self.run("scripts/fetch-pack.sh", [pack.file.path, wrong, cache])
        #expect(result.status == 2)
        #expect(result.err.contains("expected \(wrong)"))
        #expect(!FileManager.default.fileExists(atPath: "\(cache)/\(wrong).tar.zst"))
        #expect(!FileManager.default.fileExists(atPath: "\(cache)/\(wrong)"))
    }

    @Test func aCachedFileThatWasChangedIsFetchedAgainAndChecked() throws {
        let pack = try Self.makePack()
        defer { try? FileManager.default.removeItem(at: pack.folder) }
        let cache = pack.folder.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try "not a pack".write(to: cache.appendingPathComponent("\(pack.sha256).tar.zst"), atomically: true, encoding: .utf8)
        let result = try Self.run("scripts/fetch-pack.sh", [pack.file.path, pack.sha256, cache.path])
        #expect(result.status == 0, "\(result.err)")
        #expect(result.err.contains("does not match its hash"))
        // And with no good source the bad cache file is not used.
        try "not a pack".write(to: cache.appendingPathComponent("\(pack.sha256).tar.zst"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: cache.appendingPathComponent(pack.sha256))
        let none = try Self.run("scripts/fetch-pack.sh", ["/no/such/file.tar.zst", pack.sha256, cache.path])
        #expect(none.status == 2)
    }

    @Test func anUnpackedFolderWithoutTheMarkIsUnpackedAgain() throws {
        let pack = try Self.makePack()
        defer { try? FileManager.default.removeItem(at: pack.folder) }
        let cache = pack.folder.appendingPathComponent("cache")
        let first = try Self.run("scripts/fetch-pack.sh", [pack.file.path, pack.sha256, cache.path])
        #expect(first.status == 0, "\(first.err)")
        let folder = cache.appendingPathComponent(pack.sha256)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".ok").path))
        // A cut unpacking: the cases folder is there, the mark is not, and a file of the pack is missing.
        let cases = folder.appendingPathComponent("cases")
        let victim = try FileManager.default.contentsOfDirectory(atPath: cases.path).sorted().first!
        try FileManager.default.removeItem(at: cases.appendingPathComponent(victim))
        try FileManager.default.removeItem(at: folder.appendingPathComponent(".ok"))
        let again = try Self.run("scripts/fetch-pack.sh", ["/no/such/file.tar.zst", pack.sha256, cache.path])
        #expect(again.status == 0, "\(again.err)")
        #expect(FileManager.default.fileExists(atPath: cases.appendingPathComponent(victim).path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".ok").path))
    }

    @Test func aHashThatIsNotSHA256IsRefusedAndPlainHTTPIsNot() throws {
        let short = try Self.run("scripts/fetch-pack.sh", ["x.tar.zst", "abc"])
        #expect(short.status == 2)
        let http = try Self.run("scripts/fetch-pack.sh", ["http://example.com/x.tar.zst", String(repeating: "a", count: 64),
                                                          FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path])
        #expect(http.status == 2)
        #expect(http.err.contains("only https"))
    }

    @Test func theQualityScriptNeedsTheHashWithThePack() throws {
        let pack = try Self.makePack()
        defer { try? FileManager.default.removeItem(at: pack.folder) }
        let noHash = try Self.run("scripts/quality.sh", ["--check-pack", "--pack", pack.file.path])
        #expect(noHash.status == 2)
        #expect(noHash.err.contains("--pack-sha256"))
        let full = try Self.run("scripts/quality.sh", ["--full", "--check-pack", "--pack", pack.file.path, "--pack-sha256", pack.sha256])
        #expect(full.status == 2)
        let wrong = try Self.run("scripts/quality.sh", ["--check-pack", "--pack", pack.file.path, "--pack-sha256", String(repeating: "1", count: 64)])
        #expect(wrong.status == 2)
        #expect(wrong.err.contains("is not used"))
    }

    @Test func theQualityScriptTakesThePackFromTheEnvironment() throws {
        let pack = try Self.makePack()
        defer { try? FileManager.default.removeItem(at: pack.folder) }
        defer { try? FileManager.default.removeItem(atPath: Repo.path(".build/pack-cache/\(pack.sha256).tar.zst")) }
        defer { try? FileManager.default.removeItem(atPath: Repo.path(".build/pack-cache/\(pack.sha256)")) }
        let result = try Self.run("scripts/quality.sh", ["--check-pack"],
                                  environment: ["QUALITY_PACK_URL": pack.file.path, "QUALITY_PACK_SHA256": pack.sha256])
        #expect(result.status == 0, "\(result.err)")
        #expect(result.out.contains("pack: ") && result.out.contains("\(pack.sha256)/cases"))
    }
}

extension PackFetchTests {
    /// Runs a shell command line (the tests make their pack with `tar` and `zstd`).
    static func shell(_ shell: String) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", shell]
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, out: String(decoding: outData, as: UTF8.self),
                      err: String(decoding: errData, as: UTF8.self))
    }
}
