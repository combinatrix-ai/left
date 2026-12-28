import Foundation
import Testing
@testable import LeftCore

private let t0 = date("2026-12-19T12:00:00Z")
private let a = AccountID(kind: .claude, dir: nil)
private let b = AccountID(kind: .codex, dir: "~/.codex-acme")

private func tempPaths() -> LeftPaths {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("left-store-\(UUID().uuidString)")
    return LeftPaths(config: root.appendingPathComponent("config.json"), cache: root.appendingPathComponent("cache/usage.json"),
                     historyDirectory: root.appendingPathComponent("history"))
}

private func week(_ remaining: Double) -> QuotaWindow {
    QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: remaining, resetsAt: t0.addingTimeInterval(86400)))
}

private final class CountingFetcher: AccountFetcher, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var calls: Int { lock.withLock { count } }
    var remaining = 50.0
    func fetch(_ account: AccountID) async -> AccountStatus {
        lock.withLock { count += 1 }
        if account == b { return .failed(.needsLogin(command: "codex login")) }
        if account.kind == .antigravity { try? await Task.sleep(for: .seconds(30)) }
        return .ok(plan: nil, windows: [week(remaining)], credits: [])
    }
}

@Test func freshCacheIsReusedUnlessRefreshIsForced() async {
    let paths = tempPaths()
    let fetcher = CountingFetcher()
    _ = await Refresher.snapshot(accounts: [a, b], fetcher: fetcher, paths: paths, forceRefresh: false, now: t0)
    #expect(fetcher.calls == 2)
    _ = await Refresher.snapshot(accounts: [a, b], fetcher: fetcher, paths: paths, forceRefresh: false, now: t0.addingTimeInterval(59))
    #expect(fetcher.calls == 2)
    _ = await Refresher.snapshot(accounts: [a, b], fetcher: fetcher, paths: paths, forceRefresh: true, now: t0.addingTimeInterval(59))
    #expect(fetcher.calls == 4)
    _ = await Refresher.snapshot(accounts: [a, b], fetcher: fetcher, paths: paths, forceRefresh: false, now: t0.addingTimeInterval(200))
    #expect(fetcher.calls == 6)
}

@Test func cacheOnlyCountsWhenItCoversEveryRequestedAccount() async {
    let paths = tempPaths()
    let fetcher = CountingFetcher()
    _ = await Refresher.snapshot(accounts: [a], fetcher: fetcher, paths: paths, forceRefresh: false, now: t0)
    let both = await Refresher.snapshot(accounts: [a, b], fetcher: fetcher, paths: paths, forceRefresh: false, now: t0)
    #expect(both.accounts.map(\.account) == [a, b])
    #expect(fetcher.calls == 3)
}

@Test func oneFailingOrSlowAccountDoesNotFailTheOthers() async {
    let slow = AccountID(kind: .antigravity, dir: nil)
    let snapshot = await Refresher.snapshot(
        accounts: [a, b, slow], fetcher: CountingFetcher(), paths: tempPaths(), forceRefresh: true, perAccountTimeout: 0.2, now: t0)
    #expect(snapshot.accounts[0].status.category == .subscription)
    #expect(snapshot.accounts[1].status == .failed(.needsLogin(command: "codex login")))
    #expect(snapshot.accounts[2].status == .failed(.timedOut))
}

@Test func snapshotSurvivesTheCacheRoundTrip() async throws {
    let paths = tempPaths()
    let snapshot = Snapshot(checkedAt: t0, accounts: [
        AccountSnapshot(account: a, fetchedAt: t0, status: .ok(
            plan: "max", windows: [week(40), QuotaWindow(id: "month", span: .month, state: .unused, spend: Spend(used: 1.5, limit: 10, currency: "USD"))],
            credits: [ResetCredit(id: "r", title: "Full reset", grantedAt: nil, expiresAt: t0)])),
        AccountSnapshot(account: b, fetchedAt: t0, status: .failed(.timedOut)),
    ])
    let cache = SnapshotCache(url: paths.cache)
    try cache.save(snapshot)
    #expect(cache.load() == snapshot)
}

private func ok(_ windows: [QuotaWindow]) -> AccountStatus { .ok(plan: nil, windows: windows, credits: []) }

@Test func historyLogsChangesAndRepeatsEveryFifteenMinutes() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    try store.record(a, status: ok([week(60)]), at: t0)
    try store.record(a, status: ok([week(60)]), at: t0.addingTimeInterval(840))
    #expect(store.load(a).count == 1)
    try store.record(a, status: ok([week(59)]), at: t0.addingTimeInterval(900))
    try store.record(a, status: ok([week(59)]), at: t0.addingTimeInterval(1700))
    try store.record(a, status: ok([week(59)]), at: t0.addingTimeInterval(1800))
    #expect(store.load(a).map(\.remaining) == [60, 59, 59])
    #expect(store.load(a)[0] == HistoryRecord(t: t0, window: "week", remaining: 60, resetsAt: t0.addingTimeInterval(86400)))
}

@Test func historyLogsEachWindowOnItsOwnClock() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    let five = QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 90, resetsAt: t0.addingTimeInterval(3600)))
    try store.record(a, status: ok([week(60), five]), at: t0)
    let later = QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 80, resetsAt: t0.addingTimeInterval(3600)))
    try store.record(a, status: ok([week(60), later]), at: t0.addingTimeInterval(60))
    #expect(store.load(a).map { "\($0.window):\($0.remaining)" } == ["week:60.0", "5h:90.0", "5h:80.0"])
}

@Test func historyLogsFetchOutcomesWhenTheyChangeOrEveryFifteenMinutes() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    try store.record(a, status: ok([week(60)]), at: t0)
    try store.record(a, status: .failed(.timedOut), at: t0.addingTimeInterval(300))
    try store.record(a, status: .failed(.timedOut), at: t0.addingTimeInterval(600))
    try store.record(a, status: .failed(.needsLogin(command: "claude")), at: t0.addingTimeInterval(700))
    try store.record(a, status: .failed(.needsLogin(command: "claude")), at: t0.addingTimeInterval(1600))
    #expect(store.outcomes(a).map(\.status) == [.ok, .timedOut, .needsLogin, .needsLogin])
    #expect(store.load(a).count == 1)
}

@Test func historyStillLoadsFilesWrittenBeforeOutcomesExisted() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
    let old = #"{"remaining":65,"resetsAt":"2026-12-23T01:50:04Z","t":"2026-12-19T12:55:03Z","window":"week"}"#
    try Data(old.utf8).write(to: store.url(for: a))
    #expect(store.load(a).map(\.remaining) == [65])
    try store.record(a, status: ok([week(60)]), at: date("2026-12-19T13:30:00Z"))
    #expect(store.load(a).map(\.remaining) == [65, 60])
    #expect(store.entries(a).count == 3)
}

@Test func historyPrunesLinesOlderThanNinetyDaysOnWrite() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    try store.record(a, status: ok([week(80)]), at: t0)
    try store.record(a, status: ok([week(70)]), at: t0.addingTimeInterval(91 * 86400))
    #expect(store.load(a).map(\.remaining) == [70])
    #expect(store.outcomes(a).count == 1)
}

@Test func readingsFromTheOldFileNameCarryOver() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
    #expect(store.oldURL(for: a).lastPathComponent == "claude.jsonl")
    #expect(store.oldURL(for: b).lastPathComponent == "codex___.codex-acme.jsonl")
    for account in [a, b] {
        try Data((#"{"remaining":65,"t":"2026-12-19T11:00:00Z","window":"week"}"# + "\n").utf8).write(to: store.oldURL(for: account))
        #expect(store.load(account).map(\.remaining) == [65])
        try store.record(account, status: ok([week(60)]), at: t0)
        try store.record(account, status: ok([week(50)]), at: t0.addingTimeInterval(60))
        #expect(store.load(account).map(\.remaining) == [65, 60, 50])
        #expect(!FileManager.default.fileExists(atPath: store.oldURL(for: account).path))
    }
}

@Test func freshFetchLogsEveryAccountAndOnlyOkAccountsGetReadings() async {
    let paths = tempPaths()
    _ = await Refresher.snapshot(accounts: [a, b], fetcher: CountingFetcher(), paths: paths, forceRefresh: true, now: t0)
    let store = HistoryStore(directory: paths.historyDirectory)
    #expect(store.load(a).count == 1)
    #expect(store.load(b).isEmpty)
    #expect(store.outcomes(a).map(\.status) == [.ok])
    #expect(store.outcomes(b).map(\.status) == [.needsLogin])
}

@Test func jsonShapeIsFlatAndReadable() throws {
    let reset = date("2026-12-22T09:00:00Z")
    let snapshot = Snapshot(checkedAt: reset, accounts: [
        AccountSnapshot(account: AccountID(kind: .claude, dir: nil), fetchedAt: reset, status: .ok(
            plan: "max",
            windows: [QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: 63, resetsAt: reset)),
                      QuotaWindow(id: "5h", span: .fiveHour, state: .unused)],
            credits: [])),
        AccountSnapshot(account: AccountID(kind: .codex, dir: "~/.codex-acme"), fetchedAt: reset,
                        status: .failed(.needsLogin(command: "CODEX_HOME=~/.codex-acme codex login"))),
    ])
    let json = String(decoding: try LeftJSON.encoder().encode(snapshot), as: UTF8.self)
    #expect(json.contains(#"{"id":"week","remainingPercent":63,"resetsAt":"2026-12-22T09:00:00Z","span":"week","state":"active"}"#))
    #expect(json.contains(#""id":"5h","span":"5h","state":"unused""#))
    #expect(json.contains(#""plan":"max""#) && json.contains(#""status":"ok""#))
    #expect(json.contains(#""failure":{"command":"CODEX_HOME=~/.codex-acme codex login","kind":"needsLogin"}"#))
    #expect(try LeftJSON.decoder.decode(Snapshot.self, from: Data(json.utf8)) == snapshot)
}

private func on(_ plan: String?) -> AccountStatus { .ok(plan: plan, windows: [week(60)], credits: []) }

@Test func historyLogsThePlanOnceAndAgainOnlyWhenItChanges() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    try store.record(a, status: on("max"), at: t0)
    try store.record(a, status: on("max"), at: t0.addingTimeInterval(3600))
    try store.record(a, status: .failed(.timedOut), at: t0.addingTimeInterval(7200))
    try store.record(a, status: on(nil), at: t0.addingTimeInterval(10800))
    try store.record(a, status: on("pro"), at: t0.addingTimeInterval(14400))
    #expect(store.plans(a) == [HistoryPlan(t: t0, plan: "max"), HistoryPlan(t: t0.addingTimeInterval(14400), plan: "pro")])
}

@Test func planChangesOutliveTheReadingsAndARewriteThatDoesNotKnowThem() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    let later = t0.addingTimeInterval(100 * 86400)
    try store.record(a, status: on("max"), at: t0)
    try store.record(a, status: on("pro"), at: later)
    #expect(store.load(a).map(\.t) == [later])
    try Data().write(to: store.url(for: a))
    #expect(store.plans(a) == [HistoryPlan(t: t0, plan: "max"), HistoryPlan(t: later, plan: "pro")])
}

@Test func planChangesLoggedOutOfOrderByTwoProcessesCountOnce() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    for (plan, second) in [("max", 0.0), ("pro", 60), ("max", 30), ("pro", 90)] {
        try store.record(a, status: on(plan), at: t0.addingTimeInterval(second))
    }
    #expect(store.plans(a) == [HistoryPlan(t: t0, plan: "max"), HistoryPlan(t: t0.addingTimeInterval(60), plan: "pro")])
}

@Test func simultaneousWritersLoseNoLines() async throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    await withTaskGroup(of: Void.self) { group in
        for index in 0..<200 {
            group.addTask { try? store.record(a, status: on("plan\(index)"), at: t0.addingTimeInterval(Double(index))) }
        }
    }
    #expect(Set(store.plans(a).map(\.plan)).count == 200)
}

@Test func anUnwritablePlanLogKeepsItsLinesAndTheReadings() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    try store.record(a, status: on("max"), at: t0)
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: store.plansURL(for: a).path)
    #expect(throws: (any Error).self) { try store.record(a, status: on("pro"), at: t0.addingTimeInterval(3600)) }
    #expect(store.plans(a).map(\.plan) == ["max"])
    #expect(store.load(a).count == 2)
}

@Test func accountsInNonASCIIFoldersKeepSeparateLogs() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    let work = AccountID(kind: .claude, dir: "~/.claude-仕事")
    let home = AccountID(kind: .claude, dir: "~/.claude-個人")
    try store.record(work, status: on("max"), at: t0)
    try store.record(home, status: on("pro"), at: t0)
    try store.record(work, status: on("pro"), at: t0.addingTimeInterval(86400))
    #expect(store.plans(work).map(\.plan) == ["max", "pro"])
    #expect(store.plans(home).map(\.plan) == ["pro"])
    #expect(store.load(work).count == 2)
    #expect(store.load(home).count == 1)
}

@Test func oneFolderSpelledInEitherUnicodeFormHasOnePlanLog() {
    let store = HistoryStore(directory: URL(fileURLWithPath: "/h"))
    let composed = "~/.claude-ガイド".precomposedStringWithCanonicalMapping
    let decomposed = composed.decomposedStringWithCanonicalMapping
    #expect(store.plansURL(for: AccountID(kind: .claude, dir: composed)).path == store.plansURL(for: AccountID(kind: .claude, dir: decomposed)).path)
}

@Test func planLogNamesStayShortAndDifferInMoreThanCase() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    let long = AccountID(kind: .claude, dir: "~/.claude-" + String(repeating: "長", count: 80))
    try store.record(long, status: on("pro"), at: t0)
    #expect(store.plans(long).map(\.plan) == ["pro"])
    let names = ["~/.claude-Team", "~/.claude-team"].map { store.plansURL(for: AccountID(kind: .claude, dir: $0)).lastPathComponent.lowercased() }
    #expect(names[0] != names[1])
}

@Test func historyEntriesShowPlansInTimeOrder() throws {
    let store = HistoryStore(directory: tempPaths().historyDirectory)
    try store.record(a, status: on("max"), at: t0)
    try store.record(a, status: on("pro"), at: t0.addingTimeInterval(3600))
    let order = store.entries(a).map { if case .plan(let plan) = $0 { plan.plan } else { "-" } }
    #expect(order.filter { $0 != "-" } == ["max", "pro"])
    #expect(store.entries(a).map(\.t) == store.entries(a).map(\.t).sorted())
}
