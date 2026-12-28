import Foundation

/// Text output of `left graph` and `left history`.
public struct GraphReport: Sendable {
    public var now: Date
    public var timeZone: TimeZone

    public init(now: Date = Date(), timeZone: TimeZone = .current) {
        self.now = now
        self.timeZone = timeZone
    }

    private func stamp(_ date: Date, _ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    /// One line per week or month window: `claude  week  ▁▂▃▄▅  35%  12/16 → 12/23 10:50`.
    public func graph(_ cycles: [(account: String, graph: CycleGraph)]) -> String {
        guard !cycles.isEmpty else { return "no week or month windows to graph" }
        let nameWidth = cycles.map(\.account.count).max()!
        let labelWidth = cycles.map(\.graph.label.count).max()!
        let columns = cycles.map(\.graph.asciiColumns).max()!
        var lines = cycles.map { entry -> String in
            let graph = entry.graph
            let used = graph.latest.map { "\(Int($0.used.rounded()))%" } ?? "–"
            return [
                entry.account.padding(toLength: nameWidth, withPad: " ", startingAt: 0),
                graph.label.padding(toLength: labelWidth, withPad: " ", startingAt: 0),
                graph.ascii(columns: graph.asciiColumns).padding(toLength: columns, withPad: " ", startingAt: 0),
                used.padding(toLength: 4, withPad: " ", startingAt: 0),
                "\(stamp(graph.start, "M/d")) → \(stamp(graph.end, "M/d HH:mm"))",
            ].joined(separator: "  ")
        }
        let scale = cycles.contains { $0.graph.span == .month } ? "1 col = 6h (week), 1 day (month)" : "1 col = 6h"
        lines.append("▁ 0% used  █ 100%  blank = not logged  \(scale)")
        return lines.joined(separator: "\n")
    }

    /// The last `limit` lines of an account's log, oldest first.
    public func history(_ entries: [HistoryEntry], limit: Int = 24) -> String {
        guard !entries.isEmpty else { return "  no history yet" }
        return entries.suffix(limit).map { entry in
            switch entry {
            case .sample(let record):
                let reset = record.resetsAt.map { "  resets \(stamp($0, "M/d HH:mm"))" } ?? ""
                return "  \(stamp(record.t, "M/d HH:mm"))  \(record.window)  used \(trim(record.used))%\(reset)"
            case .outcome(let outcome):
                return "  \(stamp(outcome.t, "M/d HH:mm"))  fetch \(outcome.status.rawValue)"
            case .plan(let plan):
                return "  \(stamp(plan.t, "M/d HH:mm"))  plan \(plan.plan)"
            }
        }.joined(separator: "\n")
    }

    private func trim(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}
