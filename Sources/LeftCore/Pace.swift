import Foundation

/// How fast a week or month window should be used so it runs out exactly at its reset.
/// 5h windows have no pace: their reset is always near, so any leftover would dominate every ranking.
public struct Pace: Equatable, Sendable {
    /// Remaining percent divided by days until reset: how much can be used per day.
    public let perDay: Double
    /// Remaining percent minus the share of the window's time still ahead, in points.
    /// Positive means under-used (room to spare); negative means ahead of an even pace.
    public let surplus: Double
    /// Percent of the window used, and percent of its time already gone. `surplus` is their difference.
    public let used: Double
    public let elapsed: Double
    public let span: WindowSpan

    /// Nil for 5h, unused, disabled, no-reset and already-reset windows.
    public init?(_ window: QuotaWindow, now: Date) {
        guard window.span != .fiveHour, case .active(let remaining, let reset?) = window.state else { return nil }
        let left = reset.timeIntervalSince(now)
        guard left > 0, let length = Self.length(of: window.span, endingAt: reset) else { return nil }
        perDay = remaining / (left / 86400)
        surplus = remaining - min(left / length, 1) * 100
        used = 100 - remaining
        elapsed = 100 - min(left / length, 1) * 100
        span = window.span
    }

    /// A week is 7 days. A month is the real calendar period ending at the reset (one calendar month back,
    /// in UTC), so a February window is 28 days; 30 days if that cannot be computed.
    public static func length(of span: WindowSpan, endingAt reset: Date) -> TimeInterval? {
        switch span {
        case .fiveHour: return nil
        case .week: return 7 * 86400
        case .month:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            guard let start = calendar.date(byAdding: .month, value: -1, to: reset) else { return 30 * 86400 }
            return reset.timeIntervalSince(start)
        }
    }

    /// How close the surplus is to being lost at the reset. Quota that is merely low is `ok`: nothing is wasted by it.
    public var waste: Severity {
        if elapsed > Self.lastStretch, surplus >= Self.lostSoon { return .crit }
        return surplus >= Self.behind ? .warn : .ok
    }

    /// Points of surplus that count as falling behind, and as about to be lost once the window is in its last stretch.
    static let behind = 5.0, lostSoon = 10.0
    /// Percent of the window's time after which a surplus can hardly be used up.
    static let lastStretch = 85.0

    /// `22%/day`, or `>999%/day` right before a reset.
    public var perDayText: String {
        perDay > 999 ? ">999%/day" : "\(Int(perDay.rounded()))%/day"
    }

    /// `+18` or `−7` (a true minus sign).
    public var surplusText: String {
        let points = Int(surplus.rounded())
        return points < 0 ? "−\(-points)" : "+\(points)"
    }

    /// Where an even pace would leave the remaining bar now, in percent: the pace marker's position.
    public var evenRemaining: Double { 100 - elapsed }

    public var isOverspending: Bool { surplus.rounded() < 0 }

    /// `22%/day +18`
    public var text: String { "\(perDayText) \(surplusText)" }
}

extension AccountView {
    /// The pace of the window a `Representative` was picked from.
    public func pace(of representative: Representative, now: Date) -> Pace? {
        windows.first { $0.id == representative.windowID }.flatMap { Pace($0, now: now) }
    }
}

extension AccountView {
    /// The quickest-to-use week or month window, which is what `{pace}` and the sort rank an account by.
    public func fastestPace(now: Date) -> Pace? {
        windows.compactMap { Pace($0, now: now) }.max { $0.perDay < $1.perDay }
    }
}
