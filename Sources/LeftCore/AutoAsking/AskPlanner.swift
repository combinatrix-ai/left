import Foundation

public enum AskAction: Equatable, Sendable {
    /// `group`: the quota group to start (Antigravity); nil for an account without groups.
    case startWindow(group: String?)
    /// A rule's own prompt.
    case prompt(String, directory: String)
    case queued(QueuedAsk)
}

/// One message the planner wants sent now.
public struct PlannedAsk: Equatable, Sendable {
    public let ruleID: String
    public let trigger: AskTrigger
    public let account: AccountID
    public let action: AskAction
}

/// Decides what to send. Pure: the same inputs give the same plan, and nothing is sent or written.
public enum AskPlanner {
    /// Messages one account may receive per local day.
    public static let dailyCap = 12

    /// At most one message per account, and each queued task at most once. `busy` holds accounts with a message
    /// still running. Rules are tried in order, so an earlier rule wins an account.
    public static func plan(
        config: AutoAskingConfig, snapshot: Snapshot, accounts: [ResolvedAccount], queue: [QueuedAsk], state: AskState,
        busy: Set<String> = [], now: Date, calendar: Calendar
    ) -> [PlannedAsk] {
        guard config.enabled else { return [] }
        let state = state.rolled(to: AskState.dayKey(now, calendar: calendar))
        let views = Report.views(snapshot: snapshot, accounts: accounts, now: now)
        let ordered = Report.useNext(views, now: now)
        var taken = busy
        var waiting = queue
        var plans: [PlannedAsk] = []

        for rule in config.rules where rule.enabled && isDue(rule.when, ruleID: rule.id, state: state, now: now, calendar: calendar) {
            for view in candidates(rule, views: views, ordered: ordered, now: now) {
                let id = view.account.id.description
                guard !taken.contains(id), state.sends[id, default: 0] < dailyCap else { continue }
                // An account yields one message per check: its first group that is not locked out or still awaiting.
                let target = targets(rule.when, view: view).map { AskTarget(account: id, group: $0) }.first { target in
                    !state.lockedOut.contains(AskState.lockKey(rule: rule.id, target: target))
                        && !(rule.when == .windowIdle && state.awaiting[target.key] != nil)
                }
                guard let target, let action = action(for: rule.send, group: target.group, account: id, waiting: &waiting) else { continue }
                taken.insert(id)
                plans.append(PlannedAsk(ruleID: rule.id, trigger: rule.when, account: view.account.id, action: action))
            }
        }
        return plans
    }

    private static func isDue(_ trigger: AskTrigger, ruleID: String, state: AskState, now: Date, calendar: Calendar) -> Bool {
        guard case .time(let hour, let minute, let days) = trigger else { return true }
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        guard days.includes(weekday: parts.weekday ?? 0), !state.fired.contains(ruleID) else { return false }
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0) >= hour * 60 + minute
    }

    /// The accounts a rule may send from right now, in the order to try them.
    private static func candidates(_ rule: AskRule, views: [AccountView], ordered: [AccountView], now: Date) -> [AccountView] {
        func eligible(_ view: AccountView) -> Bool {
            guard case .ok = view.status, view.availability == .usable else { return false }
            switch rule.when {
            case .windowIdle: return view.allWindows.contains { $0.span == .fiveHour && $0.state == .unused }
            case .time: return true
            case .wasting: return view.waste(now: now) >= .warn
            }
        }
        switch rule.from {
        case .account(let id): return views.filter { $0.account.id.description == id && eligible($0) }
        case .allWithFiveHour: return views.filter { view in view.allWindows.contains { $0.span == .fiveHour } && eligible(view) }
        case .anyWithSpare: return ordered.first(where: eligible).map { [$0] } ?? []
        }
    }

    /// The groups an account could be asked for under a trigger. `[nil]` means one message, not for a group.
    private static func targets(_ trigger: AskTrigger, view: AccountView) -> [String?] {
        guard trigger == .windowIdle else { return [nil] }
        var groups: [String?] = []
        // Antigravity's "Claude and GPT" window is too small to spend on a message that only starts it.
        for window in view.allWindows where window.span == .fiveHour && window.state == .unused
            && window.id != AntigravityUsageParser.smallFiveHourID && !groups.contains(window.group) {
            groups.append(window.group)
        }
        return groups
    }

    private static func action(for payload: AskPayload, group: String?, account: String, waiting: inout [QueuedAsk]) -> AskAction? {
        switch payload {
        case .hi: return .startWindow(group: group)
        case .prompt(let text, let directory): return .prompt(text, directory: directory)
        case .nextTask(let ifEmpty):
            // A task restricted to another account keeps its place; the next eligible one runs.
            if let index = waiting.firstIndex(where: { $0.task.account == nil || $0.task.account == account }) {
                return .queued(waiting.remove(at: index))
            }
            return ifEmpty == .hi ? .startWindow(group: group) : nil
        }
    }
}
