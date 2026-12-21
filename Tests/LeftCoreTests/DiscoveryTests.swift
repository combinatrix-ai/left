import Foundation
import Testing
@testable import LeftCore

func makeHome(dirs: [String] = [], files: [String] = []) throws -> URL {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("left-test-\(UUID().uuidString)")
    for dir in dirs { try FileManager.default.createDirectory(at: home.appendingPathComponent(dir), withIntermediateDirectories: true) }
    for file in files {
        let url = home.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data())
    }
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
}

@Test func discoversClaudeCodexAndAntigravityAccounts() throws {
    let home = try makeHome(
        dirs: [".claude", ".codex", ".claude-acme/projects", ".codex-acme/sessions", ".claude-team/.claude-acme/projects"],
        files: [".claude-acme/auth-not-opened.json", ".claude-team/.claude-other/settings.json"])
    let found = Discovery.accounts(home: home, hasExecutable: { $0 == "agy" })
    #expect(found == [
        AccountID(kind: .claude, dir: nil),
        AccountID(kind: .claude, dir: "~/.claude-acme"),
        AccountID(kind: .claude, dir: "~/.claude-team/.claude-acme"),
        AccountID(kind: .claude, dir: "~/.claude-team/.claude-other"),
        AccountID(kind: .codex, dir: nil),
        AccountID(kind: .codex, dir: "~/.codex-acme"),
        AccountID(kind: .antigravity, dir: nil),
    ])
}

@Test func ignoresDirectoriesThatDoNotLookLikeConfigs() throws {
    let home = try makeHome(dirs: [".claude-empty", ".codex-empty", ".claude-backup/cache"], files: [".claude.json"])
    #expect(Discovery.accounts(home: home, hasExecutable: { _ in false }).isEmpty)
}

@Test func codexHomeWithConfigTomlCounts() throws {
    let home = try makeHome(files: [".codex-work/config.toml"])
    #expect(Discovery.accounts(home: home, hasExecutable: { _ in false }) == [AccountID(kind: .codex, dir: "~/.codex-work")])
}

@Test func displayNamesDeriveFromProviderAndDirectory() {
    #expect(AccountID(kind: .claude, dir: nil).displayName == "claude")
    #expect(AccountID(kind: .claude, dir: "~/.claude-acme").displayName == "claude · acme")
    #expect(AccountID(kind: .claude, dir: "~/.claude-team/.claude-acme").displayName == "claude · team/acme")
    #expect(AccountID(kind: .codex, dir: "~/.codex-acme").displayName == "codex · acme")
    #expect(AccountID(kind: .antigravity, dir: nil).displayName == "antigravity")
}

@Test func absoluteDirExpandsTilde() {
    let home = URL(fileURLWithPath: "/Users/x")
    #expect(AccountID(kind: .claude, dir: "~/.claude-acme").absoluteDir(home: home) == "/Users/x/.claude-acme")
    #expect(AccountID(kind: .claude, dir: nil).absoluteDir(home: home) == nil)
}
