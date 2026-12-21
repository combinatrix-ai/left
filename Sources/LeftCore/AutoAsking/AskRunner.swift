import Foundation

/// What the app tells the user about. A successful "hi" is never one of these.
public enum AskEvent: Equatable, Sendable {
    case taskFinished(prompt: String, account: AccountID, outcome: AskOutcome)
    case repeatStopped(prompt: String)
    case windowDidntStart(account: AccountID, group: String?)
}

/// Runs one check: settles earlier "hi"s, plans, sends, and applies each result to the queue, the log and the state.
/// An actor, so a check that is still waiting on a long task never races the next one.
public actor AskRunner {
    private let store: AskStore
    private let sender: any AskSender
    private let calendar: Calendar
    private let onEvent: @Sendable (AskEvent) -> Void
    private var state: AskState
    private var runningAccounts: Set<String> = []
    private var runningTasks: Set<UUID> = []

    public init(store: AskStore, sender: any AskSender, calendar: Calendar = .current, onEvent: @escaping @Sendable (AskEvent) -> Void = { _ in }) {
        self.store = store
        self.sender = sender
        self.calendar = calendar
        self.onEvent = onEvent
        state = store.state.load()
    }

    /// Records when the next check is due, for `left queue` to show.
    public func scheduled(next: Date?) {
        state.nextCheck = next
        persist()
    }

    /// Returns once every message this check started has finished.
    public func check(config: AutoAskingConfig, snapshot: Snapshot, accounts: [ResolvedAccount], now: Date) async {
        guard config.enabled else { return }
        state = state.rolled(to: AskState.dayKey(now, calendar: calendar))
        settleStarts(snapshot: snapshot, now: now)

        let queue = store.queue.list().filter { !runningTasks.contains($0.id) }
        let plans = AskPlanner.plan(
            config: config, snapshot: snapshot, accounts: accounts, queue: queue, state: state,
            busy: runningAccounts, now: now, calendar: calendar)
        for plan in plans { begin(plan) }
        persist()

        let sender = self.sender
        await withTaskGroup(of: (PlannedAsk, AskResult).self) { group in
            for plan in plans {
                let request = AskRequest(account: plan.account, kind: plan.action.kind)
                group.addTask { (plan, await sender.send(request)) }
            }
            for await (plan, result) in group { finish(plan, result, at: now) }
        }
    }

    private func begin(_ plan: PlannedAsk) {
        let id = plan.account.description
        runningAccounts.insert(id)
        if case .queued(let queued) = plan.action { runningTasks.insert(queued.id) }
        state.sends[id, default: 0] += 1
        if case .time = plan.trigger { state.fired.insert(plan.ruleID) }
    }

    private func finish(_ plan: PlannedAsk, _ result: AskResult, at now: Date) {
        let id = plan.account.description
        runningAccounts.remove(id)
        let what: AskWhat
        var stoppedRepeating = false
        switch plan.action {
        case .startWindow(let group):
            what = .startWindow(group: group)
            if result.outcome == .ok, plan.trigger == .windowIdle {
                state.awaiting[AskTarget(account: id, group: group).key] = .init(ruleID: plan.ruleID, sentAt: now, group: group)
            }
        case .prompt(let text, let directory): what = .prompt(text, directory: directory)
        case .queued(let queued):
            runningTasks.remove(queued.id)
            what = .prompt(queued.task.prompt, directory: queued.task.directory)
            stoppedRepeating = applyToQueue(queued, result)
        }
        try? store.log.append(AskLogEntry(t: now, account: id, what: what, outcome: result.outcome, reply: result.reply), now: now)
        persist()
        if case .queued(let queued) = plan.action {
            // One notice for a repeat that gave up, instead of that and the failure that caused it.
            if stoppedRepeating { return onEvent(.repeatStopped(prompt: queued.task.prompt)) }
            onEvent(.taskFinished(prompt: queued.task.prompt, account: plan.account, outcome: result.outcome))
        }
    }

    /// Once: gone after one run. Repeat: back of the queue, until it fails twice in a row.
    /// Returns true when a repeat was taken out for failing.
    private func applyToQueue(_ queued: QueuedAsk, _ result: AskResult) -> Bool {
        var task = queued.task
        task.runs += 1
        task.failures = result.outcome == .done ? 0 : task.failures + 1
        guard task.repeats else {
            store.queue.remove(queued)
            return false
        }
        if task.failures >= 2 {
            store.queue.remove(queued)
            return true
        }
        try? store.queue.update(queued, to: task, toBack: true)
        return false
    }

    /// A "hi" that the next reading shows did not start its window is logged, and not repeated that day.
    private func settleStarts(snapshot: Snapshot, now: Date) {
        for (key, waiting) in state.awaiting {
            let target = AskTarget(key: key, group: waiting.group)
            if now.timeIntervalSince(waiting.sentAt) > 3600 { state.awaiting[key] = nil; continue }
            guard let entry = snapshot.accounts.first(where: { $0.account.description == target.account }), entry.fetchedAt > waiting.sentAt,
                  case .ok(_, let windows, _) = entry.status else { continue }
            state.awaiting[key] = nil
            guard windows.contains(where: { $0.span == .fiveHour && $0.state == .unused && (target.group == nil || $0.group == target.group) })
            else { continue }
            state.lockedOut.insert(AskState.lockKey(rule: waiting.ruleID, target: target))
            try? store.log.append(
                AskLogEntry(t: now, account: target.account, what: .startWindow(group: target.group), outcome: .didntStart), now: now)
            onEvent(.windowDidntStart(account: entry.account, group: target.group))
        }
        persist()
    }

    private func persist() { try? store.state.save(state) }
}

extension AskAction {
    var kind: AskKind {
        switch self {
        case .startWindow(let group): .startWindow(group: group)
        case .prompt(let text, let directory): .prompt(text, directory: directory)
        case .queued(let queued): .prompt(queued.task.prompt, directory: queued.task.directory)
        }
    }
}
