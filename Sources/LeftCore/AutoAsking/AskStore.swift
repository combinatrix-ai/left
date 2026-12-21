import Foundation

/// What a window-starting "hi" is for: an account, and for Antigravity one of its quota groups.
/// An account without groups has `group == nil`, and its key is the bare account id, as before groups existed.
public struct AskTarget: Hashable, Sendable {
    public let account: String
    public let group: String?

    public init(account: String, group: String? = nil) {
        self.account = account
        self.group = group
    }

    public var key: String { group.map { "\(account)|\($0)" } ?? account }

    /// The inverse of `key`, given the group stored beside it.
    init(key: String, group: String?) {
        self.group = group
        account = group.map { String(key.dropLast($0.count + 1)) } ?? key
    }
}

/// A queued task with the file it lives in. Position in the queue is the file name's order.
public struct QueuedAsk: Equatable, Sendable, Identifiable {
    public let task: AskTask
    public let file: URL
    public var id: UUID { task.id }
}

/// The queue: one file per task, `<sortKey>-<uuid>.json`, so the CLI and the app never rewrite a shared file.
/// Adding writes a new file, removing deletes one, and moving a task to the back gives it a new sort key.
public struct AskQueue: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// Top first.
    public func list() -> [QueuedAsk] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
        return names.compactMap { name in
            let file = directory.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: file), let task = try? LeftJSON.decoder.decode(AskTask.self, from: data) else { return nil }
            return QueuedAsk(task: task, file: file)
        }
    }

    /// Puts the task last and returns its position, counting from 1.
    @discardableResult
    public func add(_ task: AskTask, now: Date = Date()) throws -> Int {
        try write(task, to: fileURL(for: task, now: now))
        let queued = list()
        return queued.firstIndex { $0.id == task.id }.map { $0 + 1 } ?? queued.count
    }

    public func remove(_ queued: QueuedAsk) {
        try? FileManager.default.removeItem(at: queued.file)
    }

    public func clear() {
        for queued in list() { remove(queued) }
    }

    /// Rewrites a task that is still queued (the app does, after a run or an Once/Repeat change). A task removed
    /// meanwhile stays removed. `toBack` gives it a new sort key.
    public func update(_ queued: QueuedAsk, to task: AskTask, toBack: Bool = false, now: Date = Date()) throws {
        guard FileManager.default.fileExists(atPath: queued.file.path) else { return }
        if toBack {
            try write(task, to: fileURL(for: task, now: now))
            try FileManager.default.removeItem(at: queued.file)
        } else {
            try write(task, to: queued.file)
        }
    }

    private func fileURL(for task: AskTask, now: Date) -> URL {
        let key = String(format: "%015ld", Int(now.timeIntervalSince1970 * 1000))
        return directory.appendingPathComponent("\(key)-\(task.id.uuidString).json")
    }

    private func write(_ task: AskTask, to file: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try LeftJSON.encoder(pretty: true).encode(task).write(to: file, options: .atomic)
    }
}

/// The run log, one JSON line per entry, kept for seven days. Only the app writes it.
public struct AskLog: Sendable {
    public static let retention: TimeInterval = 7 * 86400
    public let url: URL

    public init(url: URL) { self.url = url }

    /// Oldest first; a line that cannot be read is skipped.
    public func entries() -> [AskLogEntry] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? LeftJSON.decoder.decode(AskLogEntry.self, from: Data($0.utf8)) }
    }

    /// Appends one entry and drops what is older than the retention.
    public func append(_ entry: AskLogEntry, now: Date) throws {
        let cutoff = now.addingTimeInterval(-Self.retention)
        let kept = entries().filter { $0.t >= cutoff } + [entry]
        let encoder = LeftJSON.encoder()
        let text = try kept.map { String(decoding: try encoder.encode($0), as: UTF8.self) + "\n" }.joined()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }
}

/// What the app remembers between checks. Owned by the app; the CLI only reads `nextCheck`.
public struct AskState: Codable, Equatable, Sendable {
    public struct Awaiting: Codable, Equatable, Sendable {
        public var ruleID: String
        public var sentAt: Date
        /// The quota group the "hi" was for; nil for an account without groups (and in files written before groups).
        public var group: String?

        public init(ruleID: String, sentAt: Date, group: String? = nil) {
            self.ruleID = ruleID
            self.sentAt = sentAt
            self.group = group
        }
    }

    /// The local day (`2026-12-21`) the counters below belong to.
    public var day = ""
    /// Messages sent today, per account id.
    public var sends: [String: Int] = [:]
    /// Time rules that already fired today.
    public var fired: Set<String> = []
    /// `ruleID|target key` pairs that sent a "hi" which did not start the window, until midnight.
    public var lockedOut: Set<String> = []
    /// Targets (by `AskTarget.key`) whose "hi" waits for the next reading to show whether the window started.
    public var awaiting: [String: Awaiting] = [:]
    public var nextCheck: Date?

    public init() {}

    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    public static func lockKey(rule: String, target: AskTarget) -> String { "\(rule)|\(target.key)" }

    /// Starts a new day's counters; a no-op during the same day.
    public func rolled(to day: String) -> AskState {
        guard self.day != day else { return self }
        var next = AskState()
        next.day = day
        next.awaiting = awaiting
        next.nextCheck = nextCheck
        return next
    }
}

public struct AskStateStore: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> AskState {
        guard let data = try? Data(contentsOf: url), let state = try? LeftJSON.decoder.decode(AskState.self, from: data) else { return AskState() }
        return state
    }

    public func save(_ state: AskState) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try LeftJSON.encoder(pretty: true).encode(state).write(to: url, options: .atomic)
    }
}

/// `asks/` under the app-support folder: `queue/`, `log.jsonl`, `state.json`.
public struct AskStore: Sendable {
    public let queue: AskQueue
    public let log: AskLog
    public let state: AskStateStore

    public init(directory: URL) {
        queue = AskQueue(directory: directory.appendingPathComponent("queue"))
        log = AskLog(url: directory.appendingPathComponent("log.jsonl"))
        state = AskStateStore(url: directory.appendingPathComponent("state.json"))
    }
}
