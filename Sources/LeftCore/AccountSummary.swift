import Foundation

/// What the dropdown shows for an account, or for one model group of it: the long window as the headline,
/// the 5h window as a footnote.
public struct AccountSummary: Equatable, Sendable {
    /// The month window, else the week one, else 5h.
    public let main: QuotaWindow
    /// The 5h window beside `main`. Nil when `main` is itself the 5h window.
    public let short: QuotaWindow?

    public var group: String? { main.group }

    public enum Availability: Int, Comparable, Sendable {
        case usable
        /// The long window has quota but the 5h one is spent.
        case waitingOnShort
        case exhausted

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public var availability: Availability {
        if !main.hasQuotaLeft, main.state != .unused { return .exhausted }
        if let short, case .active = short.state, !short.hasQuotaLeft { return .waitingOnShort }
        return .usable
    }

    /// The window that decides what can be used now: the spent 5h one while it blocks, else `main`.
    public var binding: QuotaWindow { availability == .waitingOnShort ? short ?? main : main }

    public func waste(now: Date) -> Severity { Pace(main, now: now)?.waste ?? .ok }
}

extension AccountView {
    /// One per model group, in the order the sort rule left the windows; a single one for providers without groups.
    /// Empty for failed accounts and ones with every window hidden.
    public var summaries: [AccountSummary] {
        var groups: [String?] = []
        for window in windows where !groups.contains(window.group) { groups.append(window.group) }
        return groups.compactMap { group in
            let members = windows.filter { $0.group == group }
            guard let main = [WindowSpan.month, .week, .fiveHour].lazy.compactMap({ span in members.first { $0.span == span } }).first else { return nil }
            return AccountSummary(main: main, short: main.span == .fiveHour ? nil : members.first { $0.span == .fiveHour })
        }
    }

    /// An account is as available as its best group.
    public var availability: AccountSummary.Availability { summaries.map(\.availability).min() ?? .usable }

    /// An account wastes as much as its worst group.
    public func waste(now: Date) -> Severity { summaries.map { $0.waste(now: now) }.max() ?? .ok }

    /// The group to use first: usable before blocked, then the one losing the most.
    public func nextSummary(now: Date) -> AccountSummary? {
        summaries.enumerated()
            .min { lhs, rhs in
                let l = (lhs.element.availability.rawValue, -lhs.element.waste(now: now).rawValue, lhs.offset)
                let r = (rhs.element.availability.rawValue, -rhs.element.waste(now: now).rawValue, rhs.offset)
                return l < r
            }?
            .element
    }
}

extension Report {
    /// The order to spend in: accounts usable now first, spent ones last; among equals the one about to lose
    /// the most quota, then the order the sort rule gave (soonest reset first).
    public static func useNext(_ views: [AccountView], now: Date) -> [AccountView] {
        views.enumerated()
            .sorted { lhs, rhs in
                let l = (lhs.element.availability.rawValue, -lhs.element.waste(now: now).rawValue, lhs.offset)
                let r = (rhs.element.availability.rawValue, -rhs.element.waste(now: now).rawValue, rhs.offset)
                return l < r
            }
            .map(\.element)
    }
}
