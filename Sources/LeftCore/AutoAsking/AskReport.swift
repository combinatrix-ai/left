import Foundation

/// The words for the queue and the run log, shared by `left queue` and the settings tab.
public struct AskReport {
    public var home: URL
    public var now: Date
    public var calendar: Calendar
    /// An account id to the name shown for it; unknown ids show as written.
    public var accountName: (String) -> String

    public init(home: URL, now: Date, calendar: Calendar = .current, accountName: @escaping (String) -> String) {
        self.home = home
        self.now = now
        self.calendar = calendar
        self.accountName = accountName
    }

    public func folder(_ path: String) -> String {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        return url.path == home.resolvingSymlinksInPath().path ? "~" : abbreviateHome(url, home: home.resolvingSymlinksInPath())
    }

    public func account(_ id: String?) -> String { id.map(accountName) ?? "any" }

    /// The prompt's first line, cut to `limit` characters.
    public static func oneLine(_ text: String, limit: Int) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }

    public func outcome(_ outcome: AskOutcome) -> String {
        switch outcome {
        case .ok: "OK"
        case .done: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case .didntStart: "Didn't start"
        }
    }

    public func what(_ what: AskWhat, limit: Int = 48) -> String {
        switch what {
        case .startWindow(let group): Self.started(group)
        case .prompt(let text, let directory): "\(Self.oneLine(text, limit: limit)) in \(folder(directory))"
        }
    }

    /// `Started the 5h window`, with the quota group after a dot where there is one.
    public static func started(_ group: String?) -> String {
        "Started the 5h window" + (group.map { " · \($0)" } ?? "")
    }

    /// `Today 12:02`, `Yesterday 09:40`, `Dec 19 09:40`.
    public func time(_ date: Date) -> String {
        let clock = Self.clock.string(from: date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return "Today \(clock)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday \(clock)" }
        return "\(Self.day.string(from: date, calendar: calendar)) \(clock)"
    }

    /// `left queue`: a table, or a line saying the queue is empty.
    public func queueTable(_ queue: [QueuedAsk]) -> String {
        guard !queue.isEmpty else { return "No tasks waiting" }
        let rows = queue.enumerated().map { index, queued in
            [String(index + 1), Self.oneLine(queued.task.prompt, limit: 48), account(queued.task.account), folder(queued.task.directory),
             queued.task.repeats ? "repeat" : "once", String(queued.task.runs)]
        }
        return Self.table(header: ["#", "TASK", "ACCOUNT", "FOLDER", "REPEAT", "RUNS"], rows: rows, rightAligned: [0, 5])
    }

    /// `left queue log`: newest first, numbered from 1.
    public func logTable(_ entries: [AskLogEntry]) -> String {
        guard !entries.isEmpty else { return "Nothing sent in the last 7 days" }
        let rows = entries.reversed().enumerated().map { index, entry in
            [String(index + 1), time(entry.t), account(entry.account), what(entry.what), outcome(entry.outcome)]
        }
        return Self.table(header: ["#", "TIME", "ACCOUNT", "SENT", "RESULT"], rows: rows, rightAligned: [0])
    }

    /// `left queue log N`: the entry with its whole reply.
    public func logDetail(_ entry: AskLogEntry) -> String {
        var lines = ["\(time(entry.t)) · \(account(entry.account)) · \(outcome(entry.outcome))"]
        switch entry.what {
        case .startWindow(let group): lines.append(Self.started(group))
        case .prompt(let text, let directory): lines += ["Folder: \(folder(directory))", "Prompt: \(text)"]
        }
        if let reply = entry.reply, !reply.isEmpty { lines += ["", reply] }
        return lines.joined(separator: "\n")
    }

    /// The line under `left queue`.
    public func status(enabled: Bool, nextCheck: Date?) -> String {
        guard enabled else { return "Auto Asking is off — turn it on in Settings" }
        guard let nextCheck, nextCheck > now else { return "Auto Asking is on · Left is not running" }
        return "Auto Asking is on · next check in \(Self.minutes(until: nextCheck, from: now))"
    }

    /// `6m`, or `1h 5m`.
    public static func minutes(until date: Date, from now: Date) -> String {
        let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    private static func table(header: [String], rows: [[String]], rightAligned: Set<Int>) -> String {
        let all = [header] + rows
        let widths = header.indices.map { column in all.map { $0[column].count }.max() ?? 0 }
        return all.map { row in
            row.enumerated().map { column, cell in
                let pad = String(repeating: " ", count: widths[column] - cell.count)
                return rightAligned.contains(column) ? pad + cell : cell + pad
            }.joined(separator: "  ").trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }

    private static let clock = DateFormatter.pattern("HH:mm")
    private static let day = DateFormatter.pattern("MMM d")
}

private extension DateFormatter {
    static func pattern(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    func string(from date: Date, calendar: Calendar) -> String {
        timeZone = calendar.timeZone
        return string(from: date)
    }
}
