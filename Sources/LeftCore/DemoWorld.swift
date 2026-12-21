import Foundation

/// The made-up accounts behind `Left --demo-mode`: fictional profiles whose windows are all anchored to `now`,
/// so a screenshot looks the same whenever it is taken. Nothing here reads a directory, a credential or the network.
public struct DemoWorld: Sendable {
    /// Which accounts the demo holds.
    public enum Cast: String, Sendable {
        /// Six profiles covering every kind of account and window, for looking at the whole app.
        case full
        /// Three personal plans, one per provider and one per state (about to be lost, behind, spent): the product site's screenshot.
        case site
    }

    public let cast: Cast
    public let config: Config
    /// What discovery would have found; the app uses it instead of scanning the real home folder.
    public let discovered: [AccountID]
    public let snapshot: Snapshot

    public static let claudePersonal = AccountID(kind: .claude, dir: nil)
    public static let codexPersonal = AccountID(kind: .codex, dir: nil)
    public static let antigravity = AccountID(kind: .antigravity, dir: nil)
    public static let acmeTeam = AccountID(kind: .claude, dir: "~/.claude-acme")
    public static let acmeEnterprise = AccountID(kind: .claude, dir: "~/.claude-acme-enterprise")
    public static let globexCodex = AccountID(kind: .codex, dir: "~/.codex-globex")

    /// What the settings window shows as the config path, whatever the temp file it really writes to.
    public static let displayedConfigPath = "~/.config/left/config.json"

    /// A scratch folder that belongs to one run, never the real config, cache, history or ledger.
    public static func paths(in root: URL) -> LeftPaths {
        LeftPaths(
            config: root.appendingPathComponent("config.json"), cache: root.appendingPathComponent("cache/usage.json"),
            historyDirectory: root.appendingPathComponent("history"), notifications: root.appendingPathComponent("notifications.json"),
            asks: root.appendingPathComponent("asks"))
    }

    public static func make(now: Date, cast: Cast = .full) -> DemoWorld {
        let profiles = profiles(of: cast)
        var config = Config()
        config.accounts = profiles.map {
            AccountConfig(id: $0.id.description, key: $0.key, title: $0.inTitle ? .min : .off, name: $0.name, color: $0.color)
        }
        config.autoAsking.enabled = true
        config.autoAsking.rules = [
            .startWindows,
            AskRule(when: .time(hour: 7, minute: 10, days: .weekdays), from: .account(codexPersonal.description),
                    send: .prompt("Summarize yesterday's commits", directory: "~/repos/left")),
            AskRule(enabled: false, when: .wasting, from: .anyWithSpare, send: .nextTask(ifEmpty: .nothing)),
        ]
        return DemoWorld(cast: cast, config: config, discovered: profiles.map(\.id), snapshot: makeSnapshot(now: now, cast: cast))
    }

    /// The same accounts with every time re-anchored to a later `now`.
    public func reanchored(to now: Date) -> Snapshot { Self.makeSnapshot(now: now, cast: cast) }

    // MARK: Profiles

    private struct Profile {
        let id: AccountID
        let name: String?
        let key: String
        let color: String?
        let inTitle: Bool
    }

    private static func profiles(of cast: Cast) -> [Profile] {
        switch cast {
        case .full: [
            Profile(id: claudePersonal, name: "Personal Claude", key: "C", color: nil, inTitle: true),
            Profile(id: codexPersonal, name: "Personal Codex", key: "X", color: nil, inTitle: true),
            Profile(id: antigravity, name: "Personal Antigravity", key: "G", color: nil, inTitle: false),
            Profile(id: acmeTeam, name: "Acme Claude Team", key: "A", color: "#8E4EC6", inTitle: true),
            Profile(id: acmeEnterprise, name: "Acme Claude Enterprise", key: "E", color: "#8E4EC6", inTitle: false),
            Profile(id: globexCodex, name: "Globex Codex Enterprise", key: "H", color: "#2A9D8F", inTitle: false),
        ]
        case .site: [
            Profile(id: claudePersonal, name: "Claude", key: "C", color: nil, inTitle: true),
            Profile(id: codexPersonal, name: "Codex", key: "X", color: nil, inTitle: true),
            Profile(id: antigravity, name: "Antigravity", key: "G", color: nil, inTitle: true),
        ]
        }
    }

    // MARK: Windows

    private static func makeSnapshot(now: Date, cast: Cast) -> Snapshot {
        let hour: TimeInterval = 3600
        let day: TimeInterval = 24 * hour
        func window(_ id: String, _ span: WindowSpan, _ remaining: Double, in seconds: TimeInterval, group: String? = nil) -> QuotaWindow {
            QuotaWindow(id: id, span: span, group: group, state: .active(remainingPercent: remaining, resetsAt: now.addingTimeInterval(seconds)))
        }
        let monthEnd = startOfNextMonthUTC(after: now)
        func month(used: Decimal, limit: Decimal, currency: String) -> QuotaWindow {
            let remaining = NSDecimalNumber(decimal: (limit - used) / limit * 100).doubleValue
            return QuotaWindow(
                id: "month", span: .month, state: .active(remainingPercent: remaining, resetsAt: monthEnd),
                spend: Spend(used: used, limit: limit, currency: currency))
        }
        let credit = ResetCredit(
            id: "demo-reset-credit", title: "Rate limit reset", grantedAt: now.addingTimeInterval(-3 * day), expiresAt: now.addingTimeInterval(9 * day))
        let spentGroup = [
            QuotaWindow(id: "cgpt-5h", span: .fiveHour, group: "Claude and GPT", state: .disabled(reason: "suspended by provider")),
            window("cgpt-week", .week, 0, in: 2 * day + 7 * hour, group: "Claude and GPT"),
        ]
        let statuses: [(AccountID, AccountStatus)]
        switch cast {
        // Remaining minus the share of the week still ahead is what goes unused: 41, 24 and 9 points here.
        // Codex is inside the last 15% of its week, so its surplus is about to be lost.
        case .site: statuses = [
            (codexPersonal, .ok(plan: "pro", windows: [
                window("5h", .fiveHour, 64, in: 2 * hour + 50 * 60), window("week", .week, 53, in: 20 * hour + 30 * 60),
            ], credits: [])),
            (claudePersonal, .ok(plan: "max", windows: [
                window("5h", .fiveHour, 72, in: 2 * hour + 10 * 60), window("week", .week, 69, in: 3 * day + 4 * hour),
            ], credits: [])),
            (antigravity, .ok(plan: "pro", windows: [
                window("gemini-5h", .fiveHour, 80, in: 3 * hour, group: "Gemini"),
                window("gemini-week", .week, 67, in: 4 * day + hour, group: "Gemini"),
            ] + spentGroup, credits: [])),
        ]
        case .full: statuses = [
            (claudePersonal, .ok(plan: "max", windows: [
                window("5h", .fiveHour, 72, in: 2 * hour + 10 * 60), window("week", .week, 58, in: 3 * day + 4 * hour),
            ], credits: [])),
            (codexPersonal, .ok(plan: "plus", windows: [
                window("5h", .fiveHour, 91, in: 4 * hour + 20 * 60), window("week", .week, 47, in: 4 * day + 6 * hour),
            ], credits: [credit])),
            (antigravity, .ok(plan: nil, windows: [
                window("gemini-5h", .fiveHour, 80, in: 3 * hour, group: "Gemini"),
                window("gemini-week", .week, 62, in: 4 * day + hour, group: "Gemini"),
            ] + spentGroup, credits: [])),
            (acmeTeam, .ok(plan: "team", windows: [
                window("5h", .fiveHour, 55, in: hour + 40 * 60), window("week", .week, 16, in: 2 * day + 20 * hour),
            ], credits: [])),
            (acmeEnterprise, .ok(plan: "enterprise", windows: [month(used: 116, limit: 400, currency: "USD")], credits: [])),
            (globexCodex, .ok(plan: "business", windows: [month(used: 1260, limit: 3000, currency: "credits")], credits: [])),
        ]
        }
        return Snapshot(checkedAt: now, accounts: statuses.map { AccountSnapshot(account: $0.0, fetchedAt: now, status: $0.1) })
    }

    private static func startOfNextMonthUTC(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date))!
        return calendar.date(byAdding: .month, value: 1, to: start)!
    }
}

extension DemoWorld {
    /// A queue and a run log to photograph the Auto Asking tab. Nothing is ever sent from them.
    public static func askSeed(now: Date, home: URL) -> (tasks: [AskTask], log: [AskLogEntry]) {
        let left = home.appendingPathComponent("repos/left").path
        let tasks = [
            AskTask(prompt: "Review the open PRs and list what blocks each one", directory: left, createdAt: now),
            AskTask(prompt: "Find flaky tests from the last 20 CI runs", directory: left, account: claudePersonal.description, createdAt: now),
            AskTask(prompt: "Pick one TODO in the code and open a PR for it", directory: left, repeats: true, runs: 4, createdAt: now),
        ]
        func entry(_ hoursAgo: Double, _ account: AccountID, _ what: AskWhat, _ outcome: AskOutcome, _ reply: String? = nil) -> AskLogEntry {
            AskLogEntry(t: now.addingTimeInterval(-hoursAgo * 3600), account: account.description, what: what, outcome: outcome, reply: reply)
        }
        let log = [
            entry(26, antigravity, .startWindow(group: "Claude and GPT"), .didntStart),
            entry(5.2, claudePersonal, .startWindow(group: nil), .ok),
            entry(5, codexPersonal, .prompt("Summarize yesterday's commits", directory: left), .done,
                  "Yesterday: 6 commits. The parser now keeps trailing lines, the settings window gained a tab, and two tests were renamed."),
            entry(3, claudePersonal, .prompt("Fix the failing snapshot test", directory: left), .stopped,
                  "Auto mode blocked `git push --force` and the task stopped before changing anything."),
            entry(0.5, claudePersonal, .startWindow(group: nil), .ok),
        ]
        return (tasks, log)
    }
}
