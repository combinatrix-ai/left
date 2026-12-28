import Foundation
import Testing
@testable import LeftCore

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

func windows(_ status: AccountStatus) -> [QuotaWindow] {
    if case .ok(_, let windows, _) = status { windows } else { [] }
}

func date(_ text: String) -> Date { parseISODate(text)! }

let claudeDefault = AccountID(kind: .claude, dir: nil)
let claudeAcme = AccountID(kind: .claude, dir: "~/.claude-acme")
let codexAcme = AccountID(kind: .codex, dir: "~/.codex-acme")
let now = date("2026-12-19T13:00:00Z")

@Test func claudeMaxHasFiveHourAndWeek() throws {
    let status = ClaudeUsageParser.parse(try fixture("claude-max"), account: claudeDefault, now: now)
    guard case .ok(let plan, let list, let credits) = status else { Issue.record("not ok"); return }
    #expect(plan == "max")
    #expect(credits.isEmpty)
    #expect(list.map(\.id) == ["5h", "week"])
    #expect(list[0].state == .active(remainingPercent: 79, resetsAt: date("2026-12-19T14:20:00Z")))
    #expect(list[1].state == .active(remainingPercent: 57, resetsAt: date("2026-12-22T00:00:00Z")))
}

@Test func claudeTeamUnstartedFiveHourIsUnused() throws {
    let list = windows(ClaudeUsageParser.parse(try fixture("claude-team"), account: claudeAcme, now: now))
    #expect(list.map(\.id) == ["5h", "week"])
    #expect(list[0].state == .unused)
    #expect(list[1].state == .active(remainingPercent: 90, resetsAt: date("2026-12-21T21:00:00Z")))
}

@Test func claudeEnterpriseHasOnlyMonthlySpend() throws {
    let status = ClaudeUsageParser.parse(try fixture("claude-enterprise"), account: claudeAcme, now: now)
    let list = windows(status)
    #expect(list.map(\.id) == ["month"])
    #expect(list[0].span == .month)
    #expect(list[0].state == .active(remainingPercent: 70, resetsAt: date("2027-01-01T00:00:00Z")))
    #expect(list[0].spend == Spend(used: 150, limit: 500, currency: "USD"))
    #expect(status.category == .enterprise)
}

@Test func claudeDisabledExtraUsageIsIgnored() throws {
    let status = ClaudeUsageParser.parse(try fixture("claude-max"), account: claudeDefault, now: now)
    #expect(!windows(status).contains { $0.id == "month" })
    #expect(status.category == .subscription)
}

@Test func claudeErrorMentioningLoginNeedsLogin() {
    let line = #"{"type":"control_response","response":{"subtype":"error","request_id":"u1","error":"Not logged in. Please login"}}"#
    let status = ClaudeUsageParser.parse(Data(line.utf8), account: claudeAcme)
    #expect(status == .failed(.needsLogin(command: "CLAUDE_CONFIG_DIR=~/.claude-acme claude auth login")))
}

@Test func claudeGarbageIsUnexpectedFailure() {
    guard case .failed(.unexpected) = ClaudeUsageParser.parse(Data("nope".utf8), account: claudeDefault) else {
        Issue.record("expected unexpected failure"); return
    }
}

@Test func codexProliteHasWeekAndOneResetCredit() throws {
    let status = CodexRateLimitsParser.parse(try fixture("codex-prolite"), account: codexAcme)
    guard case .ok(let plan, let list, let credits) = status else { Issue.record("not ok"); return }
    #expect(plan == "prolite")
    #expect(list.map(\.id) == ["week"])
    #expect(list[0].state == .active(remainingPercent: 65, resetsAt: Date(timeIntervalSince1970: 1797990604)))
    #expect(credits.count == 1)
    #expect(credits[0].expiresAt == Date(timeIntervalSince1970: 1798264659))
    #expect(credits[0].grantedAt == Date(timeIntervalSince1970: 1795672659))
}

@Test func codexBusinessHasOnlyCreditMonth() throws {
    let status = CodexRateLimitsParser.parse(try fixture("codex-business"), account: codexAcme)
    let list = windows(status)
    #expect(list.map(\.id) == ["month"])
    #expect(list[0].state == .active(remainingPercent: 85, resetsAt: Date(timeIntervalSince1970: 1798761600)))
    #expect(list[0].spend == Spend(used: 1500, limit: 10000, currency: "credit"))
    #expect(status.category == .enterprise)
}

@Test func codexReloginErrorNamesTheLoginCommand() throws {
    #expect(CodexRateLimitsParser.parse(try fixture("codex-relogin"), account: codexAcme)
        == .failed(.needsLogin(command: "CODEX_HOME=~/.codex-acme codex login")))
    #expect(CodexRateLimitsParser.parse(try fixture("codex-relogin"), account: AccountID(kind: .codex, dir: nil))
        == .failed(.needsLogin(command: "codex login")))
}

@Test func codexExpiredTokenAsksForLoginInsteadOfShowingTheRawError() throws {
    #expect(CodexRateLimitsParser.parse(try fixture("codex-token-expired"), account: codexAcme)
        == .failed(.needsLogin(command: "CODEX_HOME=~/.codex-acme codex login")))
}

@Test func antigravityGroupsMapToNamedWindows() throws {
    let list = windows(AntigravityUsageParser.parse(try fixture("antigravity")))
    #expect(list.map(\.id) == ["gemini-week", "gemini-5h", "cgpt-week", "cgpt-5h"])
    #expect(list.map(\.group) == ["Gemini", "Gemini", "Claude and GPT", "Claude and GPT"])
    guard case .active(let remaining, let reset) = list[0].state else { Issue.record("not active"); return }
    #expect(remaining < 0.5)
    #expect(reset == date("2026-12-22T17:14:46Z"))
    #expect(list[0].hasQuotaLeft == false)
    #expect(list[1].state == .active(remainingPercent: 100, resetsAt: date("2026-12-19T17:45:34Z")))
    #expect(list[2].state == .unused)
    #expect(list[3].state == .unused)
}

@Test func antigravityDisabledAndEpochResetBuckets() {
    let json = """
    {"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[
      {"id":"gemini-weekly","window":"weekly","remaining_fraction":0,"reset_time":"2026-12-22T00:00:00Z"},
      {"id":"gemini-5h","window":"5h","remaining_fraction":1,"disabled":true},
      {"id":"3p-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}
    """
    let list = windows(AntigravityUsageParser.parse(Data(json.utf8)))
    #expect(list[1].state == .disabled(reason: "suspended by provider"))
    #expect(list[2].state == .unused)
}

private func planAfterChange(profile: String?) throws -> String? {
    let status = ClaudeUsageParser.parse(
        try fixture("claude-max"), account: claudeDefault, profile: profile.map { Data($0.utf8) }, now: now)
    guard case .ok(let plan, _, _) = status else { Issue.record("not ok"); return nil }
    return plan
}

@Test func claudePlanFollowsTheProfileAfterADowngradeWithoutSigningInAgain() throws {
    #expect(try planAfterChange(profile: #"{"oauthAccount":{"organizationType":"claude_pro"}}"#) == "pro")
}

@Test(arguments: [nil, "not json", "{}", #"{"oauthAccount":{}}"#, #"{"oauthAccount":{"organizationType":"console"}}"#])
func claudePlanFallsBackToTheUsageAnswer(profile: String?) throws {
    #expect(try planAfterChange(profile: profile) == "max")
}

@Test func claudeProfileIsBesideTheDefaultFolderAndInsideACustomOne() {
    let home = URL(fileURLWithPath: "/Users/me")
    #expect(ClaudeUsageParser.profileURL(for: claudeDefault, home: home).path == "/Users/me/.claude.json")
    #expect(ClaudeUsageParser.profileURL(for: claudeAcme, home: home).path == "/Users/me/.claude-acme/.claude.json")
}

@Test func claudeProfileUnderTheOldNameWins() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("left-profile-\(UUID().uuidString)")
    for account in [claudeDefault, claudeAcme] {
        let folder = home.appendingPathComponent(account.dir == nil ? ".claude" : ".claude-acme")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appendingPathComponent(".config.json")
        try Data("{}".utf8).write(to: old)
        #expect(ClaudeUsageParser.profileURL(for: account, home: home).path == old.path)
    }
}
