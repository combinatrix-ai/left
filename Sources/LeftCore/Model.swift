import Foundation

/// The CLI a quota comes from. Every fetch goes through the provider's own CLI and its sign-in;
/// left never reads or stores credentials.
public enum ProviderKind: String, Codable, Sendable, CaseIterable {
    case claude
    case codex
    case antigravity
}

/// Stable identity of one signed-in account: provider plus the config directory handed to its CLI
/// (`CLAUDE_CONFIG_DIR` / `CODEX_HOME`). `nil` directory means the CLI's default.
public struct AccountID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let kind: ProviderKind
    public let dir: String?

    public init(kind: ProviderKind, dir: String?) {
        self.kind = kind
        self.dir = dir
    }

    public var description: String { dir.map { "\(kind.rawValue):\($0)" } ?? kind.rawValue }
}

/// How long a window lasts. Drives labels, classification and sorting.
public enum WindowSpan: Hashable, Codable, Sendable {
    case fiveHour
    case week
    case month
}

/// Where a window stands right now.
public enum WindowState: Hashable, Codable, Sendable {
    /// Counting down; `resetsAt` is nil only when the provider did not say.
    case active(remainingPercent: Double, resetsAt: Date?)
    /// The window has not started (nothing used yet), so it has no reset time.
    case unused
    /// The provider suspended this window, e.g. Antigravity's 5h window while its weekly one is exhausted.
    case disabled(reason: String)
}

/// Money attached to a spend-capped window (Claude Enterprise monthly limit).
public struct Spend: Hashable, Codable, Sendable {
    public let used: Decimal
    public let limit: Decimal?
    public let currency: String

    public init(used: Decimal, limit: Decimal?, currency: String) {
        self.used = used
        self.limit = limit
        self.currency = currency
    }
}

/// One quota window of one account.
public struct QuotaWindow: Hashable, Codable, Sendable, Identifiable {
    /// Stable within an account across fetches, e.g. `5h`, `week`, `month`, `gemini-week`.
    public let id: String
    public let span: WindowSpan
    /// Model family for providers that meter groups separately (Antigravity "Gemini", "Claude and GPT").
    public let group: String?
    public let state: WindowState
    public let spend: Spend?

    public init(id: String, span: WindowSpan, group: String? = nil, state: WindowState, spend: Spend? = nil) {
        self.id = id
        self.span = span
        self.group = group
        self.state = state
        self.spend = spend
    }

    /// Percent left for ranking and display: `unused` windows are full, `disabled` ones have no value.
    public var remainingPercent: Double? {
        switch state {
        case .active(let percent, _): percent
        case .unused: 100
        case .disabled: nil
        }
    }

    public var resetsAt: Date? {
        if case .active(_, let date) = state { date } else { nil }
    }

    /// True while something is left to spend, judged at display precision (0.4% shows as 0%).
    public var hasQuotaLeft: Bool {
        if case .active(let percent, _) = state { percent >= 0.5 } else { false }
    }
}

/// A Codex "rate limit reset" credit. Shown and reminded about; left never consumes it.
public struct ResetCredit: Hashable, Codable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let grantedAt: Date?
    public let expiresAt: Date?

    public init(id: String, title: String, grantedAt: Date?, expiresAt: Date?) {
        self.id = id
        self.title = title
        self.grantedAt = grantedAt
        self.expiresAt = expiresAt
    }
}

/// Why an account could not be read. Each case maps to what the user should do.
public enum FetchFailure: Hashable, Codable, Sendable {
    /// Sign-in expired or missing; `command` is what to run in a terminal.
    case needsLogin(command: String)
    case cliMissing(name: String)
    case timedOut
    /// A configured folder that is gone, so there is nothing to ask the CLI about.
    case folderMissing(path: String)
    case unexpected(message: String)
}

/// Subscription vs Enterprise is derived from the window shape, never configured:
/// an account whose only windows are monthly spend caps is Enterprise.
public enum AccountCategory: String, Codable, Sendable {
    case subscription
    case enterprise
}

public enum AccountStatus: Hashable, Codable, Sendable {
    case ok(plan: String?, windows: [QuotaWindow], credits: [ResetCredit])
    case failed(FetchFailure)

    /// Derived from the windows, never configured. Failed accounts have no category.
    public var category: AccountCategory? {
        guard case .ok(_, let windows, _) = self else { return nil }
        let monthlyOnly = !windows.isEmpty && windows.allSatisfy { $0.span == .month }
        return monthlyOnly ? .enterprise : .subscription
    }
}

public struct AccountSnapshot: Hashable, Codable, Sendable {
    public let account: AccountID
    public let fetchedAt: Date
    public let status: AccountStatus

    public init(account: AccountID, fetchedAt: Date, status: AccountStatus) {
        self.account = account
        self.fetchedAt = fetchedAt
        self.status = status
    }
}

/// Everything one refresh produced. This is the shape `left --json`, the cache and the app share.
public struct Snapshot: Hashable, Codable, Sendable {
    public let checkedAt: Date
    public let accounts: [AccountSnapshot]

    public init(checkedAt: Date, accounts: [AccountSnapshot]) {
        self.checkedAt = checkedAt
        self.accounts = accounts
    }
}
