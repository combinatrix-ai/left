import Foundation

public enum LowLevel: String, Codable, Sendable { case warn, crit }
public enum ExpiryStage: String, Codable, Sendable { case oneDay, oneHour }

/// Something worth telling the user about. Pure data; delivery is the app's job.
public enum LeftEvent: Equatable, Sendable {
    case low(account: AccountID, window: String, level: LowLevel, remaining: Double, resetsAt: Date?)
    case exhausted(account: AccountID, window: String, resetsAt: Date?)
    case recovered(account: AccountID, window: String)
    /// Any window started a new cycle (its reset time passed), whether or not it was low.
    case reset(account: AccountID, window: String)
    case creditArrival(account: AccountID, title: String, expiresAt: Date?)
    case creditExpiry(account: AccountID, title: String, stage: ExpiryStage, expiresAt: Date)
    case needsLogin(account: AccountID, command: String)
}

/// Everything `evaluate` needs besides the snapshots.
public struct NotificationSettings: Sendable {
    public var toggles: NotificationConfig
    /// Only windows these accounts show in the menu are considered; hidden accounts never notify.
    public var accounts: [ResolvedAccount]
    public var warn: Double
    public var crit: Double

    public init(toggles: NotificationConfig, accounts: [ResolvedAccount], warn: Double, crit: Double) {
        self.toggles = toggles
        self.accounts = accounts
        self.warn = warn
        self.crit = crit
    }
}

extension Config {
    public func notificationSettings(resolved: [ResolvedAccount]) -> NotificationSettings {
        NotificationSettings(toggles: notifications, accounts: resolved, warn: display.warn, crit: display.crit)
    }
}

/// What has already been announced, so each thing is announced once. Persisted between runs.
public struct NotificationLedger: Codable, Equatable, Sendable {
    public struct WindowRecord: Codable, Equatable, Sendable {
        /// Window id plus `resetsAt` rounded to the hour.
        public var cycle: String
        public var resetsAt: Date?
        /// Levels reached in this cycle (`warn`, `crit`, `exhausted`), announced or not.
        public var reached: Set<String>
        /// True once a low/exhausted event was actually emitted this cycle; only then does a reset say "recovered".
        public var announced: Bool
    }

    /// False until the first evaluation has recorded the baseline.
    public var baselined = false
    public var windows: [String: WindowRecord] = [:]
    /// Credit ids seen per account. A missing account is recorded silently the first time.
    public var knownCredits: [String: Set<String>] = [:]
    /// `account|credit|stage` → the credit's expiry, kept until a day after it.
    public var creditStages: [String: Date] = [:]
    public var loginFailures: [String: Int] = [:]
    public var loginAnnounced: Set<String> = []

    public init() {}
}

public struct NotificationLedgerStore: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> NotificationLedger {
        guard let data = try? Data(contentsOf: url), let ledger = try? LeftJSON.decoder.decode(NotificationLedger.self, from: data)
        else { return NotificationLedger() }
        return ledger
    }

    public func save(_ ledger: NotificationLedger) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try LeftJSON.encoder(pretty: true).encode(ledger).write(to: url, options: .atomic)
    }
}

public enum NotificationEngine {
    /// Quota events are suppressed when the snapshot is older than this.
    public static let staleAfter: TimeInterval = 30 * 60
    static let expiryStages: [(ExpiryStage, TimeInterval)] = [(.oneHour, 3600), (.oneDay, 86400)]

    public static func evaluate(
        previous: Snapshot?, current: Snapshot, ledger: NotificationLedger, settings: NotificationSettings, now: Date
    ) -> ([LeftEvent], NotificationLedger) {
        var ledger = ledger
        var events: [LeftEvent] = []
        let isFirstRun = !ledger.baselined
        let isStale = now.timeIntervalSince(current.checkedAt) > staleAfter
        let isNewSnapshot = previous?.checkedAt != current.checkedAt
        let toggles = settings.toggles

        for entry in current.accounts {
            guard let account = settings.accounts.first(where: { $0.id == entry.account }), !account.hidden else { continue }
            let id = entry.account
            let accountKey = id.description

            switch entry.status {
            case .failed(let failure):
                // Other failures (timeouts, a missing CLI) neither count nor reset the streak.
                guard case .needsLogin(let command) = failure else { continue }
                if isNewSnapshot { ledger.loginFailures[accountKey, default: 0] += 1 }
                if ledger.loginFailures[accountKey, default: 0] >= 2, ledger.loginAnnounced.insert(accountKey).inserted, toggles.needsLogin {
                    events.append(.needsLogin(account: id, command: command))
                }

            case .ok(_, let windows, let credits):
                ledger.loginFailures[accountKey] = nil
                ledger.loginAnnounced.remove(accountKey)
                if !isStale {
                    let enterprise = entry.status.category == .enterprise
                    for window in windows where account.showsInDropdown(window.id) {
                        evaluate(window, of: account, critOnly: enterprise && toggles.enterpriseCritOnly,
                                 silent: isFirstRun, now: now, settings: settings, ledger: &ledger, events: &events)
                    }
                }
                evaluateCredits(credits, of: id, silent: isFirstRun, settings: settings, now: now, ledger: &ledger, events: &events)
            }
        }
        ledger.creditStages = ledger.creditStages.filter { $0.value > now.addingTimeInterval(-86400) }
        ledger.baselined = true
        return (events, ledger)
    }

    // MARK: Windows

    private static func evaluate(
        _ window: QuotaWindow, of account: ResolvedAccount, critOnly: Bool, silent: Bool, now: Date,
        settings: NotificationSettings, ledger: inout NotificationLedger, events: inout [LeftEvent]
    ) {
        let remaining: Double
        let resetsAt: Date?
        switch window.state {
        case .active(let percent, let date): (remaining, resetsAt) = (percent, date)
        case .unused: (remaining, resetsAt) = (100, nil)
        case .disabled: return
        }
        let toggles = settings.toggles
        let wants = window.span != .fiveHour || toggles.fiveHour
        let key = "\(account.id.description)|\(window.id)"
        let cycle = cycleKey(window.id, resetsAt)
        var recordIsNew = false
        var record = ledger.windows[key] ?? {
            recordIsNew = true
            return .init(cycle: cycle, resetsAt: resetsAt, reached: [], announced: false)
        }()

        // A reset time that merely wobbles across an hour boundary is still the same cycle.
        let jitter = record.resetsAt.flatMap { old in resetsAt.map { abs($0.timeIntervalSince(old)) < 1800 } } ?? false
        if record.cycle != cycle, !jitter {
            // Only a passed reset time is a reset; an unused window starting a cycle is not.
            let didReset = record.resetsAt.map { now >= $0.addingTimeInterval(-300) } ?? false
            if record.announced, wants, toggles.recovered, !silent {
                events.append(.recovered(account: account.id, window: window.id))
            } else if didReset, wants, toggles.reset, !silent {
                events.append(.reset(account: account.id, window: window.id))
            }
            record = .init(cycle: cycle, resetsAt: resetsAt, reached: [], announced: false)
        }

        var reached: [String] = []
        if remaining < settings.warn { reached.append("warn") }
        if remaining < settings.crit { reached.append("crit") }
        if remaining < 0.5 { reached.append("exhausted") }
        let fresh = Set(reached).subtracting(record.reached)
        record.reached.formUnion(reached)

        if !fresh.isEmpty, wants, !silent, !recordIsNew {
            let event: LeftEvent? =
                if fresh.contains("exhausted"), toggles.exhausted {
                    .exhausted(account: account.id, window: window.id, resetsAt: resetsAt)
                } else if fresh.contains("crit"), toggles.low {
                    .low(account: account.id, window: window.id, level: .crit, remaining: remaining, resetsAt: resetsAt)
                } else if fresh.contains("warn"), toggles.low, !critOnly {
                    .low(account: account.id, window: window.id, level: .warn, remaining: remaining, resetsAt: resetsAt)
                } else {
                    nil
                }
            if let event {
                events.append(event)
                record.announced = true
            }
        }
        ledger.windows[key] = record
    }

    static func cycleKey(_ windowID: String, _ resetsAt: Date?) -> String {
        guard let resetsAt else { return "\(windowID)|none" }
        return "\(windowID)|\(Int((resetsAt.timeIntervalSince1970 / 3600).rounded()))"
    }

    // MARK: Credits

    private static func evaluateCredits(
        _ credits: [ResetCredit], of account: AccountID, silent: Bool, settings: NotificationSettings, now: Date,
        ledger: inout NotificationLedger, events: inout [LeftEvent]
    ) {
        let toggles = settings.toggles
        let accountKey = account.description

        if let known = ledger.knownCredits[accountKey], !silent, toggles.creditArrival {
            for credit in credits where !known.contains(credit.id) {
                events.append(.creditArrival(account: account, title: credit.title, expiresAt: credit.expiresAt))
            }
        }
        ledger.knownCredits[accountKey, default: []].formUnion(credits.map(\.id))

        for credit in credits {
            guard let expiresAt = credit.expiresAt, expiresAt > now else { continue }
            let due = expiryStages.filter { now >= expiresAt.addingTimeInterval(-$0.1) }
            let fresh = due.filter { ledger.creditStages["\(accountKey)|\(credit.id)|\($0.0.rawValue)"] == nil }
            for (stage, _) in due { ledger.creditStages["\(accountKey)|\(credit.id)|\(stage.rawValue)"] = expiresAt }
            // Both stages can come due together (the Mac was asleep); say only the closer one.
            if let stage = fresh.first?.0, !silent, toggles.creditExpiry {
                events.append(.creditExpiry(account: account, title: credit.title, stage: stage, expiresAt: expiresAt))
            }
        }
    }

    // MARK: Timers

    /// Moments worth waking up for: window resets (every one with `allResets`, otherwise only windows that
    /// announced something, to say "recovered") and credit expiry stages not yet announced. Future dates only, soonest first.
    public static func nextTimedEvents(snapshot: Snapshot, ledger: NotificationLedger, now: Date, allResets: Bool = false) -> [Date] {
        var dates: Set<Date> = []
        for entry in snapshot.accounts {
            guard case .ok(_, let windows, let credits) = entry.status else { continue }
            let accountKey = entry.account.description
            for window in windows {
                guard let resetsAt = window.resetsAt, resetsAt > now,
                      let record = ledger.windows["\(accountKey)|\(window.id)"], allResets || record.announced else { continue }
                dates.insert(resetsAt)
            }
            for credit in credits {
                guard let expiresAt = credit.expiresAt else { continue }
                for (stage, interval) in expiryStages {
                    let moment = expiresAt.addingTimeInterval(-interval)
                    if moment > now, ledger.creditStages["\(accountKey)|\(credit.id)|\(stage.rawValue)"] == nil { dates.insert(moment) }
                }
            }
        }
        return dates.sorted()
    }

    // MARK: Wording

    /// One notification for everything one evaluation found.
    public static func summary(
        _ events: [LeftEvent], names: [AccountID: String] = [:], timeZone: TimeZone = .current
    ) -> (title: String, body: String) {
        let lines = events.map { line($0, names: names, timeZone: timeZone) }
        let title = events.count == 1 ? heading(events[0]) : "left: \(events.count) updates"
        let shown = lines.prefix(5)
        let more = lines.count > shown.count ? ["+\(lines.count - shown.count) more"] : []
        return (title, (Array(shown) + more).joined(separator: "\n"))
    }

    private static func heading(_ event: LeftEvent) -> String {
        switch event {
        case .low: "Quota running low"
        case .exhausted: "Quota used up"
        case .recovered: "Quota is back"
        case .reset: "Quota reset"
        case .creditArrival: "Reset credit received"
        case .creditExpiry: "Reset credit expiring"
        case .needsLogin: "Login needed"
        }
    }

    private static func line(_ event: LeftEvent, names: [AccountID: String], timeZone: TimeZone) -> String {
        func name(_ id: AccountID) -> String { names[id] ?? id.displayName }
        func at(_ date: Date?) -> String { date.map { " · resets \(TimeFormat.absolute($0, timeZone: timeZone))" } ?? "" }
        switch event {
        case .low(let account, let window, _, let remaining, let resetsAt):
            return "\(name(account)) \(window): \(Int(remaining.rounded()))% left\(at(resetsAt))"
        case .exhausted(let account, let window, let resetsAt):
            return "\(name(account)) \(window): used up\(at(resetsAt))"
        case .recovered(let account, let window):
            return "\(name(account)) \(window): reset, quota is back"
        case .reset(let account, let window):
            return "\(name(account)) \(window): reset"
        case .creditArrival(let account, let title, let expiresAt):
            return "\(name(account)): \(title)" + (expiresAt.map { " · expires \(TimeFormat.absolute($0, timeZone: timeZone))" } ?? "")
        case .creditExpiry(let account, let title, let stage, let expiresAt):
            let when = stage == .oneHour ? "in 1 hour" : "within a day"
            return "\(name(account)): \(title) expires \(when) (\(TimeFormat.absolute(expiresAt, timeZone: timeZone)))"
        case .needsLogin(let account, let command):
            return "\(name(account)): \(command)"
        }
    }
}
