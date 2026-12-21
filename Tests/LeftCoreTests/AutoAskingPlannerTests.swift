import Foundation
import Testing
@testable import LeftCore

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// A Monday.
private let monday9 = date("2026-12-21T09:00:00Z")
private let claude = AccountID(kind: .claude, dir: nil)
private let acme = AccountID(kind: .claude, dir: "~/.claude-acme")
private let codex = AccountID(kind: .codex, dir: nil)

private func fiveHour(_ state: WindowState) -> QuotaWindow { QuotaWindow(id: "5h", span: .fiveHour, state: state) }
private func week(_ remaining: Double, resetsIn: TimeInterval) -> QuotaWindow {
    QuotaWindow(id: "week", span: .week, state: .active(remainingPercent: remaining, resetsAt: monday9.addingTimeInterval(resetsIn)))
}
private let idle5h = fiveHour(.unused)
private let running5h = fiveHour(.active(remainingPercent: 80, resetsAt: monday9.addingTimeInterval(3 * 3600)))
/// Under-used: 69% left with 3.2 of 7 days to go, so the row is yellow.
private let wastingWeek = week(69, resetsIn: 3 * 86400 + 4 * 3600)
/// On pace.
private let steadyWeek = week(40, resetsIn: 3 * 86400)
private let spentWeek = week(0, resetsIn: 86400)

private func snapshot(_ accounts: [(AccountID, [QuotaWindow])]) -> Snapshot {
    Snapshot(checkedAt: monday9, accounts: accounts.map {
        AccountSnapshot(account: $0.0, fetchedAt: monday9, status: .ok(plan: nil, windows: $0.1, credits: []))
    })
}

private func plan(
    _ rules: [AskRule], _ accounts: [(AccountID, [QuotaWindow])], queue: [AskTask] = [], state: AskState = AskState(),
    busy: Set<String> = [], at now: Date = monday9, enabled: Bool = true
) -> [PlannedAsk] {
    var config = AutoAskingConfig()
    config.enabled = enabled
    config.rules = rules
    let resolved = Config().resolve(discovered: accounts.map(\.0))
    let queued = queue.enumerated().map { QueuedAsk(task: $1, file: URL(fileURLWithPath: "/q/\($0).json")) }
    return AskPlanner.plan(
        config: config, snapshot: snapshot(accounts), accounts: resolved, queue: queued, state: state, busy: busy, now: now, calendar: utc)
}

private func rule(_ when: AskTrigger, _ from: AskSource = .allWithFiveHour, _ send: AskPayload = .hi, id: String = "r") -> AskRule {
    AskRule(id: id, when: when, from: from, send: send)
}

private func task(_ prompt: String, account: AccountID? = nil) -> AskTask {
    AskTask(prompt: prompt, directory: "/work", account: account?.description)
}

@Test func nothingRunsWhileAutoAskingIsOff() {
    #expect(plan([rule(.windowIdle)], [(claude, [idle5h, wastingWeek])], enabled: false).isEmpty)
}

@Test func theDefaultConfigIsOffWithOneRuleThatStartsIdleWindows() {
    let config = AutoAskingConfig()
    #expect(!config.enabled)
    #expect(config.rules == [AskRule(id: AskRule.startWindows.id, when: .windowIdle, from: .allWithFiveHour, send: .hi)])
}

@Test func anIdleFiveHourWindowGetsAHi() {
    let plans = plan([rule(.windowIdle)], [(claude, [idle5h, wastingWeek]), (acme, [running5h, steadyWeek])])
    #expect(plans.map(\.account) == [claude])
    #expect(plans.map(\.action) == [.startWindow(group: nil)])
}

@Test func windowIdleSkipsAccountsThatCannotStartAWindow() {
    let disabled = fiveHour(.disabled(reason: "suspended"))
    let plans = plan([rule(.windowIdle)], [
        (claude, [idle5h, spentWeek]),      // used up
        (acme, [disabled, steadyWeek]),     // 5h disabled
        (codex, [steadyWeek]),              // no 5h window at all
    ])
    #expect(plans.isEmpty)
}

@Test func timeRuleFiresOncePerMatchingDayAtTheFirstCheckAfterTheTime() {
    let at0730 = rule(.time(hour: 7, minute: 30, days: .weekdays), .account(claude.description))
    let accounts = [(claude, [running5h, steadyWeek])]
    #expect(plan([at0730], accounts, at: date("2026-12-21T07:29:00Z")).isEmpty)
    // The Mac was asleep until 09:00: the first check after wake still fires it.
    #expect(plan([at0730], accounts).count == 1)
    var state = AskState()
    state.day = "2026-12-21"
    state.fired = ["r"]
    #expect(plan([at0730], accounts, state: state).isEmpty)
    // Tomorrow it fires again.
    #expect(plan([at0730], accounts, state: state, at: date("2026-12-22T09:00:00Z")).count == 1)
}

@Test func timeRuleHonoursWeekdaysAndWeekends() {
    let accounts = [(claude, [running5h, steadyWeek])]
    let saturday = date("2026-12-19T12:00:00Z")
    #expect(plan([rule(.time(hour: 7, minute: 0, days: .weekdays), .account("claude"))], accounts, at: saturday).isEmpty)
    #expect(plan([rule(.time(hour: 7, minute: 0, days: .weekends), .account("claude"))], accounts, at: saturday).count == 1)
    #expect(plan([rule(.time(hour: 7, minute: 0, days: .everyDay), .account("claude"))], accounts, at: saturday).count == 1)
}

@Test func wastingFiresOnlyForARowThatIsYellowOrOrange() {
    let plans = plan([rule(.wasting)], [(claude, [running5h, wastingWeek]), (acme, [running5h, steadyWeek])])
    #expect(plans.map(\.account) == [claude])
}

@Test func anyWithSpareChoosesTheAccountTheUseNextOrderPutsFirst() {
    let plans = plan([rule(.time(hour: 0, minute: 0, days: .everyDay), .anyWithSpare)], [
        (acme, [running5h, steadyWeek]), (claude, [running5h, wastingWeek]), (codex, [running5h, spentWeek]),
    ])
    #expect(plans.map(\.account) == [claude])
}

@Test func nextTaskTakesTheTopOfTheQueue() {
    let plans = plan([rule(.windowIdle, .allWithFiveHour, .nextTask(ifEmpty: .hi))], [(claude, [idle5h, steadyWeek])],
                     queue: [task("first"), task("second")])
    guard case .queued(let queued)? = plans.first?.action else { Issue.record("expected a queued task"); return }
    #expect(queued.task.prompt == "first")
}

@Test func aRestrictedTaskOnlyRunsForItsAccountAndKeepsItsPlace() {
    let rules = [rule(.windowIdle, .allWithFiveHour, .nextTask(ifEmpty: .nothing))]
    let queue = [task("for acme", account: acme), task("for anyone")]

    let forClaude = plan(rules, [(claude, [idle5h, steadyWeek])], queue: queue)
    guard case .queued(let skipped)? = forClaude.first?.action else { Issue.record("expected a task"); return }
    #expect(skipped.task.prompt == "for anyone")

    let forAcme = plan(rules, [(acme, [idle5h, steadyWeek])], queue: queue)
    guard case .queued(let own)? = forAcme.first?.action else { Issue.record("expected a task"); return }
    #expect(own.task.prompt == "for acme")

    let onlyRestricted = plan(rules, [(claude, [idle5h, steadyWeek])], queue: [task("for acme", account: acme)])
    #expect(onlyRestricted.isEmpty)
}

@Test func anEmptyQueueSendsHiOrNothingAsTheRuleSays() {
    let accounts = [(claude, [idle5h, steadyWeek])]
    #expect(plan([rule(.windowIdle, .allWithFiveHour, .nextTask(ifEmpty: .hi))], accounts).map(\.action) == [.startWindow(group: nil)])
    #expect(plan([rule(.windowIdle, .allWithFiveHour, .nextTask(ifEmpty: .nothing))], accounts).isEmpty)
}

@Test func eachTaskRunsOnceEvenWhenSeveralAccountsAreIdle() {
    let plans = plan([rule(.windowIdle, .allWithFiveHour, .nextTask(ifEmpty: .nothing))],
                     [(claude, [idle5h, steadyWeek]), (acme, [idle5h, steadyWeek])], queue: [task("only")])
    #expect(plans.count == 1)
}

@Test func aRulePromptRunsInItsFolder() {
    let plans = plan([rule(.windowIdle, .allWithFiveHour, .prompt("Summarize", directory: "~/repos/left"))], [(claude, [idle5h, steadyWeek])])
    #expect(plans.map(\.action) == [.prompt("Summarize", directory: "~/repos/left")])
}

@Test func anAccountIsNeverBookedTwiceOrWhileBusy() {
    let accounts = [(claude, [idle5h, wastingWeek])]
    #expect(plan([rule(.windowIdle, id: "a"), rule(.wasting, id: "b")], accounts).map(\.ruleID) == ["a"])
    #expect(plan([rule(.windowIdle)], accounts, busy: [claude.description]).isEmpty)
}

@Test func theDailyCapStopsFurtherSendsToThatAccountOnly() {
    var state = AskState()
    state.day = "2026-12-21"
    state.sends = [claude.description: AskPlanner.dailyCap]
    let plans = plan([rule(.windowIdle)], [(claude, [idle5h, steadyWeek]), (acme, [idle5h, steadyWeek])], state: state)
    #expect(plans.map(\.account) == [acme])
}

@Test func theCapStartsOverTheNextDay() {
    var state = AskState()
    state.day = "2026-12-20"
    state.sends = [claude.description: AskPlanner.dailyCap]
    #expect(plan([rule(.windowIdle)], [(claude, [idle5h, steadyWeek])], state: state).count == 1)
}

@Test func aHiThatDidNotStartTheWindowIsNotRepeatedForThatRuleToday() {
    var state = AskState()
    state.day = "2026-12-21"
    state.lockedOut = [AskState.lockKey(rule: "r", target: AskTarget(account: claude.description))]
    let accounts = [(claude, [idle5h, steadyWeek])]
    #expect(plan([rule(.windowIdle)], accounts, state: state).isEmpty)
    #expect(plan([rule(.windowIdle, id: "other")], accounts, state: state).count == 1)
}

@Test func aHiStillWaitingForItsReadingIsNotSentAgain() {
    var state = AskState()
    state.day = "2026-12-21"
    state.awaiting = [claude.description: .init(ruleID: "r", sentAt: monday9)]
    #expect(plan([rule(.windowIdle)], [(claude, [idle5h, steadyWeek])], state: state).isEmpty)
}

@Test func failedAndHiddenAccountsAreSkipped() {
    var config = AutoAskingConfig()
    config.enabled = true
    var hidden = Config()
    hidden.accounts = [AccountConfig(id: "claude", key: "C", hidden: true)]
    let broken = Snapshot(checkedAt: monday9, accounts: [
        AccountSnapshot(account: acme, fetchedAt: monday9, status: .failed(.timedOut)),
        AccountSnapshot(account: claude, fetchedAt: monday9, status: .ok(plan: nil, windows: [idle5h, steadyWeek], credits: [])),
    ])
    let plans = AskPlanner.plan(
        config: config, snapshot: broken, accounts: hidden.resolve(discovered: [acme, claude]), queue: [], state: AskState(), now: monday9, calendar: utc)
    #expect(plans.isEmpty)
}

// MARK: Quota groups (Antigravity)

private let agy = AccountID(kind: .antigravity, dir: nil)
private func grouped(_ gemini: WindowState, _ other: WindowState) -> [QuotaWindow] {
    [QuotaWindow(id: "gemini-5h", span: .fiveHour, group: "Gemini", state: gemini),
     QuotaWindow(id: "gemini-week", span: .week, group: "Gemini", state: .active(remainingPercent: 50, resetsAt: monday9.addingTimeInterval(3 * 86400))),
     QuotaWindow(id: "cgpt-5h", span: .fiveHour, group: "Claude and GPT", state: other),
     QuotaWindow(id: "cgpt-week", span: .week, group: "Claude and GPT", state: .active(remainingPercent: 50, resetsAt: monday9.addingTimeInterval(3 * 86400)))]
}

@Test func aDisabledGroupIsSkippedAndTheIdleOneIsStarted() {
    let windows = grouped(.disabled(reason: "weekly limit"), .unused)
    #expect(plan([rule(.windowIdle)], [(agy, windows)]).map(\.action) == [.startWindow(group: "Claude and GPT")])
}

@Test func bothGroupsIdleStartsOneNowAndTheOtherAtALaterCheck() {
    let windows = grouped(.unused, .unused)
    #expect(plan([rule(.windowIdle)], [(agy, windows)]).map(\.action) == [.startWindow(group: "Gemini")])
    var state = AskState()
    state.day = "2026-12-21"
    state.awaiting = [AskTarget(account: agy.description, group: "Gemini").key: .init(ruleID: "r", sentAt: monday9, group: "Gemini")]
    #expect(plan([rule(.windowIdle)], [(agy, windows)], state: state).map(\.action) == [.startWindow(group: "Claude and GPT")])
}

@Test func aGroupThatDidNotStartIsLockedOutWithoutBlockingTheOther() {
    var state = AskState()
    state.day = "2026-12-21"
    state.lockedOut = [AskState.lockKey(rule: "r", target: AskTarget(account: agy.description, group: "Gemini"))]
    #expect(plan([rule(.windowIdle)], [(agy, grouped(.unused, .unused))], state: state).map(\.action) == [.startWindow(group: "Claude and GPT")])
    state.lockedOut.insert(AskState.lockKey(rule: "r", target: AskTarget(account: agy.description, group: "Claude and GPT")))
    #expect(plan([rule(.windowIdle)], [(agy, grouped(.unused, .unused))], state: state).isEmpty)
}

@Test func noIdleGroupMeansNoStart() {
    let windows = grouped(.disabled(reason: "weekly limit"), .active(remainingPercent: 90, resetsAt: monday9.addingTimeInterval(3600)))
    #expect(plan([rule(.windowIdle)], [(agy, windows)]).isEmpty)
}
