import Foundation
import Testing
@testable import LeftCore

private let t0 = date("2026-12-19T12:00:00Z")
private let acme = AccountID(kind: .claude, dir: "~/.claude-acme")
private let codex = AccountID(kind: .codex, dir: nil)
private let enterprise = AccountID(kind: .claude, dir: "~/.claude-enterprise-acme")
private let hour: TimeInterval = 3600

private func active(_ id: String, _ span: WindowSpan, _ remaining: Double, resets: TimeInterval = 48 * hour) -> QuotaWindow {
    QuotaWindow(id: id, span: span, state: .active(remainingPercent: remaining, resetsAt: t0.addingTimeInterval(resets)))
}

private func snapshot(
    at checkedAt: Date = t0, _ id: AccountID = acme, windows: [QuotaWindow] = [], credits: [ResetCredit] = [],
    status: AccountStatus? = nil
) -> Snapshot {
    Snapshot(checkedAt: checkedAt, accounts: [
        AccountSnapshot(account: id, fetchedAt: checkedAt, status: status ?? .ok(plan: nil, windows: windows, credits: credits))
    ])
}

private func settings(_ edit: (inout NotificationConfig) -> Void = { _ in }, hiding: [String] = []) -> NotificationSettings {
    var config = Config()
    edit(&config.notifications)
    config.accounts = [AccountConfig(id: acme.description, key: "A", hiddenWindows: hiding)]
    return config.notificationSettings(resolved: config.resolve(discovered: [acme, codex, enterprise]))
}

/// Runs snapshots through the engine in order, returning the events of each step.
private func run(_ steps: [(Snapshot, Date)], settings: NotificationSettings = settings()) -> [[LeftEvent]] {
    var ledger = NotificationLedger()
    var previous: Snapshot?
    return steps.map { snap, now in
        let (events, next) = NotificationEngine.evaluate(previous: previous, current: snap, ledger: ledger, settings: settings, now: now)
        ledger = next
        previous = snap
        return events
    }
}

private func week(_ remaining: Double, resets: TimeInterval = 48 * hour, at checkedAt: Date = t0) -> Snapshot {
    snapshot(at: checkedAt, windows: [active("week", .week, remaining, resets: resets)])
}

@Test func firstEvaluationRecordsTheBaselineSilently() {
    let events = run([(week(10), t0), (week(10), t0.addingTimeInterval(300))])
    #expect(events == [[], []])
}

@Test func lowFiresOncePerLevelPerCycle() {
    let later = t0.addingTimeInterval(300)
    let events = run([(week(50), t0), (week(18), later), (week(17), later), (week(4), later), (week(3), later)])
    #expect(events[0].isEmpty)
    #expect(events[1] == [.low(account: acme, window: "week", level: .warn, remaining: 18, resetsAt: t0.addingTimeInterval(48 * hour))])
    #expect(events[2].isEmpty)
    #expect(events[3] == [.low(account: acme, window: "week", level: .crit, remaining: 4, resetsAt: t0.addingTimeInterval(48 * hour))])
    #expect(events[4].isEmpty)
}

@Test func exhaustedReplacesLowAndIsOncePerCycle() {
    let later = t0.addingTimeInterval(300)
    let events = run([(week(50), t0), (week(0.2), later), (week(0.1), later)])
    #expect(events[1] == [.exhausted(account: acme, window: "week", resetsAt: t0.addingTimeInterval(48 * hour))])
    #expect(events[2].isEmpty)
}

@Test func recoveredFiresOnceWhenAnAnnouncedWindowStartsANewCycle() {
    let later = t0.addingTimeInterval(300)
    let afterReset = t0.addingTimeInterval(49 * hour)
    let newWeek = week(100, resets: 48 * hour + 168 * hour, at: afterReset)
    let events = run([(week(50), t0), (week(0), later), (newWeek, afterReset), (newWeek, afterReset.addingTimeInterval(60))])
    #expect(events[2] == [.recovered(account: acme, window: "week")])
    #expect(events[3].isEmpty)
}

@Test func nothingToRecoverFromWhenNothingWasAnnounced() {
    let afterReset = t0.addingTimeInterval(49 * hour)
    let events = run([(week(50), t0), (week(100, resets: 216 * hour, at: afterReset), afterReset)], settings: settings { $0.reset = false })
    #expect(events[1].isEmpty)
}

@Test func resetTimeJitterWithinTheSameHalfHourIsNotANewCycle() {
    let later = t0.addingTimeInterval(300)
    let justBefore = 48 * hour + 1799   // rounds to hour 48
    let justAfter = 48 * hour + 1801    // rounds to hour 49, two seconds later
    let events = run([(week(50, resets: justBefore), t0), (week(18, resets: justBefore), later), (week(4, resets: justAfter), later), (week(4, resets: justBefore), later)])
    #expect(events[1].count == 1)
    #expect(events[2].count == 1 && events[3].isEmpty)   // crit once; the moving reset time is not a recovery
}

@Test func fiveHourWindowsStayQuietUnlessEnabled() {
    func fiveHour(_ remaining: Double) -> Snapshot { snapshot(windows: [active("5h", .fiveHour, remaining, resets: 3 * hour)]) }
    let later = t0.addingTimeInterval(300)
    #expect(run([(fiveHour(50), t0), (fiveHour(2), later)], settings: settings { $0.fiveHour = false })[1].isEmpty)
    #expect(run([(fiveHour(50), t0), (fiveHour(2), later)], settings: settings { $0.fiveHour = true })[1].count == 1)
}

@Test func windowsSwitchedOffAreNeverConsidered() {
    let later = t0.addingTimeInterval(300)
    let off = settings(hiding: ["week"])
    #expect(run([(week(50), t0), (week(2), later)], settings: off)[1].isEmpty)
}

@Test func disabledWindowsNeverNotify() {
    func disabled() -> Snapshot { snapshot(windows: [QuotaWindow(id: "5h", span: .fiveHour, state: .disabled(reason: "weekly exhausted"))]) }
    #expect(run([(disabled(), t0), (disabled(), t0.addingTimeInterval(60))], settings: settings { $0.fiveHour = true }) == [[], []])
}

@Test func enterpriseOnlyNotifiesAtCritByDefault() {
    func month(_ remaining: Double) -> Snapshot { snapshot(enterprise, windows: [active("month", .month, remaining, resets: 300 * hour)]) }
    let later = t0.addingTimeInterval(300)
    let events = run([(month(50), t0), (month(15), later), (month(4), later)])
    #expect(events[1].isEmpty)
    #expect(events[2].count == 1)
    let all = run([(month(50), t0), (month(15), later)], settings: settings { $0.enterpriseCritOnly = false })
    #expect(all[1].count == 1)
}

@Test func toggledOffEventsAreNotEmittedAndDoNotLeakWhenTurnedOnLater() {
    let later = t0.addingTimeInterval(300)
    let off = settings { $0.low = false }
    #expect(run([(week(50), t0), (week(10), later)], settings: off)[1].isEmpty)
    // Turning it on later does not replay a level that was already reached.
    var ledger = NotificationLedger()
    for (snap, now) in [(week(50), t0), (week(10), later)] {
        ledger = NotificationEngine.evaluate(previous: nil, current: snap, ledger: ledger, settings: off, now: now).1
    }
    #expect(NotificationEngine.evaluate(previous: nil, current: week(9), ledger: ledger, settings: settings(), now: later).0.isEmpty)
}

@Test func staleSnapshotsEmitNoQuotaEvents() {
    let stale = t0.addingTimeInterval(-45 * 60)
    let events = run([(week(50), t0.addingTimeInterval(-3600)), (week(2, at: stale), t0)])
    #expect(events[1].isEmpty)
}

@Test func creditArrivalIsSilentFirstThenFiresOncePerNewCredit() {
    let expiry = t0.addingTimeInterval(100 * hour)
    func credits(_ ids: String...) -> Snapshot {
        snapshot(codex, credits: ids.map { ResetCredit(id: $0, title: "Full reset", grantedAt: t0, expiresAt: expiry) })
    }
    let later = t0.addingTimeInterval(300)
    let events = run([(credits("a"), t0), (credits("a"), later), (credits("a", "b"), later), (credits("a", "b"), later)])
    #expect(events[0].isEmpty && events[1].isEmpty)
    #expect(events[2] == [.creditArrival(account: codex, title: "Full reset", expiresAt: expiry)])
    #expect(events[3].isEmpty)
}

@Test func creditExpiryFiresAtOneDayThenOneHourOnceEach() {
    let expiry = t0.addingTimeInterval(30 * hour)
    let snap = snapshot(codex, credits: [ResetCredit(id: "a", title: "Full reset", grantedAt: nil, expiresAt: expiry)])
    let steps: [(Snapshot, Date)] = [
        (snap, t0), (snap, t0.addingTimeInterval(5 * hour)), (snap, t0.addingTimeInterval(6 * hour + 60)),
        (snap, t0.addingTimeInterval(7 * hour)), (snap, t0.addingTimeInterval(29 * hour + 120)), (snap, t0.addingTimeInterval(29.5 * hour)),
        (snap, t0.addingTimeInterval(31 * hour)),
    ]
    let events = run(steps)
    #expect(events[0].isEmpty && events[1].isEmpty)
    #expect(events[2] == [.creditExpiry(account: codex, title: "Full reset", stage: .oneDay, expiresAt: expiry)])
    #expect(events[3].isEmpty)
    #expect(events[4] == [.creditExpiry(account: codex, title: "Full reset", stage: .oneHour, expiresAt: expiry)])
    #expect(events[5].isEmpty && events[6].isEmpty)
}

@Test func bothExpiryStagesDueAtOnceSaySoOnce() {
    let expiry = t0.addingTimeInterval(40 * 60 + 30 * hour)
    let snap = snapshot(codex, credits: [ResetCredit(id: "a", title: "Full reset", grantedAt: nil, expiresAt: expiry)])
    let events = run([(snap, t0), (snap, t0.addingTimeInterval(30 * hour)), (snap, t0.addingTimeInterval(30 * hour + 60))])
    #expect(events[1].count == 1)
    #expect(events[2].isEmpty)
}

@Test func needsLoginNeedsTwoConsecutiveFailuresAndFiresOnceUntilRecovered() {
    func failed(_ minute: Double) -> Snapshot {
        snapshot(at: t0.addingTimeInterval(minute * 60), status: .failed(.needsLogin(command: "CLAUDE_CONFIG_DIR=~/.claude-acme claude")))
    }
    let timedOut = snapshot(at: t0.addingTimeInterval(7 * 60), status: .failed(.timedOut))
    let events = run([
        (failed(0), t0), (failed(5), t0.addingTimeInterval(300)), (failed(10), t0.addingTimeInterval(600)),
        (week(50, at: t0.addingTimeInterval(900)), t0.addingTimeInterval(900)),
        (failed(20), t0.addingTimeInterval(1200)), (timedOut, t0.addingTimeInterval(1260)), (failed(25), t0.addingTimeInterval(1500)),
    ])
    let login = LeftEvent.needsLogin(account: acme, command: "CLAUDE_CONFIG_DIR=~/.claude-acme claude")
    #expect(events[0].isEmpty)
    #expect(events[1] == [login])
    #expect(events[2].isEmpty && events[3].isEmpty)
    #expect(events[4].isEmpty)           // streak restarted after the recovery
    #expect(events[5].isEmpty)           // a timeout neither counts nor resets
    #expect(events[6] == [login])
}

@Test func reevaluatingTheSameSnapshotDoesNotCountAFailureTwice() {
    let failed = snapshot(status: .failed(.needsLogin(command: "x")))
    let settings = settings()
    let first = NotificationEngine.evaluate(previous: nil, current: failed, ledger: NotificationLedger(), settings: settings, now: t0)
    let again = NotificationEngine.evaluate(previous: failed, current: failed, ledger: first.1, settings: settings, now: t0.addingTimeInterval(60))
    #expect(first.0.isEmpty && again.0.isEmpty)
}

@Test func nextTimedEventsListsAnnouncedWindowResetsAndPendingCreditStages() {
    let expiry = t0.addingTimeInterval(30 * hour)
    let snap = Snapshot(checkedAt: t0, accounts: [
        AccountSnapshot(account: acme, fetchedAt: t0, status: .ok(plan: nil, windows: [
            active("week", .week, 50, resets: 20 * hour), active("5h", .fiveHour, 50, resets: 2 * hour),
        ], credits: [])),
        AccountSnapshot(account: codex, fetchedAt: t0, status: .ok(plan: nil, windows: [], credits: [
            ResetCredit(id: "a", title: "Full reset", grantedAt: nil, expiresAt: expiry),
        ])),
    ])
    let engineSettings = settings()
    var ledger = NotificationEngine.evaluate(previous: nil, current: snap, ledger: NotificationLedger(), settings: engineSettings, now: t0).1
    let quiet = NotificationEngine.nextTimedEvents(snapshot: snap, ledger: ledger, now: t0)
    #expect(quiet == [t0.addingTimeInterval(6 * hour), t0.addingTimeInterval(29 * hour)])   // week not announced yet

    let drained = week(0, resets: 20 * hour, at: t0.addingTimeInterval(300))
    ledger = NotificationEngine.evaluate(previous: snap, current: drained, ledger: ledger, settings: engineSettings, now: t0.addingTimeInterval(300)).1
    #expect(NotificationEngine.nextTimedEvents(snapshot: drained, ledger: ledger, now: t0) == [t0.addingTimeInterval(20 * hour)])
}

@Test func summaryCoalescesSeveralEventsIntoOneNotification() {
    let one = NotificationEngine.summary([.recovered(account: acme, window: "week")])
    #expect(one.title == "Quota is back" && one.body.contains("claude · acme"))
    let events: [LeftEvent] = (0..<7).map { _ in .needsLogin(account: acme, command: "claude") }
    let many = NotificationEngine.summary(events)
    #expect(many.title == "left: 7 updates")
    #expect(many.body.split(separator: "\n").count == 6 && many.body.hasSuffix("+2 more"))
}

@Test func ledgerPersistsAsJSON() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("left-ledger-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = NotificationLedgerStore(url: dir.appendingPathComponent("notifications.json"))
    #expect(store.load() == NotificationLedger())
    let ledger = NotificationEngine.evaluate(previous: nil, current: week(10), ledger: NotificationLedger(), settings: settings(), now: t0).1
    try store.save(ledger)
    #expect(store.load() == ledger)
    #expect(LeftPaths.standard(home: dir).notifications.path.hasSuffix("Library/Application Support/left/notifications.json"))
}

@Test func summaryUsesCustomNames() {
    let result = NotificationEngine.summary([.recovered(account: acme, window: "week")], names: [acme: "Acme main"])
    #expect(result.body.hasPrefix("Acme main week"))
}

@Test func everyPassedResetNotifiesOnceUnlessItAlreadySaidRecovered() {
    let reset = t0.addingTimeInterval(49 * hour)
    let steps = [(week(60, resets: 48 * hour), t0), (week(60, resets: 48 * hour, at: t0.addingTimeInterval(hour)), t0.addingTimeInterval(hour)),
                 (week(100, resets: 48 * hour + 7 * 24 * hour, at: reset), reset)]
    #expect(run(steps).last == [.reset(account: acme, window: "week")])
    #expect(run(steps, settings: settings { $0.reset = false }).last == [])
}

@Test func anUnusedWindowStartingACycleIsNotAReset() {
    let unused = snapshot(windows: [QuotaWindow(id: "5h", span: .fiveHour, state: .unused)])
    let later = t0.addingTimeInterval(600)
    let started = snapshot(at: later, windows: [active("5h", .fiveHour, 95, resets: 5 * hour)])
    #expect(run([(unused, t0), (unused, t0.addingTimeInterval(300)), (started, later)]).last == [])
}

@Test func aUsedUpWindowSaysRecoveredNotBothRecoveredAndReset() {
    let reset = t0.addingTimeInterval(49 * hour)
    let steps = [(week(50), t0), (week(0, at: t0.addingTimeInterval(hour)), t0.addingTimeInterval(hour)),
                 (week(100, resets: 48 * hour + 7 * 24 * hour, at: reset), reset)]
    #expect(run(steps).last == [.recovered(account: acme, window: "week")])
}
