import CryptoKit
import Foundation

/// Where left keeps things. Injectable so tests and a sandboxed app can point elsewhere.
public struct LeftPaths: Sendable {
    public var config: URL
    public var cache: URL
    public var historyDirectory: URL
    public var notifications: URL
    /// The Auto Ask queue, run log and state.
    public var asks: URL

    public init(config: URL, cache: URL, historyDirectory: URL, notifications: URL? = nil, asks: URL? = nil) {
        self.config = config
        self.cache = cache
        self.historyDirectory = historyDirectory
        self.notifications = notifications ?? historyDirectory.deletingLastPathComponent().appendingPathComponent("notifications.json")
        self.asks = asks ?? historyDirectory.deletingLastPathComponent().appendingPathComponent("asks")
    }

    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> LeftPaths {
        LeftPaths(
            config: Config.defaultURL(home: home),
            cache: home.appendingPathComponent(".cache/left/usage.json"),
            historyDirectory: home.appendingPathComponent("Library/Application Support/left/history"))
    }
}

public enum LeftJSON {
    /// Set on an encoder's `userInfo` to a `Date` to add `pace` to each window that has one.
    public static let paceClock = CodingUserInfoKey(rawValue: "left.paceClock")!

    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

public struct SnapshotCache: Sendable {
    public static let maxAge: TimeInterval = 60
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> Snapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? LeftJSON.decoder.decode(Snapshot.self, from: data)
    }

    /// The cached snapshot if it is fresh and covers every requested account, restricted to them.
    public func fresh(for accounts: [AccountID], now: Date) -> Snapshot? {
        guard let cached = load(), now.timeIntervalSince(cached.checkedAt) < Self.maxAge else { return nil }
        let byAccount = Dictionary(cached.accounts.map { ($0.account, $0) }, uniquingKeysWith: { first, _ in first })
        let covered = accounts.compactMap { byAccount[$0] }
        return covered.count == accounts.count ? Snapshot(checkedAt: cached.checkedAt, accounts: covered) : nil
    }

    public func save(_ snapshot: Snapshot) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try LeftJSON.encoder().encode(snapshot).write(to: url, options: .atomic)
    }
}

/// One reading of one window, as a line of `<provider>-<digest>.jsonl`:
/// `{"t":"2026-12-19T12:55:03Z","window":"week","remaining":65,"resetsAt":"2026-12-23T01:50:04Z"}`
public struct HistoryRecord: Codable, Equatable, Sendable {
    public let t: Date
    public let window: String
    public let remaining: Double
    public let resetsAt: Date?

    public init(t: Date, window: String, remaining: Double, resetsAt: Date?) {
        self.t = t
        self.window = window
        self.remaining = remaining
        self.resetsAt = resetsAt
    }

    /// Percent used, the graph's y axis.
    public var used: Double { 100 - remaining }
}

/// How one fetch of an account ended, as a line of `<provider>-<digest>.jsonl`:
/// `{"t":"2026-12-19T13:10:00Z","status":"timedOut"}`. Lets a graph tell a gap from a failure.
public enum FetchOutcome: String, Codable, Sendable, CaseIterable {
    case ok, needsLogin, cliMissing, timedOut, folderMissing, unexpected
}

extension AccountStatus {
    public var outcome: FetchOutcome {
        switch self {
        case .ok: .ok
        case .failed(.needsLogin): .needsLogin
        case .failed(.cliMissing): .cliMissing
        case .failed(.timedOut): .timedOut
        case .failed(.folderMissing): .folderMissing
        case .failed(.unexpected): .unexpected
        }
    }
}

public struct HistoryOutcome: Codable, Equatable, Sendable {
    public let t: Date
    public let status: FetchOutcome

    public init(t: Date, status: FetchOutcome) {
        self.t = t
        self.status = status
    }
}

/// The plan an account was on from `t`, as a line of `plans/<provider>-<digest>.jsonl`:
/// `{"plan":"pro","t":"2026-12-28T04:18:00Z"}`. Logged when left first sees the plan and when it changes.
public struct HistoryPlan: Codable, Equatable, Sendable {
    public let t: Date
    public let plan: String

    public init(t: Date, plan: String) {
        self.t = t
        self.plan = plan
    }
}

/// One line of an account's history: a window reading, a fetch outcome, or a plan. Lines with a `status` key
/// are outcomes and lines with a `plan` key are plans; every other line is a reading, so older files still load.
public enum HistoryEntry: Codable, Equatable, Sendable {
    case sample(HistoryRecord)
    case outcome(HistoryOutcome)
    case plan(HistoryPlan)

    public var t: Date {
        switch self {
        case .sample(let record): record.t
        case .outcome(let outcome): outcome.t
        case .plan(let plan): plan.t
        }
    }

    private enum Keys: String, CodingKey { case status, plan }

    public init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: Keys.self)
        if keys.contains(.status) {
            self = .outcome(try HistoryOutcome(from: decoder))
        } else if keys.contains(.plan) {
            self = .plan(try HistoryPlan(from: decoder))
        } else {
            self = .sample(try HistoryRecord(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .sample(let record): try record.encode(to: encoder)
        case .outcome(let outcome): try outcome.encode(to: encoder)
        case .plan(let plan): try plan.encode(to: encoder)
        }
    }
}

/// The regular log of every account, one file per account. Each refresh appends a reading per window when
/// its value changed or `interval` has passed since that window's last reading, and the fetch outcome when it
/// changed or `interval` has passed since the last one. Lines older than `retention`
/// are dropped on write. Plans go to a file of their own, which is only ever appended to.
public struct HistoryStore: Sendable {
    public static let interval: TimeInterval = 15 * 60
    public static let retention: TimeInterval = 90 * 86400
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public func url(for account: AccountID) -> URL { directory.appendingPathComponent(Self.fileName(account)) }

    func plansURL(for account: AccountID) -> URL {
        directory.appendingPathComponent("plans").appendingPathComponent(Self.fileName(account))
    }

    /// A digest, because folder names can be long, differ only in case, or have no ASCII letters.
    private static func fileName(_ account: AccountID) -> String {
        let digest = SHA256.hash(data: Data(account.description.precomposedStringWithCanonicalMapping.utf8))
        return "\(account.kind.rawValue)-" + digest.map { String(format: "%02x", $0) }.joined() + ".jsonl"
    }

    /// The old file until the first `record` moves it.
    private func readingsURL(for account: AccountID) -> URL {
        let new = url(for: account), old = oldURL(for: account)
        return !FileManager.default.fileExists(atPath: new.path) && FileManager.default.fileExists(atPath: old.path) ? old : new
    }

    /// Where 0.2.0 and earlier kept the readings.
    func oldURL(for account: AccountID) -> URL {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        let name = String(account.description.map { allowed.contains($0) ? $0 : "_" })
        return directory.appendingPathComponent(name.drop { $0 == "." }.description + ".jsonl")
    }

    /// Every readable line, oldest first; a line that is neither shape is skipped.
    public func entries(_ account: AccountID) -> [HistoryEntry] {
        (read(readingsURL(for: account)) + plans(account).map(HistoryEntry.plan)).sorted { $0.t < $1.t }
    }

    private func read(_ file: URL) -> [HistoryEntry] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? LeftJSON.decoder.decode(HistoryEntry.self, from: Data($0.utf8)) }
    }

    public func load(_ account: AccountID) -> [HistoryRecord] {
        entries(account).compactMap { if case .sample(let record) = $0 { record } else { nil } }
    }

    public func outcomes(_ account: AccountID) -> [HistoryOutcome] {
        entries(account).compactMap { if case .outcome(let outcome) = $0 { outcome } else { nil } }
    }

    /// Every plan change, oldest first. The app and the CLI can both log the same change, so repeats are dropped.
    public func plans(_ account: AccountID) -> [HistoryPlan] {
        read(plansURL(for: account)).sorted { $0.t < $1.t }.reduce(into: []) { plans, entry in
            if case .plan(let plan) = entry, plan.plan != plans.last?.plan { plans.append(plan) }
        }
    }

    /// Logs one fetch: the outcome, and when it succeeded a changed plan and a reading per window.
    public func record(_ account: AccountID, status: AccountStatus, at now: Date) throws {
        // A failed move throws before anything is written: a new file would hide the old one for good.
        let current = readingsURL(for: account)
        if current != url(for: account) { try FileManager.default.moveItem(at: current, to: url(for: account)) }
        let existing = read(url(for: account))
        let cutoff = now.addingTimeInterval(-Self.retention)
        let kept = existing.filter { $0.t >= cutoff }

        var lastSample: [String: HistoryRecord] = [:]
        var lastOutcome: HistoryOutcome?
        for entry in kept {
            switch entry {
            case .sample(let record): lastSample[record.window] = record
            case .outcome(let outcome): lastOutcome = outcome
            case .plan: break
            }
        }

        var added: [HistoryEntry] = []
        let outcome = status.outcome
        if lastOutcome.map({ $0.status != outcome || now.timeIntervalSince($0.t) >= Self.interval }) ?? true {
            added.append(.outcome(HistoryOutcome(t: now, status: outcome)))
        }
        if case .ok(_, let windows, _) = status {
            for window in windows {
                guard let remaining = window.remainingPercent else { continue }
                if let last = lastSample[window.id], !Self.changed(last, remaining: remaining, resetsAt: window.resetsAt),
                   now.timeIntervalSince(last.t) < Self.interval { continue }
                added.append(.sample(HistoryRecord(t: now, window: window.id, remaining: remaining, resetsAt: window.resetsAt)))
            }
        }

        if kept.count != existing.count {
            try write(kept + added, to: account)
        } else if !added.isEmpty {
            try append(added, to: url(for: account))
        }
        // Last, so a plan file that cannot be written never costs a reading.
        if case .ok(let plan?, _, _) = status, plan != plans(account).last?.plan {
            try append([.plan(HistoryPlan(t: now, plan: plan))], to: plansURL(for: account))
        }
    }

    /// A new reading is due when the value moved, or the window moved to another cycle (a reset).
    private static func changed(_ last: HistoryRecord, remaining: Double, resetsAt: Date?) -> Bool {
        if abs(last.remaining - remaining) >= 0.05 { return true }
        switch (last.resetsAt, resetsAt) {
        case (nil, nil): return false
        case (let a?, let b?): return abs(a.timeIntervalSince(b)) > 3600
        default: return true
        }
    }

    private func lines(_ entries: [HistoryEntry]) throws -> String {
        let encoder = LeftJSON.encoder()
        return try entries.map { String(decoding: try encoder.encode($0), as: UTF8.self) + "\n" }.joined()
    }

    private func write(_ entries: [HistoryEntry], to account: AccountID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(try lines(entries).utf8).write(to: url(for: account), options: .atomic)
    }

    /// The app and the CLI can append at the same time, so the system picks the offset (`O_APPEND`).
    private func append(_ entries: [HistoryEntry], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(file.path, O_RDWR | O_CREAT | O_APPEND | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var text = try lines(entries)
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data("\n".utf8) { text = "\n" + text }
        }
        try handle.write(contentsOf: Data(text.utf8))
    }
}

public enum Refresher {
    /// Returns the cached snapshot when it is fresh, otherwise fetches every account concurrently,
    /// then caches the result and logs it in the history. A failing or slow account only fails itself.
    public static func snapshot(
        accounts: [AccountID], fetcher: some AccountFetcher, paths: LeftPaths,
        forceRefresh: Bool, perAccountTimeout: Double = 90, now: Date = Date()
    ) async -> Snapshot {
        let cache = SnapshotCache(url: paths.cache)
        if !forceRefresh, let cached = cache.fresh(for: accounts, now: now) { return cached }

        let fetched = await withTaskGroup(of: (Int, AccountSnapshot).self) { group in
            for (index, account) in accounts.enumerated() {
                group.addTask {
                    let status = await withTimeout(seconds: perAccountTimeout) { await fetcher.fetch(account) } ?? .failed(.timedOut)
                    return (index, AccountSnapshot(account: account, fetchedAt: Date(), status: status))
                }
            }
            return await group.reduce(into: [(Int, AccountSnapshot)]()) { $0.append($1) }
        }
        let snapshot = Snapshot(checkedAt: now, accounts: fetched.sorted { $0.0 < $1.0 }.map(\.1))
        try? cache.save(snapshot)
        let history = HistoryStore(directory: paths.historyDirectory)
        for entry in snapshot.accounts { try? history.record(entry.account, status: entry.status, at: now) }
        return snapshot
    }
}
