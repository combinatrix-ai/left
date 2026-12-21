import Foundation

public struct GraphPoint: Equatable, Sendable {
    public let t: Date
    /// Percent used, 0...100.
    public let used: Double

    public init(t: Date, used: Double) {
        self.t = t
        self.used = used
    }
}

/// One week or month window over its current cycle: what was used when, against the even pace.
/// Past cycles are never kept, and there is no forecast.
public struct CycleGraph: Equatable, Sendable, Identifiable {
    /// Two samples further apart than this are not joined: the Mac was asleep, or left was not running.
    public static let gap: TimeInterval = 2 * 3600
    /// A window's reset time drifts by minutes between fetches; a different cycle is days away.
    static let sameCycle: TimeInterval = 3 * 3600

    public let windowID: String
    public let label: String
    public let span: WindowSpan
    public let start: Date
    public let end: Date
    public let now: Date
    /// Runs of points drawn as lines. A new run starts after a gap or a failed fetch.
    public let segments: [[GraphPoint]]

    public var id: String { windowID }
    public var points: [GraphPoint] { segments.flatMap { $0 } }
    public var latest: GraphPoint? { segments.last?.last }

    /// The even pace: nothing used at the start, everything used at the reset.
    public var pace: [GraphPoint] { [GraphPoint(t: start, used: 0), GraphPoint(t: end, used: 100)] }

    /// 0 at the cycle start, 1 at the reset.
    public func fraction(of date: Date) -> Double {
        min(max(date.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
    }

    /// Each day boundary counted from the cycle start, including the start itself.
    public var dayTicks: [Date] {
        let days = Int((end.timeIntervalSince(start) / 86400).rounded(.down))
        return (0...days).map { start.addingTimeInterval(Double($0) * 86400) }
    }

    /// Ticks to label: every day for a week, every 7th for a month.
    public var labelledTicks: [Date] {
        let step = span == .month ? 7 : 1
        return dayTicks.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }

    /// Nil for 5h windows and for windows with no reset time (unused, disabled): there is no cycle to draw.
    public static func make(window: QuotaWindow, history: [HistoryEntry], now: Date) -> CycleGraph? {
        guard window.span != .fiveHour, let end = window.resetsAt, end > now,
              let length = Pace.length(of: window.span, endingAt: end) else { return nil }
        let start = end.addingTimeInterval(-length)

        var readings = history.compactMap { entry -> GraphPoint? in
            guard case .sample(let record) = entry, record.window == window.id,
                  record.t >= start, record.t <= now,
                  record.resetsAt.map({ abs($0.timeIntervalSince(end)) < sameCycle }) ?? true
            else { return nil }
            return GraphPoint(t: record.t, used: min(max(record.used, 0), 100))
        }
        if let current = window.remainingPercent, readings.last.map({ now.timeIntervalSince($0.t) > 60 }) ?? true {
            readings.append(GraphPoint(t: now, used: min(max(100 - current, 0), 100)))
        }

        let failures = history.compactMap { entry -> Date? in
            if case .outcome(let outcome) = entry, outcome.status != .ok { outcome.t } else { nil }
        }
        var segments: [[GraphPoint]] = []
        for point in readings {
            if let last = segments.last?.last,
               point.t.timeIntervalSince(last.t) <= gap, !failures.contains(where: { $0 > last.t && $0 < point.t }) {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
        }
        let group = window.group.map { "\($0) " } ?? ""
        return CycleGraph(windowID: window.id, label: group + (window.span == .month ? "month" : "week"),
                          span: window.span, start: start, end: end, now: now, segments: segments)
    }

    /// Every week and month window of a fetched account that has a current cycle, in the given order.
    public static func cycles(windows: [QuotaWindow], history: [HistoryEntry], now: Date) -> [CycleGraph] {
        windows.compactMap { make(window: $0, history: history, now: now) }
    }
}

extension CycleGraph {
    /// One line of blocks for `left graph`: a column's height is the most used in that stretch of the cycle,
    /// a space means nothing was logged then (or it has not happened yet).
    public func ascii(columns: Int) -> String {
        let marks = Array("▁▂▃▄▅▆▇█")
        var peak = [Double?](repeating: nil, count: columns)
        for point in points {
            let column = min(columns - 1, Int(fraction(of: point.t) * Double(columns)))
            peak[column] = max(peak[column] ?? 0, point.used)
        }
        return String(peak.map { $0.map { marks[min(7, Int($0 / 100 * 8))] } ?? " " })
    }

    /// 28 columns of 6 hours for a week, one column per day for a month.
    public var asciiColumns: Int {
        span == .month ? Int((end.timeIntervalSince(start) / 86400).rounded()) : 28
    }
}
