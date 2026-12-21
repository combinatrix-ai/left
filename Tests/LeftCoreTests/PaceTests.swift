import Foundation
import Testing
@testable import LeftCore

private let t0 = date("2027-02-10T12:00:00Z")
private let acme = AccountID(kind: .claude, dir: "~/.claude-acme")

private func week(_ remaining: Double, left: TimeInterval) -> QuotaWindow {
    QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: remaining, resetsAt: t0.addingTimeInterval(left)))
}

@Test func weekPaceIsPercentPerDayAndSurplusOverAnEvenPace() throws {
    // 53% left with 2d10h of 7d: 53 / 2.4167 = 21.9 per day; 34.5% of the time is left, so 18.5 points to spare.
    let pace = try #require(Pace(week(53, left: (2 * 24 + 10) * 3600), now: t0))
    #expect(abs(pace.perDay - 21.93) < 0.01)
    #expect(abs(pace.surplus - 18.48) < 0.01)
    #expect(pace.text == "22%/day +18" && !pace.isOverspending)
}

@Test func markerSitsWhereAnEvenPaceWouldLeaveTheBar() throws {
    // 46% left with 1.8d of 7d left: an even pace would leave 25.7%, so 20 points ahead.
    let pace = try #require(Pace(week(46, left: 1.8 * 86400), now: t0))
    #expect(abs(pace.evenRemaining - 1.8 / 7 * 100) < 0.0001)
    #expect(pace.surplusText == "+20")
    let reset = date("2027-03-01T00:00:00Z")
    let month = QuotaWindow(id: "month", span: .month, state: .active(remainingPercent: 50, resetsAt: reset))
    #expect(try #require(Pace(month, now: reset.addingTimeInterval(-14 * 86400))).evenRemaining == 50)
}

@Test func negativeSurplusMeansAheadOfPace() throws {
    // 10% left with 6d of 7d left: 85.7% of the time remains.
    let pace = try #require(Pace(week(10, left: 6 * 86400), now: t0))
    #expect(pace.surplusText == "−76" && pace.isOverspending)
}

@Test func monthLengthIsTheCalendarPeriodEndingAtReset() throws {
    // Reset on 2027-03-01: the period is the 28 days of February 2027, so 14 days left is exactly half.
    let reset = date("2027-03-01T00:00:00Z")
    let window = QuotaWindow(id: "month", span: .month, state: .active(remainingPercent: 50, resetsAt: reset))
    let pace = try #require(Pace(window, now: reset.addingTimeInterval(-14 * 86400)))
    #expect(abs(pace.surplus) < 0.0001)
    #expect(abs(pace.perDay - 50.0 / 14) < 0.0001)
}

@Test func noPaceForFiveHourUnusedDisabledNoResetOrPastReset() {
    let fiveHour = QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 53, resetsAt: t0.addingTimeInterval(1560)))
    let unused = QuotaWindow(id: "week", span: .week, state: .unused)
    let disabled = QuotaWindow(id: "week", span: .week, state: .disabled(reason: "paused"))
    let noReset = QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: 40, resetsAt: nil))
    for window in [fiveHour, unused, disabled, noReset, week(40, left: -60), week(40, left: 0)] {
        #expect(Pace(window, now: t0) == nil)
    }
}

@Test func hugePacePrintsAsCappedText() throws {
    let pace = try #require(Pace(week(50, left: 600), now: t0))
    #expect(pace.perDayText == ">999%/day")
}

@Test func jsonCarriesPaceOnlyWhenTheClockIsGiven() throws {
    let snapshot = Snapshot(checkedAt: t0, accounts: [AccountSnapshot(account: acme, fetchedAt: t0, status: .ok(plan: nil, windows: [
        week(53, left: (2 * 24 + 10) * 3600),
        QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 53, resetsAt: t0.addingTimeInterval(1560))),
    ], credits: []))])
    let plain = String(decoding: try LeftJSON.encoder().encode(snapshot), as: UTF8.self)
    #expect(!plain.contains("pace"))
    let encoder = LeftJSON.encoder()
    encoder.userInfo[LeftJSON.paceClock] = t0
    let withPace = String(decoding: try encoder.encode(snapshot), as: UTF8.self)
    #expect(withPace.components(separatedBy: "\"pace\"").count == 2)
    #expect(withPace.contains("\"perDay\":21.9"))
    #expect(try LeftJSON.decoder.decode(Snapshot.self, from: Data(withPace.utf8)) == snapshot)
}

@Test func paceTokenShowsTheFastestWindowOrAMissingMark() {
    let resolved = Config().resolve(discovered: [acme])
    let snapshot = Snapshot(checkedAt: t0, accounts: [AccountSnapshot(account: acme, fetchedAt: t0, status: .ok(plan: nil, windows: [
        week(53, left: (2 * 24 + 10) * 3600),
        QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 53, resetsAt: t0.addingTimeInterval(1560))),
    ], credits: []))])
    let display = DisplayConfig()
    let views = Report.views(snapshot: snapshot, accounts: resolved, now: t0)
    #expect(Template.render("{pace}", views: views, groupPick: .best, now: t0) == "22")
    #expect(Template.render("{pace}", views: [], groupPick: .best, now: t0) == "–")
}

@Test func wasteIsYellowWhenBehindAndRedWhenTheSurplusIsAboutToBeLost() {
    func waste(_ remaining: Double, daysLeft: Double) -> Severity? {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let window = QuotaWindow(id: "week", span: .week, group: nil, state: .active(remainingPercent: remaining, resetsAt: reset))
        return Pace(window, now: reset.addingTimeInterval(-daysLeft * 86400))?.waste
    }
    #expect(waste(50, daysLeft: 3.5) == .ok)     // on pace
    #expect(waste(53, daysLeft: 3.5) == .ok)     // +3: within the margin
    #expect(waste(70, daysLeft: 3.5) == .warn)   // +20 with half the week ahead
    #expect(waste(40, daysLeft: 0.7) == .crit)   // +30 with a tenth of the week ahead
    #expect(waste(15, daysLeft: 0.7) == .warn)   // +5 so late is behind, but too little to call lost
    #expect(waste(4, daysLeft: 3.5) == .ok)      // running low wastes nothing
}
