import Foundation
import Testing
@testable import LeftCore

private let t0 = date("2026-12-19T12:00:00Z")

private func active(_ id: String, _ remaining: Double, hours: Double?) -> QuotaWindow {
    QuotaWindow(id: id, span: .week, state: .active(remainingPercent: remaining, resetsAt: hours.map { t0.addingTimeInterval($0 * 3600) }))
}

private let soonLow = active("soon-low", 10, hours: 2)
private let laterHigh = active("later-high", 90, hours: 48)
private let mid = active("mid", 50, hours: 10)
private let exhausted = active("exhausted", 0, hours: 1)
private let unused = QuotaWindow(id: "unused", span: .fiveHour, state: .unused)
private let disabled = QuotaWindow(id: "disabled", span: .fiveHour, state: .disabled(reason: "x"))
private let all = [laterHigh, exhausted, unused, soonLow, disabled, mid]

private func order(_ rule: SortRule) -> [String] { rule.sorted(all, now: t0).map(\.id) }

@Test func customKeepsGivenOrder() {
    #expect(order(.custom) == ["later-high", "exhausted", "unused", "soon-low", "disabled", "mid"])
}

@Test func deadlineLeftPutsSoonestResetWithQuotaFirstAndExhaustedAfter() {
    #expect(order(.deadlineLeft) == ["soon-low", "mid", "later-high", "exhausted", "unused", "disabled"])
}

@Test func deadlineIgnoresRemainingAndPutsWindowsWithoutResetLast() {
    #expect(order(.deadline) == ["exhausted", "soon-low", "mid", "later-high", "unused", "disabled"])
}

@Test func useFastestPutsHighestPercentPerDayFirstAndFiveHourAndExhaustedLast() {
    // later-high 90% over 2d = 45/day, mid 50% over 10h = 120/day, soon-low 10% over 2h = 120/day
    let slow = active("slow", 60, hours: 6 * 24)
    let rule = SortRule.useFastest
    #expect(rule.sorted([slow, laterHigh, mid], now: t0).map(\.id) == ["mid", "later-high", "slow"])
    let fiveHourNearReset = QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 53, resetsAt: t0.addingTimeInterval(1560)))
    #expect(rule.sorted([fiveHourNearReset, exhausted, unused, disabled, slow], now: t0).map(\.id) == ["slow", "5h", "exhausted", "unused", "disabled"])
}

@Test func useFastestRanksAccountsByTheirBestNonFiveHourWindow() {
    let rule = SortRule.useFastest
    let fiveHourOnly = QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 90, resetsAt: t0.addingTimeInterval(600)))
    #expect(rule.bestRank(of: [mid], now: t0) < rule.bestRank(of: [laterHigh], now: t0))
    #expect(rule.bestRank(of: [laterHigh], now: t0) < rule.bestRank(of: [fiveHourOnly], now: t0))
    #expect(rule.bestRank(of: [fiveHourOnly], now: t0) == rule.bestRank(of: [exhausted], now: t0))
}

@Test func leastAndMostOrderByRemaining() {
    #expect(order(.least) == ["exhausted", "soon-low", "mid", "later-high", "unused", "disabled"])
    #expect(order(.most) == ["unused", "later-high", "mid", "soon-low", "exhausted", "disabled"])
}

@Test func accountsRankByBestWindowAndEmptyAccountsGoLast() {
    let rule = SortRule.deadlineLeft
    #expect(rule.bestRank(of: [laterHigh, soonLow], now: t0) < rule.bestRank(of: [laterHigh], now: t0))
    #expect(rule.bestRank(of: [exhausted], now: t0) < rule.bestRank(of: [], now: t0))
    #expect(rule.bestRank(of: [laterHigh], now: t0) < rule.bestRank(of: [exhausted], now: t0))
}
