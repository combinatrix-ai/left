import Foundation
import Testing
@testable import LeftCore

private let t0 = date("2026-12-19T12:00:00Z")
private let day: TimeInterval = 86400

private func active(_ id: String, _ span: WindowSpan, _ remaining: Double, in seconds: TimeInterval, group: String? = nil) -> QuotaWindow {
    QuotaWindow(id: id, span: span, group: group, state: .active(remainingPercent: remaining, resetsAt: t0.addingTimeInterval(seconds)))
}

private func views(_ windows: [(AccountID, [QuotaWindow])], _ config: Config = Config()) -> [AccountView] {
    let snapshot = Snapshot(checkedAt: t0, accounts: windows.map {
        AccountSnapshot(account: $0.0, fetchedAt: t0, status: .ok(plan: nil, windows: $0.1, credits: []))
    })
    return Report.views(snapshot: snapshot, accounts: config.resolve(discovered: windows.map(\.0)), now: t0)
}

private let claude = AccountID(kind: .claude, dir: nil)
private let codex = AccountID(kind: .codex, dir: nil)
private let agy = AccountID(kind: .antigravity, dir: nil)

@Test func summaryHeadlinesTheLongWindowAndKeepsFiveHourAsFootnote() {
    let view = views([(claude, [active("5h", .fiveHour, 92, in: 3600), active("week", .week, 75, in: 2 * day)])])[0]
    #expect(view.summaries.map(\.main.id) == ["week"] && view.summaries[0].short?.id == "5h")
    #expect(view.availability == .usable)
}

@Test func summaryPrefersMonthAndFallsBackToFiveHourAlone() {
    let enterprise = views([(claude, [active("month", .month, 61, in: 11 * day)])])[0].summaries
    #expect(enterprise.map(\.main.id) == ["month"] && enterprise[0].short == nil)
    let onlyShort = views([(codex, [active("5h", .fiveHour, 40, in: 3600)])])[0].summaries
    #expect(onlyShort.map(\.main.id) == ["5h"] && onlyShort[0].short == nil)
}

@Test func everyModelGroupGetsItsOwnSummary() {
    let view = views([(agy, [
        active("gemini-week", .week, 10, in: 3 * day, group: "Gemini"), active("gemini-5h", .fiveHour, 5, in: 3600, group: "Gemini"),
        active("cgpt-week", .week, 80, in: 4 * day, group: "Claude and GPT"), active("cgpt-5h", .fiveHour, 70, in: 3600, group: "Claude and GPT"),
    ])])[0]
    let byGroup = Dictionary(uniqueKeysWithValues: view.summaries.map { ($0.group, $0) })
    #expect(view.summaries.count == 2)
    #expect(byGroup["Gemini"]?.main.id == "gemini-week" && byGroup["Gemini"]?.short?.id == "gemini-5h")
    #expect(byGroup["Claude and GPT"]?.main.id == "cgpt-week" && byGroup["Claude and GPT"]?.short?.id == "cgpt-5h")
}

@Test func anAccountIsAsAvailableAsItsBestGroup() {
    let view = views([(agy, [
        active("gemini-week", .week, 0, in: 3 * day, group: "Gemini"),
        active("cgpt-week", .week, 80, in: 4 * day, group: "Claude and GPT"),
    ])])[0]
    #expect(Set(view.summaries.map(\.availability)) == [.exhausted, .usable])
    #expect(view.availability == .usable)
}

@Test func hidingTheFiveHourWindowDropsTheFootnote() {
    var config = Config()
    config.accounts = [AccountConfig(id: "claude", key: "C", hiddenWindows: ["5h"])]
    let view = views([(claude, [active("5h", .fiveHour, 92, in: 3600), active("week", .week, 75, in: 2 * day)])], config)[0]
    #expect(view.summaries.count == 1 && view.summaries[0].short == nil)
}

@Test func useNextPutsUsableAccountsBeforeBlockedAndSpentOnes() {
    let built = views([
        (agy, [active("week", .week, 0, in: 5 * day)]),
        (codex, [active("5h", .fiveHour, 0, in: 1800), active("week", .week, 50, in: day)]),
        (claude, [active("5h", .fiveHour, 92, in: 3600), active("week", .week, 75, in: 2 * day)]),
    ])
    #expect(Set(built.map(\.availability)) == [.usable, .waitingOnShort, .exhausted])
    #expect(Report.useNext(built, now: t0).map(\.account.id) == [claude, codex, agy])
}

@Test func anUnusedWindowCountsAsUsable() {
    let view = views([(codex, [QuotaWindow(id: "week", span: .week, state: .unused)])])[0]
    #expect(view.availability == .usable)
}

@Test func amongUsableAccountsTheOneAboutToLoseQuotaComesFirst() {
    let built = views([
        (claude, [active("week", .week, 30, in: 2 * day)]),          // on pace, resets first
        (codex, [active("week", .week, 80, in: 4 * day)]),           // +23: behind
        (agy, [active("week", .week, 45, in: 0.5 * day)]),           // +38 with half a day left: about to be lost
    ])
    #expect(built.map { $0.waste(now: t0) } == [.crit, .ok, .warn])  // sorted by reset: agy, claude, codex
    #expect(Report.useNext(built, now: t0).map(\.account.id) == [agy, codex, claude])
}
