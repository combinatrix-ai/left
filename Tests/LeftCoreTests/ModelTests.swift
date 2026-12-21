import Testing
@testable import LeftCore

@Test func accountIDDescribesProviderAndDirectory() {
    #expect(AccountID(kind: .claude, dir: "~/.claude-acme").description == "claude:~/.claude-acme")
    #expect(AccountID(kind: .codex, dir: nil).description == "codex")
}
