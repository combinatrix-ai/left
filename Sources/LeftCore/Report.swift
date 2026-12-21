import Foundation

/// One account as the CLI and menubar show it: config applied, hidden windows dropped, sorted by the rule.
public struct AccountView: Sendable {
    public let account: ResolvedAccount
    public let snapshot: AccountSnapshot?
    /// The dropdown's windows: those the account does not hide, ordered by the display rule.
    public let windows: [QuotaWindow]
    /// Every window the account returned, same order; a title choice may name one the dropdown hides.
    public let allWindows: [QuotaWindow]

    public var status: AccountStatus? { snapshot?.status }
    public var category: AccountCategory? { status?.category }
    public var credits: [ResetCredit] {
        if case .ok(_, _, let credits)? = status { credits } else { [] }
    }
    public var plan: String? {
        if case .ok(let plan, _, _)? = status { plan } else { nil }
    }
    public var failure: FetchFailure? {
        if case .failed(let failure)? = status { failure } else { nil }
    }

    public var titleWindows: [QuotaWindow] {
        switch account.title {
        case .off: []
        case .min: windows
        case .window(let id): allWindows.filter { $0.id == id }
        }
    }
}

public enum Report {
    /// The dropdown's rule: what resets soonest while it still has quota is what to spend first.
    public static let dropdownSort = SortRule.deadlineLeft

    /// Non-hidden accounts, sorted by their best window under `dropdownSort`; config order breaks ties.
    public static func views(snapshot: Snapshot, accounts: [ResolvedAccount], now: Date) -> [AccountView] {
        let rule = dropdownSort
        let built = accounts.filter { !$0.hidden }.map { account -> AccountView in
            let fetched = snapshot.accounts.first { $0.account == account.id }
            var all: [QuotaWindow] = []
            if case .ok(_, let fetchedWindows, _)? = fetched?.status { all = rule.sorted(fetchedWindows, now: now) }
            return AccountView(account: account, snapshot: fetched, windows: all.filter { account.showsInDropdown($0.id) }, allWindows: all)
        }
        return built.enumerated()
            .sorted { lhs, rhs in
                let l = rule.bestRank(of: lhs.element.windows, now: now)
                let r = rule.bestRank(of: rhs.element.windows, now: now)
                return l == r ? lhs.offset < rhs.offset : l < r
            }
            .map(\.element)
    }

    /// Accounts shown in the title/one-liner, ordered by `titleSort` (or the dropdown's rule when unset), ranked on their title windows.
    public static func titleViews(_ sortedViews: [AccountView], accounts: [ResolvedAccount], display: DisplayConfig, now: Date) -> [AccountView] {
        let order = Dictionary(uniqueKeysWithValues: accounts.enumerated().map { ($1.id, $0) })
        let inTitle = sortedViews.filter(\.account.inTitle).sorted { order[$0.account.id]! < order[$1.account.id]! }
        let rule = display.titleSort ?? dropdownSort
        guard rule != .custom else { return inTitle }
        let ranked = inTitle.enumerated()
            .sorted { lhs, rhs in
                let l = rule.bestRank(of: lhs.element.titleWindows, now: now)
                let r = rule.bestRank(of: rhs.element.titleWindows, now: now)
                return l == r ? lhs.offset < rhs.offset : l < r
            }
            .map(\.element)
        return display.titleSort == nil ? useNext(ranked, now: now) : ranked
    }
}

/// The single number an account contributes to the title.
public struct Representative: Equatable, Sendable {
    public let windowID: String
    public let group: String?
    public let remainingPercent: Double
    public let resetsAt: Date?

    /// What the one-liner shows in parentheses: the group for grouped providers, else the window.
    public var label: String { group?.lowercased() ?? windowID }
}

extension AccountView {
    /// Min over title windows; with groups, min within each group, then best/worst across groups.
    public func representative(groupPick: GroupPick) -> Representative? {
        Self.pick(titleWindows, groupPick: groupPick)
    }

    /// The lowest window the account returned, whatever the title and dropdown choices: what a settings list shows as "NN% left".
    public func lowestOverall(groupPick: GroupPick) -> Representative? {
        Self.pick(allWindows, groupPick: groupPick)
    }

    /// Same pick, restricted to one span (`{5h}`, `{week}`, `{month}`), whatever the title visibility.
    public func representative(span: WindowSpan, groupPick: GroupPick) -> Representative? {
        Self.pick(windows.filter { $0.span == span }, groupPick: groupPick)
    }

    static func pick(_ windows: [QuotaWindow], groupPick: GroupPick) -> Representative? {
        var lowestPerGroup: [String: Representative] = [:]
        var groupOrder: [String] = []
        for window in windows {
            guard let remaining = window.remainingPercent else { continue }
            let candidate = Representative(windowID: window.id, group: window.group, remainingPercent: remaining, resetsAt: window.resetsAt)
            let key = window.group ?? ""
            guard let current = lowestPerGroup[key] else {
                lowestPerGroup[key] = candidate
                groupOrder.append(key)
                continue
            }
            if isLower(candidate, than: current) { lowestPerGroup[key] = candidate }
        }
        let perGroup = groupOrder.compactMap { lowestPerGroup[$0] }
        switch groupPick {
        case .worst: return perGroup.reduce(nil) { best, next in best.map { isLower(next, than: $0) ? next : $0 } ?? next }
        case .best: return perGroup.reduce(nil) { best, next in best.map { isLower(next, than: $0) ? $0 : next } ?? next }
        }
    }

    private static func isLower(_ a: Representative, than b: Representative) -> Bool {
        if a.remainingPercent != b.remainingPercent { return a.remainingPercent < b.remainingPercent }
        return (a.resetsAt ?? .distantFuture) < (b.resetsAt ?? .distantFuture)
    }
}
