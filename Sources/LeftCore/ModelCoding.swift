import Foundation

// Hand-written JSON shapes, so `left --json` reads like documentation. The cache uses the same coding,
// so what is printed is exactly what round-trips.

extension WindowSpan {
    fileprivate var wire: String {
        switch self {
        case .fiveHour: "5h"
        case .week: "week"
        case .month: "month"
        }
    }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        switch text {
        case "5h": self = .fiveHour
        case "week": self = .week
        case "month": self = .month
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown span '\(text)'"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wire)
    }
}

extension WindowState {
    private enum Keys: String, CodingKey { case state, remainingPercent, resetsAt, reason }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .state) {
        case "active":
            self = .active(
                remainingPercent: try c.decode(Double.self, forKey: .remainingPercent),
                resetsAt: try c.decodeIfPresent(Date.self, forKey: .resetsAt))
        case "unused": self = .unused
        case "disabled": self = .disabled(reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "")
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .state, in: c, debugDescription: "unknown state '\(other)'")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .active(let percent, let resetsAt):
            try c.encode("active", forKey: .state)
            try c.encode(percent, forKey: .remainingPercent)
            try c.encodeIfPresent(resetsAt, forKey: .resetsAt)
        case .unused:
            try c.encode("unused", forKey: .state)
        case .disabled(let reason):
            try c.encode("disabled", forKey: .state)
            try c.encode(reason, forKey: .reason)
        }
    }
}

extension QuotaWindow {
    private enum Keys: String, CodingKey { case id, span, group, spend, pace }
    private enum PaceKeys: String, CodingKey { case perDay, surplus }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id), span: try c.decode(WindowSpan.self, forKey: .span),
            group: try c.decodeIfPresent(String.self, forKey: .group), state: try WindowState(from: decoder),
            spend: try c.decodeIfPresent(Spend.self, forKey: .spend))
    }

    /// The state's fields sit next to `id` and `span` instead of in a nested object.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id)
        try c.encode(span, forKey: .span)
        try c.encodeIfPresent(group, forKey: .group)
        try state.encode(to: encoder)
        try c.encodeIfPresent(spend, forKey: .spend)
        // Only `left --json` sets the clock; the cache never stores a pace that would go stale.
        if let now = encoder.userInfo[LeftJSON.paceClock] as? Date, let pace = Pace(self, now: now) {
            var nested = c.nestedContainer(keyedBy: PaceKeys.self, forKey: .pace)
            try nested.encode(pace.perDay, forKey: .perDay)
            try nested.encode(pace.surplus, forKey: .surplus)
        }
    }
}

extension FetchFailure {
    private enum Keys: String, CodingKey { case kind, command, name, message, path }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "needsLogin": self = .needsLogin(command: try c.decode(String.self, forKey: .command))
        case "cliMissing": self = .cliMissing(name: try c.decode(String.self, forKey: .name))
        case "timedOut": self = .timedOut
        case "folderMissing": self = .folderMissing(path: try c.decode(String.self, forKey: .path))
        case "unexpected": self = .unexpected(message: try c.decode(String.self, forKey: .message))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown failure '\(other)'")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .needsLogin(let command):
            try c.encode("needsLogin", forKey: .kind)
            try c.encode(command, forKey: .command)
        case .cliMissing(let name):
            try c.encode("cliMissing", forKey: .kind)
            try c.encode(name, forKey: .name)
        case .timedOut:
            try c.encode("timedOut", forKey: .kind)
        case .folderMissing(let path):
            try c.encode("folderMissing", forKey: .kind)
            try c.encode(path, forKey: .path)
        case .unexpected(let message):
            try c.encode("unexpected", forKey: .kind)
            try c.encode(message, forKey: .message)
        }
    }
}

extension AccountStatus {
    private enum Keys: String, CodingKey { case status, plan, windows, credits, failure }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .status) {
        case "ok":
            self = .ok(
                plan: try c.decodeIfPresent(String.self, forKey: .plan),
                windows: try c.decode([QuotaWindow].self, forKey: .windows),
                credits: try c.decodeIfPresent([ResetCredit].self, forKey: .credits) ?? [])
        case "failed": self = .failed(try c.decode(FetchFailure.self, forKey: .failure))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .status, in: c, debugDescription: "unknown status '\(other)'")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .ok(let plan, let windows, let credits):
            try c.encode("ok", forKey: .status)
            try c.encodeIfPresent(plan, forKey: .plan)
            try c.encode(windows, forKey: .windows)
            if !credits.isEmpty { try c.encode(credits, forKey: .credits) }
        case .failed(let failure):
            try c.encode("failed", forKey: .status)
            try c.encode(failure, forKey: .failure)
        }
    }
}

extension AccountSnapshot {
    private enum Keys: String, CodingKey { case account, fetchedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(
            account: try c.decode(AccountID.self, forKey: .account), fetchedAt: try c.decode(Date.self, forKey: .fetchedAt),
            status: try AccountStatus(from: decoder))
    }

    /// `{"account":…,"fetchedAt":…,"status":"ok","plan":…,"windows":[…]}`: the status fields are flattened.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(account, forKey: .account)
        try c.encode(fetchedAt, forKey: .fetchedAt)
        try status.encode(to: encoder)
    }
}
