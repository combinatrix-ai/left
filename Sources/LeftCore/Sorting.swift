import Foundation

/// Lower ranks sort first. `tier` separates "has a value for this rule" (0) from "after everything" (1).
public struct SortRank: Comparable, Sendable {
    public let tier: Int
    public let value: Double

    public static let last = SortRank(tier: 1, value: 0)
    public static let unranked = SortRank(tier: 2, value: 0)

    public static func < (a: SortRank, b: SortRank) -> Bool { (a.tier, a.value) < (b.tier, b.value) }
}

extension SortRule {
    public func rank(_ window: QuotaWindow, now: Date) -> SortRank {
        let remaining = window.remainingPercent
        switch self {
        case .custom:
            return SortRank(tier: 0, value: 0)
        case .deadlineLeft:
            guard window.hasQuotaLeft, let reset = window.resetsAt else { return .last }
            return SortRank(tier: 0, value: reset.timeIntervalSince(now))
        case .deadline:
            guard let reset = window.resetsAt else { return .last }
            return SortRank(tier: 0, value: reset.timeIntervalSince(now))
        case .useFastest:
            guard window.hasQuotaLeft, let pace = Pace(window, now: now) else { return .last }
            return SortRank(tier: 0, value: -pace.perDay)
        case .least:
            guard let remaining else { return .last }
            return SortRank(tier: 0, value: remaining)
        case .most:
            guard let remaining else { return .last }
            return SortRank(tier: 0, value: -remaining)
        }
    }

    /// Stable: equal ranks keep their incoming order.
    public func sorted(_ windows: [QuotaWindow], now: Date) -> [QuotaWindow] {
        windows.enumerated()
            .sorted { (rank($0.element, now: now), $0.offset) < (rank($1.element, now: now), $1.offset) }
            .map(\.element)
    }

    /// An account sorts by its best (lowest-ranked) window.
    public func bestRank(of windows: [QuotaWindow], now: Date) -> SortRank {
        windows.map { rank($0, now: now) }.min() ?? .unranked
    }
}

private func < (a: (SortRank, Int), b: (SortRank, Int)) -> Bool {
    a.0 == b.0 ? a.1 < b.1 : a.0 < b.0
}
