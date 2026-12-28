import Foundation
import Testing
@testable import LeftCore

private let reset = date("2027-03-01T00:00:00Z")
private let acme = AccountID(kind: .claude, dir: "~/.claude-acme")

private func week(_ remaining: Double, resetsAt: Date = reset) -> QuotaWindow {
    QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: remaining, resetsAt: resetsAt))
}

private func sample(_ day: Double, used: Double, resetsAt: Date = reset, window: String = "week") -> HistoryEntry {
    .sample(HistoryRecord(t: reset.addingTimeInterval((day - 7) * 86400), window: window, remaining: 100 - used, resetsAt: resetsAt))
}

private let midweek = reset.addingTimeInterval(-3.5 * 86400)

@Test func weekGraphSpansSevenDaysAndHasTheEvenPaceDiagonal() throws {
    let graph = try #require(CycleGraph.make(window: week(70), history: [sample(0.5, used: 5), sample(3, used: 25)], now: midweek))
    #expect(graph.start == reset.addingTimeInterval(-7 * 86400) && graph.end == reset)
    #expect(graph.pace == [GraphPoint(t: graph.start, used: 0), GraphPoint(t: reset, used: 100)])
    #expect(graph.dayTicks.count == 8)
    #expect(graph.labelledTicks.count == 8)
    #expect(graph.fraction(of: midweek) == 0.5)
    #expect(graph.points.map(\.used) == [5, 25, 30])
    #expect(graph.latest == GraphPoint(t: midweek, used: 30))
}

@Test func monthGraphUsesTheRealMonthLengthAndLabelsEverySeventhDay() throws {
    let month = QuotaWindow(id: "month", span: .month, state: .active(remainingPercent: 50, resetsAt: reset))
    let graph = try #require(CycleGraph.make(window: month, history: [], now: reset.addingTimeInterval(-10 * 86400)))
    #expect(graph.end.timeIntervalSince(graph.start) == 28 * 86400)
    #expect(graph.dayTicks.count == 29)
    #expect(graph.labelledTicks.count == 5)
}

@Test func fiveHourAndResetlessWindowsHaveNoGraph() {
    let five = QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 50, resetsAt: reset))
    let unused = QuotaWindow(id: "week", span: .week, state: .unused)
    #expect(CycleGraph.make(window: five, history: [], now: midweek) == nil)
    #expect(CycleGraph.make(window: unused, history: [], now: midweek) == nil)
    #expect(CycleGraph.cycles(windows: [five, week(70), unused], history: [], now: midweek).map(\.windowID) == ["week"])
}

@Test func aResetInsideTheDataKeepsOnlyTheCurrentCycle() throws {
    let previousReset = reset.addingTimeInterval(-7 * 86400)
    let history = [
        sample(-2, used: 90, resetsAt: previousReset), sample(-0.01, used: 95, resetsAt: previousReset),
        sample(0.2, used: 2, resetsAt: reset.addingTimeInterval(120)), sample(1, used: 8),
        sample(2, used: 12, window: "gemini-week"),
    ]
    let graph = try #require(CycleGraph.make(window: week(70), history: history, now: midweek))
    #expect(graph.points.map(\.used) == [2, 8, 30])
}

@Test func anEarlyResetWithinTheSameWeekDropsReadingsOfTheOldCycle() throws {
    let history = [sample(1, used: 60, resetsAt: reset.addingTimeInterval(-86400)), sample(2, used: 3)]
    let graph = try #require(CycleGraph.make(window: week(97), history: history, now: midweek))
    #expect(graph.points.map(\.used) == [3, 3])
}

@Test func aGapIsNotJoinedByALine() throws {
    let history = [sample(0.5, used: 5), sample(0.55, used: 6), sample(2.5, used: 20)]
    let graph = try #require(CycleGraph.make(window: week(80), history: history, now: midweek))
    #expect(graph.segments.map { $0.map(\.used) } == [[5, 6], [20], [20]])
}

@Test func aFailedFetchBetweenTwoReadingsBreaksTheLine() throws {
    let failed = HistoryEntry.outcome(HistoryOutcome(t: reset.addingTimeInterval(-6.98 * 86400), status: .timedOut))
    let history = [sample(0.01, used: 5), failed, sample(0.03, used: 6)]
    let graph = try #require(CycleGraph.make(window: week(94), history: history, now: reset.addingTimeInterval(-6.97 * 86400)))
    #expect(graph.segments.count == 2)
}

@Test func theCurrentReadingJoinsTheLatestPointWhenFresh() throws {
    let history = [sample(3.49, used: 29)]
    let graph = try #require(CycleGraph.make(window: week(70), history: history, now: midweek))
    #expect(graph.segments.count == 1 && graph.points.count == 2)
    let justLogged = [HistoryEntry.sample(HistoryRecord(t: midweek, window: "week", remaining: 70, resetsAt: reset))]
    #expect(try #require(CycleGraph.make(window: week(70), history: justLogged, now: midweek)).points.count == 1)
}

@Test func asciiChartMarksMostUsedPerColumnAndLeavesUnloggedStretchesBlank() throws {
    let history = [sample(0.1, used: 0), sample(0.3, used: 20), sample(0.6, used: 40), sample(1.1, used: 100)]
    let graph = try #require(CycleGraph.make(window: week(60), history: history, now: reset.addingTimeInterval(-5.5 * 86400)))
    let line = graph.ascii(columns: graph.asciiColumns)
    #expect(graph.asciiColumns == 28)
    #expect(line.count == 28)
    #expect(line == "▁▂▄ █ ▄" + String(repeating: " ", count: 21))
}

@Test func graphReportListsOneLinePerWindowWithUsedPercentAndCycleDates() throws {
    let graph = try #require(CycleGraph.make(window: week(60), history: [sample(0.3, used: 20)], now: reset.addingTimeInterval(-5.5 * 86400)))
    let utc = try #require(TimeZone(identifier: "UTC"))
    let text = GraphReport(timeZone: utc).graph([("acme", graph)])
    let lines = text.split(separator: "\n")
    #expect(lines.count == 2)
    #expect(lines[0].hasPrefix("acme  week   ▂    ▄ "))
    #expect(lines[0].contains("40%") && lines[0].hasSuffix("2/22 → 3/1 00:00"))
    #expect(GraphReport().graph([]) == "no week or month windows to graph")
}

@Test func historyReportShowsReadingsAndFetchOutcomesNewestLast() {
    let utc = TimeZone(identifier: "UTC")!
    let entries: [HistoryEntry] = [
        .sample(HistoryRecord(t: reset, window: "week", remaining: 65, resetsAt: reset.addingTimeInterval(86400))),
        .outcome(HistoryOutcome(t: reset.addingTimeInterval(60), status: .needsLogin)),
        .plan(HistoryPlan(t: reset.addingTimeInterval(120), plan: "pro")),
    ]
    #expect(GraphReport(timeZone: utc).history(entries) == "  3/1 00:00  week  used 35%  resets 3/2 00:00\n  3/1 00:01  fetch needsLogin\n  3/1 00:02  plan pro")
    #expect(GraphReport(timeZone: utc).history([]) == "  no history yet")
}
