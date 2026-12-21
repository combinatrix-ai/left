import Foundation
import Testing
@testable import LeftCore

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

private let t0 = date("2026-12-21T09:00:00Z")
private let claude = AccountID(kind: .claude, dir: nil)

private func tempStore() -> AskStore {
    AskStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("left-asks-\(UUID().uuidString)"))
}

/// Answers every send with the next scripted result, and remembers what it was asked.
private final class FakeSender: AskSender, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [AskResult]
    private(set) var requests: [AskRequest] = []

    init(_ script: [AskResult]) { self.script = script }

    func send(_ request: AskRequest) async -> AskResult {
        lock.withLock {
            requests.append(request)
            return script.isEmpty ? AskResult(.done, reply: "ok") : script.removeFirst()
        }
    }
}

private func reading(at time: Date, _ windows: [QuotaWindow]) -> Snapshot {
    Snapshot(checkedAt: time, accounts: [AccountSnapshot(account: claude, fetchedAt: time, status: .ok(plan: nil, windows: windows, credits: []))])
}

private let idle = [QuotaWindow(id: "5h", span: .fiveHour, state: .unused),
                    QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: 40, resetsAt: t0.addingTimeInterval(3 * 86400)))]
private let started = [QuotaWindow(id: "5h", span: .fiveHour, state: .active(remainingPercent: 99, resetsAt: t0.addingTimeInterval(5 * 3600))),
                       QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: 40, resetsAt: t0.addingTimeInterval(3 * 86400)))]

private func config(_ send: AskPayload = .hi) -> AutoAskingConfig {
    var config = AutoAskingConfig()
    config.enabled = true
    config.rules = [AskRule(id: "r", when: .windowIdle, from: .allWithFiveHour, send: send)]
    return config
}

private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [AskEvent] = []
    var all: [AskEvent] { lock.withLock { seen } }
    func add(_ event: AskEvent) { lock.withLock { seen.append(event) } }
}

private func runner(_ store: AskStore, _ sender: FakeSender, _ events: Events = Events()) -> AskRunner {
    AskRunner(store: store, sender: sender, calendar: utc, onEvent: { events.add($0) })
}

private func check(_ runner: AskRunner, _ config: AutoAskingConfig, _ snapshot: Snapshot, at now: Date = t0) async {
    await runner.check(config: config, snapshot: snapshot, accounts: Config().resolve(discovered: [claude]), now: now)
}

@Test func aHiIsLoggedAndNotAnnounced() async {
    let store = tempStore()
    let events = Events()
    await check(runner(store, FakeSender([AskResult(.ok)]), events), config(), reading(at: t0, idle))
    #expect(store.log.entries().map(\.outcome) == [.ok])
    #expect(store.log.entries().first?.what == .startWindow)
    #expect(events.all.isEmpty)
}

@Test func aWindowThatStaysUnusedAfterAHiIsLoggedAndNotRetriedToday() async {
    let store = tempStore()
    let sender = FakeSender([AskResult(.ok)])
    let events = Events()
    let runner = runner(store, sender, events)
    await check(runner, config(), reading(at: t0, idle))
    await check(runner, config(), reading(at: t0.addingTimeInterval(600), idle), at: t0.addingTimeInterval(600))
    await check(runner, config(), reading(at: t0.addingTimeInterval(1200), idle), at: t0.addingTimeInterval(1200))
    #expect(sender.requests.count == 1)
    #expect(store.log.entries().map(\.outcome) == [.ok, .didntStart])
    #expect(events.all == [.windowDidntStart(account: claude)])
}

@Test func aWindowThatStartedRaisesNoComplaint() async {
    let store = tempStore()
    let events = Events()
    let runner = runner(store, FakeSender([AskResult(.ok)]), events)
    await check(runner, config(), reading(at: t0, idle))
    await check(runner, config(), reading(at: t0.addingTimeInterval(600), started), at: t0.addingTimeInterval(600))
    #expect(store.log.entries().map(\.outcome) == [.ok])
    #expect(events.all.isEmpty)
}

@Test func theSendCountSurvivesARestartOfTheRunner() async {
    let store = tempStore()
    let first = FakeSender([AskResult(.ok)])
    await check(runner(store, first), config(), reading(at: t0, idle))
    // A new runner (the app was restarted) must not send again: the hi is still awaiting its reading.
    let second = FakeSender([])
    await check(runner(store, second), config(), reading(at: t0.addingTimeInterval(1), idle), at: t0.addingTimeInterval(1))
    #expect(second.requests.isEmpty)
}

@Test func aOnceTaskLeavesTheQueueAndIsAnnounced() async throws {
    let store = tempStore()
    try store.queue.add(AskTask(prompt: "Review", directory: "/work"))
    let events = Events()
    await check(runner(store, FakeSender([AskResult(.done, reply: "All good")]), events), config(.nextTask(ifEmpty: .nothing)), reading(at: t0, idle))
    #expect(store.queue.list().isEmpty)
    #expect(store.log.entries().first?.reply == "All good")
    #expect(events.all == [.taskFinished(prompt: "Review", account: claude, outcome: .done)])
}

@Test func aRepeatingTaskGoesToTheBackAndCountsItsRuns() async throws {
    let store = tempStore()
    try store.queue.add(AskTask(prompt: "again", directory: "/work", repeats: true), now: t0)
    try store.queue.add(AskTask(prompt: "other", directory: "/work"), now: t0.addingTimeInterval(1))
    await check(runner(store, FakeSender([AskResult(.done)])), config(.nextTask(ifEmpty: .nothing)), reading(at: t0, idle))
    let queue = store.queue.list()
    #expect(queue.map(\.task.prompt) == ["other", "again"])
    #expect(queue.last?.task.runs == 1)
}

@Test func aRepeatingTaskThatFailsTwiceInARowStopsAndIsAnnounced() async throws {
    let store = tempStore()
    try store.queue.add(AskTask(prompt: "flaky", directory: "/work", repeats: true))
    let events = Events()
    let runner = runner(store, FakeSender([AskResult(.failed), AskResult(.stopped)]), events)
    var noon = t0
    for _ in 0..<2 {
        await check(runner, config(.nextTask(ifEmpty: .nothing)), reading(at: noon, idle), at: noon)
        noon.addTimeInterval(600)
    }
    #expect(store.queue.list().isEmpty)
    #expect(events.all.last == .repeatStopped(prompt: "flaky"))
}

@Test func aSuccessBetweenFailuresResetsTheRepeatCount() async throws {
    let store = tempStore()
    try store.queue.add(AskTask(prompt: "flaky", directory: "/work", repeats: true))
    let runner = runner(store, FakeSender([AskResult(.failed), AskResult(.done), AskResult(.failed)]))
    var now = t0
    for _ in 0..<3 {
        await check(runner, config(.nextTask(ifEmpty: .nothing)), reading(at: now, idle), at: now)
        now.addTimeInterval(600)
    }
    #expect(store.queue.list().first?.task.failures == 1)
}

@Test func aTaskRemovedWhileItRunsIsNotBroughtBack() async throws {
    let store = tempStore()
    try store.queue.add(AskTask(prompt: "gone", directory: "/work", repeats: true))
    final class Remover: AskSender, @unchecked Sendable {
        let store: AskStore
        init(_ store: AskStore) { self.store = store }
        func send(_ request: AskRequest) async -> AskResult {
            store.queue.clear()
            return AskResult(.done)
        }
    }
    let runner = AskRunner(store: store, sender: Remover(store), calendar: utc)
    await check(runner, config(.nextTask(ifEmpty: .nothing)), reading(at: t0, idle))
    #expect(store.queue.list().isEmpty)
}

@Test func queuePositionsFollowTheOrderTasksWereAdded() throws {
    let store = tempStore()
    #expect(try store.queue.add(AskTask(prompt: "a", directory: "/w"), now: t0) == 1)
    #expect(try store.queue.add(AskTask(prompt: "b", directory: "/w"), now: t0.addingTimeInterval(1)) == 2)
    store.queue.remove(store.queue.list()[0])
    #expect(store.queue.list().map(\.task.prompt) == ["b"])
}

@Test func theLogKeepsSevenDays() throws {
    let log = tempStore().log
    try log.append(AskLogEntry(t: t0.addingTimeInterval(-8 * 86400), account: "claude", what: .startWindow, outcome: .ok), now: t0.addingTimeInterval(-8 * 86400))
    try log.append(AskLogEntry(t: t0, account: "claude", what: .startWindow, outcome: .ok), now: t0)
    #expect(log.entries().count == 1)
}

// MARK: Config and commands

@Test func configsWithoutAutoAskingGetTheOffDefault() throws {
    let config = try JSONDecoder().decode(Config.self, from: Data("{\"accounts\":[]}".utf8))
    #expect(config.autoAsking == AutoAskingConfig())
}

@Test func autoAskingConfigRoundTripsAndDropsRulesItCannotRead() throws {
    var config = Config()
    config.autoAsking.enabled = true
    config.autoAsking.rules = [
        AskRule(when: .time(hour: 7, minute: 10, days: .weekdays), from: .account("codex"), send: .prompt("Summarize", directory: "~/repos/left")),
        AskRule(when: .wasting, from: .anyWithSpare, send: .nextTask(ifEmpty: .nothing)),
    ]
    let data = try JSONEncoder().encode(config)
    #expect(try JSONDecoder().decode(Config.self, from: data) == config)

    let text = #"{"autoAsking":{"enabled":true,"rules":[{"id":"x","enabled":true,"when":{"kind":"sometime"},"from":{"kind":"anyWithSpare"},"send":{"kind":"hi"}},{"id":"y","enabled":true,"when":{"kind":"windowIdle"},"from":{"kind":"anyWithSpare"},"send":{"kind":"hi"}}]}}"#
    let lenient = try JSONDecoder().decode(Config.self, from: Data(text.utf8))
    #expect(lenient.autoAsking.rules.map(\.id) == ["y"])
}

@Test func claudeIsCalledTheWayTheBriefSays() {
    let hi = AskCommandLine.make(AskRequest(account: claude, kind: .startWindow), home: URL(fileURLWithPath: "/h"))
    #expect(hi.arguments == ["-p", "hi", "--model", "haiku", "--no-session-persistence", "--tools", "", "--setting-sources", "",
                             "--strict-mcp-config", "--disable-slash-commands", "--system-prompt", "Reply with OK.", "--output-format", "json"])
    let acme = AccountID(kind: .claude, dir: "~/.claude-acme")
    let task = AskCommandLine.make(AskRequest(account: acme, kind: .prompt("Fix it", directory: "/w")), home: URL(fileURLWithPath: "/h"))
    #expect(task.arguments == ["-p", "Fix it", "--permission-mode", "auto", "--output-format", "json"])
    #expect(task.environment["CLAUDE_CONFIG_DIR"] == .some("/h/.claude-acme"))
}

@Test func aClaudeResultIsReadAsDoneFailedOrStopped() {
    func result(_ json: String, status: Int32 = 0, kind: AskKind = .prompt("p", directory: "/w")) -> AskResult {
        AskReply.interpret(AskRequest(account: claude, kind: kind), status: status, output: Data(json.utf8))
    }
    #expect(result(#"{"type":"result","is_error":false,"result":"Fixed.","permission_denials":[]}"#) == AskResult(.done, reply: "Fixed."))
    #expect(result(#"{"type":"result","is_error":true,"result":"Rate limited","permission_denials":[]}"#) == AskResult(.failed, reply: "Rate limited"))
    #expect(result(#"{"type":"result","is_error":false,"result":"Could not","permission_denials":[{"tool_name":"Bash"}]}"#).outcome == .stopped)
    #expect(result("", status: 1).outcome == .failed)
    #expect(result(#"{"type":"result","is_error":false,"result":"OK","permission_denials":[]}"#, kind: .startWindow) == AskResult(.ok))
}

@Test func theQueueTableShowsAccountNameOrAny() throws {
    let store = tempStore()
    try store.queue.add(AskTask(prompt: "Review the open PRs", directory: "/h/repos/left"), now: t0)
    try store.queue.add(AskTask(prompt: "Find flaky tests", directory: "/h/repos/left", account: "claude", repeats: true, runs: 4), now: t0.addingTimeInterval(1))
    let report = AskReport(home: URL(fileURLWithPath: "/h"), now: t0, calendar: utc, accountName: { $0 == "claude" ? "Claude (Personal)" : $0 })
    let lines = report.queueTable(store.queue.list()).split(separator: "\n").map(String.init)
    #expect(lines[0].hasPrefix("#  TASK"))
    #expect(lines[1].contains("any") && lines[1].contains("~/repos/left") && lines[1].contains("once"))
    #expect(lines[2].contains("Claude (Personal)") && lines[2].contains("repeat") && lines[2].hasSuffix("4"))
}
