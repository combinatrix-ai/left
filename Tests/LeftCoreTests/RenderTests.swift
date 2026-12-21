import Foundation
import Testing
@testable import LeftCore

private let t0 = date("2026-12-19T12:00:00Z")
private let claude = AccountID(kind: .claude, dir: nil)
private let codex = AccountID(kind: .codex, dir: "~/.codex-acme")
private let agy = AccountID(kind: .antigravity, dir: nil)
private let utc = TimeZone(identifier: "UTC")!

private func snapshot(codexStatus: AccountStatus? = nil) -> Snapshot {
    let credit = ResetCredit(id: "c", title: "Full reset", grantedAt: nil, expiresAt: date("2026-12-26T14:57:00Z"))
    return Snapshot(checkedAt: t0, accounts: [
        AccountSnapshot(account: claude, fetchedAt: t0, status: .ok(plan: "max", windows: [
            QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: 63, resetsAt: t0.addingTimeInterval(2 * 86400 + 17 * 3600))),
        ], credits: [])),
        AccountSnapshot(account: codex, fetchedAt: t0, status: codexStatus ?? .ok(plan: "business", windows: [
            QuotaWindow(id: "month", span: .month, state: .active(remainingPercent: 85, resetsAt: date("2027-01-01T00:00:00Z")),
                        spend: Spend(used: Decimal(string: "1500.123456")!, limit: 10000, currency: "credit")),
        ], credits: [credit])),
        AccountSnapshot(account: agy, fetchedAt: t0, status: .ok(plan: nil, windows: [
            QuotaWindow(id: "cgpt-week", span: .week, group: "Claude and GPT", state: .unused),
        ], credits: [])),
    ])
}

private func render(_ snapshot: Snapshot, config: Config = Config(), color: Bool = false)
    -> (renderer: Renderer, views: [AccountView], title: [AccountView], resolved: [ResolvedAccount]) {
    let resolved = config.resolve(discovered: [claude, codex, agy])
    let views = Report.views(snapshot: snapshot, accounts: resolved, now: t0)
    return (Renderer(display: config.display, now: t0, color: color, timeZone: utc), views,
            Report.titleViews(views, accounts: resolved, display: config.display, now: t0), resolved)
}

@Test func oneLineShowsTitleAccountsWithRepresentativeWindow() {
    let r = render(snapshot())
    #expect(r.renderer.oneLine(r.title) == "claude 63% (week · 2d17h)   antigravity 100% (claude and gpt)")
}

@Test func oneLineColorsOnlyBelowWarnAndCrit() {
    var config = Config()
    config.accounts = [AccountConfig(id: "codex:~/.codex-acme", key: "F")]
    let healthy = render(snapshot(), config: config, color: true)
    #expect(!healthy.renderer.oneLine(healthy.title).contains("\u{1B}"))
    #expect(healthy.renderer.percent(19) == "\u{1B}[33m19%\u{1B}[0m")
    #expect(healthy.renderer.percent(4) == "\u{1B}[31m4%\u{1B}[0m")
    #expect(healthy.renderer.percent(50) == "50%")
    let plain = render(snapshot())
    #expect(plain.renderer.percent(4) == "4%")
}

@Test func verboseGroupsByCategoryAndShowsSpendResetAndCredit() {
    let r = render(snapshot())
    #expect(r.renderer.verbose(r.views) == """
    subscription
      claude [C] · max
        week         63%  resets 12/22 05:00 (2d17h)  23%/day +24
      antigravity [G]
        cgpt-week   100%  not started  [Claude and GPT]
    enterprise
      codex · acme [A] · business
        month        85%  resets 01/01 00:00 (12d12h)  7%/day +45  · 1500.12/10000 credit
        reset credit 1 · expires 12/26 14:57
    """)
}

@Test func failuresListTheFixCommandAndWinExitCodeTwo() {
    let failed = snapshot(codexStatus: .failed(.needsLogin(command: "CODEX_HOME=~/.codex-acme codex login")))
    let r = render(failed)
    #expect(r.renderer.verbose(r.views).hasSuffix("failed\n  codex · acme  needs login → CODEX_HOME=~/.codex-acme codex login"))
    #expect(Report.exitCode(views: r.views, titleViews: r.title, display: Config().display) == 2)
}

@Test func exitCodeOneWhenATitleAccountIsBelowWarn() {
    var low = snapshot()
    low = Snapshot(checkedAt: t0, accounts: [
        AccountSnapshot(account: claude, fetchedAt: t0, status: .ok(plan: nil, windows: [
            QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: 19, resetsAt: nil))], credits: [])),
    ] + low.accounts.dropFirst())
    let r = render(low)
    #expect(Report.exitCode(views: r.views, titleViews: r.title, display: Config().display) == 1)
    let fine = render(snapshot())
    #expect(Report.exitCode(views: fine.views, titleViews: fine.title, display: Config().display) == 0)
}

@Test func accountsTableListsKeyCategoryStatusAndDirectory() {
    let r = render(snapshot())
    #expect(r.renderer.accounts(r.resolved, snapshot: snapshot()) == """
    KEY  ACCOUNT       CATEGORY      STATUS  DIR
    C    claude        subscription  ok      (default)
    A    codex · acme  enterprise    ok      ~/.codex-acme
    G    antigravity   subscription  ok      (default)
    """)
}
