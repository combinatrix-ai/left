import Foundation
import Testing
@testable import LeftCore

private let home = URL(fileURLWithPath: "/Users/acme")

@Test func directoriesUnderHomeAreStoredWithTilde() throws {
    #expect(try AccountID.normalizedDir("/Users/acme/.claude-work", kind: .claude, home: home) == "~/.claude-work")
    #expect(try AccountID.normalizedDir("~/.codex-work/", kind: .codex, home: home) == "~/.codex-work")
    #expect(try AccountID.normalizedDir(" ~/a/../.claude-work ", kind: .claude, home: home) == "~/.claude-work")
}

@Test func directoriesOutsideHomeStayAbsolute() throws {
    #expect(try AccountID.normalizedDir("/Volumes/acme/claude", kind: .claude, home: home) == "/Volumes/acme/claude")
    #expect(try AccountID.normalizedDir("/Users/acme2/.claude", kind: .claude, home: home) == "/Users/acme2/.claude")
}

@Test func emptyAndDefaultFoldersMeanTheDefaultAccount() throws {
    #expect(try AccountID.normalizedDir("", kind: .claude, home: home) == nil)
    #expect(try AccountID.normalizedDir("~/.claude", kind: .claude, home: home) == nil)
    #expect(try AccountID.normalizedDir("/Users/acme/.codex", kind: .codex, home: home) == nil)
    #expect(try AccountID.normalizedDir("/Users/acme/.codex", kind: .claude, home: home) == "~/.codex")
    #expect(try AccountID.normalizedDir("/anything", kind: .antigravity, home: home) == nil)
}

@Test func relativePathsAreRefused() {
    #expect(throws: AccountEditError.relativeDir("acme/claude")) {
        try AccountID.normalizedDir("acme/claude", kind: .claude, home: home)
    }
}

@Test func addedAccountComesAfterExistingOnesAndKeepsTheirSettings() throws {
    var config = Config()
    let discovered = [AccountID(kind: .claude, dir: nil), AccountID(kind: .codex, dir: nil)]
    let added = try config.addAccount(AccountID(kind: .claude, dir: "~/.claude-acme"), discovered: discovered)
    #expect(config.accounts.map(\.id) == ["claude", "codex", "claude:~/.claude-acme"])
    #expect(added.id.dir == "~/.claude-acme")
    #expect(!added.key.isEmpty)
    #expect(config.resolve(discovered: discovered).last == added)
    #expect(config.accounts.last?.title == .off)
}

@Test func addingAnAccountDiscoveryMissesSurvivesResolve() throws {
    var config = Config()
    try config.addAccount(AccountID(kind: .codex, dir: "/Volumes/acme/codex"), discovered: [])
    let resolved = config.resolve(discovered: [])
    #expect(resolved.map(\.id.description) == ["codex:/Volumes/acme/codex"])
}

@Test func duplicateNamesTheAccountAlreadyListed() throws {
    var config = Config()
    let discovered = [AccountID(kind: .claude, dir: "~/.claude-acme")]
    config.accounts = [AccountConfig(id: "claude:~/.claude-acme", key: "A", hidden: true, name: "Acme main")]
    #expect(throws: AccountEditError.duplicate(existing: "Acme main")) {
        try config.addAccount(AccountID(kind: .claude, dir: "~/.claude-acme"), discovered: discovered)
    }
    var empty = Config()
    #expect(throws: AccountEditError.duplicate(existing: "claude")) {
        try empty.addAccount(AccountID(kind: .claude, dir: nil), discovered: [AccountID(kind: .claude, dir: nil)])
    }
    #expect(config.accounts.count == 1)
}

@Test func antigravityTakesNoFolder() {
    var config = Config()
    #expect(throws: AccountEditError.dirOnAntigravity) {
        try config.addAccount(AccountID(kind: .antigravity, dir: "~/acme"), discovered: [])
    }
}

@Test func removingADiscoveredAccountHidesIt() throws {
    var config = Config()
    let acme = AccountID(kind: .claude, dir: "~/.claude-acme")
    #expect(config.removeAccount(acme, discovered: [acme]) == .hidden)
    #expect(config.resolve(discovered: [acme]).first?.hidden == true)
    #expect(config.accounts.map(\.id) == [acme.description])
}

@Test func removingAManualAccountDeletesItsEntry() throws {
    var config = Config()
    let found = AccountID(kind: .codex, dir: nil)
    let manual = AccountID(kind: .claude, dir: "~/.claude-acme")
    try config.addAccount(manual, discovered: [found])
    #expect(config.removeAccount(manual, discovered: [found]) == .removed)
    #expect(config.resolve(discovered: [found]).map(\.id) == [found])
    #expect(config.removeAccount(manual, discovered: [found]) == nil)
}

@Test func accountsAreFoundByIdOrKey() throws {
    var config = Config()
    let added = try config.addAccount(AccountID(kind: .claude, dir: "~/.claude-acme"), discovered: [])
    let resolved = config.resolve(discovered: [])
    #expect(Config.find("claude:~/.claude-acme", in: resolved) == added)
    #expect(Config.find(added.key, in: resolved) == added)
    #expect(Config.find("zzz", in: resolved) == nil)
}

@Test func aMissingFolderFailsWithoutRunningAnything() async {
    let fetcher = LiveFetcher(home: URL(fileURLWithPath: "/Users/acme-nonexistent"))
    let status = await fetcher.fetch(AccountID(kind: .claude, dir: "~/.claude-acme"))
    #expect(status == .failed(.folderMissing(path: "~/.claude-acme")))
    let absolute = await fetcher.fetch(AccountID(kind: .codex, dir: "/Volumes/acme-nonexistent/codex"))
    #expect(absolute == .failed(.folderMissing(path: "/Volumes/acme-nonexistent/codex")))
}

@Test func tildeAndAbsoluteDirectoriesExpandForTheFetcher() {
    #expect(AccountID(kind: .claude, dir: "~/.claude-acme").absoluteDir(home: home) == "/Users/acme/.claude-acme")
    #expect(AccountID(kind: .claude, dir: "/Volumes/acme/claude").absoluteDir(home: home) == "/Volumes/acme/claude")
}
