import Foundation

public enum AskDays: String, Codable, Sendable, CaseIterable {
    case everyDay, weekdays, weekends

    func includes(weekday: Int) -> Bool {
        switch self {
        case .everyDay: true
        case .weekdays: (2...6).contains(weekday)
        case .weekends: weekday == 1 || weekday == 7
        }
    }
}

/// When a rule fires.
public enum AskTrigger: Hashable, Sendable {
    /// An account's 5h window has not started: send something so it does.
    case windowIdle
    /// Once per matching day, at the first check at or after the time.
    case time(hour: Int, minute: Int, days: AskDays)
    /// The account's row is yellow or orange: quota that will go unused at the current pace.
    case wasting
}

/// Which account a rule sends from. Accounts are stored as `AccountID.description`.
public enum AskSource: Hashable, Sendable {
    case account(String)
    case allWithFiveHour
    /// The one `Report.useNext` would spend from next.
    case anyWithSpare
}

public enum EmptyQueue: String, Codable, Sendable, CaseIterable { case hi, nothing }

/// What a rule sends.
public enum AskPayload: Hashable, Sendable {
    /// The cheapest message there is; it exists to start the window.
    case hi
    case nextTask(ifEmpty: EmptyQueue)
    /// The same prompt every time, run like a task in `directory`.
    case prompt(String, directory: String)
}

public struct AskRule: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var enabled: Bool
    public var when: AskTrigger
    public var from: AskSource
    public var send: AskPayload

    public init(id: String = UUID().uuidString, enabled: Bool = true, when: AskTrigger, from: AskSource, send: AskPayload) {
        self.id = id
        self.enabled = enabled
        self.when = when
        self.from = from
        self.send = send
    }

    /// The one rule a fresh config holds: start every 5h window that is not running.
    public static let startWindows = AskRule(id: "start-5h-windows", when: .windowIdle, from: .allWithFiveHour, send: .hi)
}

/// The `autoAsking` part of config.json. Off by default, and only the app's settings window turns it on.
public struct AutoAskingConfig: Codable, Equatable, Sendable {
    public var enabled = false
    public var rules: [AskRule] = [.startWindows]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        // A rule this version cannot read is dropped, not the whole config.
        rules = try c.decodeIfPresent([Lossy<AskRule>].self, forKey: .rules)?.compactMap(\.value) ?? [.startWindows]
    }
}

private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: Coding

private enum KindKeys: String, CodingKey { case kind, hour, minute, days, id, ifEmpty, text, directory, prompt, group }

extension AskTrigger: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KindKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "windowIdle": self = .windowIdle
        case "wasting": self = .wasting
        case "time":
            self = .time(
                hour: min(max(try c.decodeIfPresent(Int.self, forKey: .hour) ?? 7, 0), 23),
                minute: min(max(try c.decodeIfPresent(Int.self, forKey: .minute) ?? 0, 0), 59),
                days: try c.decodeIfPresent(AskDays.self, forKey: .days) ?? .everyDay)
        case let other: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown trigger '\(other)'")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: KindKeys.self)
        switch self {
        case .windowIdle: try c.encode("windowIdle", forKey: .kind)
        case .wasting: try c.encode("wasting", forKey: .kind)
        case .time(let hour, let minute, let days):
            try c.encode("time", forKey: .kind)
            try c.encode(hour, forKey: .hour)
            try c.encode(minute, forKey: .minute)
            try c.encode(days, forKey: .days)
        }
    }
}

extension AskSource: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KindKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "allWithFiveHour": self = .allWithFiveHour
        case "anyWithSpare": self = .anyWithSpare
        case "account": self = .account(try c.decode(String.self, forKey: .id))
        case let other: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown source '\(other)'")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: KindKeys.self)
        switch self {
        case .allWithFiveHour: try c.encode("allWithFiveHour", forKey: .kind)
        case .anyWithSpare: try c.encode("anyWithSpare", forKey: .kind)
        case .account(let id):
            try c.encode("account", forKey: .kind)
            try c.encode(id, forKey: .id)
        }
    }
}

extension AskPayload: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KindKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "hi": self = .hi
        case "nextTask": self = .nextTask(ifEmpty: try c.decodeIfPresent(EmptyQueue.self, forKey: .ifEmpty) ?? .hi)
        case "prompt":
            self = .prompt(try c.decode(String.self, forKey: .text), directory: try c.decodeIfPresent(String.self, forKey: .directory) ?? "~")
        case let other: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown payload '\(other)'")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: KindKeys.self)
        switch self {
        case .hi: try c.encode("hi", forKey: .kind)
        case .nextTask(let ifEmpty):
            try c.encode("nextTask", forKey: .kind)
            try c.encode(ifEmpty, forKey: .ifEmpty)
        case .prompt(let text, let directory):
            try c.encode("prompt", forKey: .kind)
            try c.encode(text, forKey: .text)
            try c.encode(directory, forKey: .directory)
        }
    }
}

// MARK: Queue and log

/// One thing to ask, waiting in the queue. The CLI creates and deletes these; the app is the only one that edits one.
public struct AskTask: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var prompt: String
    /// Absolute path the task runs in.
    public var directory: String
    /// An account id, or nil for whichever account a rule picks.
    public var account: String?
    /// Once (false) or repeat forever.
    public var repeats: Bool
    public var runs: Int
    /// Failed or stopped runs in a row.
    public var failures: Int
    public let createdAt: Date

    public init(
        id: UUID = UUID(), prompt: String, directory: String, account: String? = nil, repeats: Bool = false,
        runs: Int = 0, failures: Int = 0, createdAt: Date = Date()
    ) {
        self.id = id
        self.prompt = prompt
        self.directory = directory
        self.account = account
        self.repeats = repeats
        self.runs = runs
        self.failures = failures
        self.createdAt = createdAt
    }
}

public enum AskOutcome: String, Codable, Sendable {
    /// A "hi" was answered.
    case ok
    case done
    case failed
    /// Claude's Auto mode refused something, and nobody was there to answer.
    case stopped
    /// A "hi" went through but the window was still unused at the next reading.
    case didntStart
}

public enum AskWhat: Hashable, Sendable {
    /// `group` is the quota group whose window was started (Antigravity); nil where an account has no groups.
    case startWindow(group: String?)
    case prompt(String, directory: String)
}

extension AskWhat: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KindKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "prompt": self = .prompt(try c.decode(String.self, forKey: .prompt), directory: try c.decode(String.self, forKey: .directory))
        default: self = .startWindow(group: try c.decodeIfPresent(String.self, forKey: .group))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: KindKeys.self)
        switch self {
        case .startWindow(let group):
            try c.encode("startWindow", forKey: .kind)
            try c.encodeIfPresent(group, forKey: .group)
        case .prompt(let text, let directory):
            try c.encode("prompt", forKey: .kind)
            try c.encode(text, forKey: .prompt)
            try c.encode(directory, forKey: .directory)
        }
    }
}

/// One line of the run log.
public struct AskLogEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let t: Date
    public let account: String
    public let what: AskWhat
    public let outcome: AskOutcome
    /// A task's reply, or why a run failed.
    public let reply: String?

    public init(id: UUID = UUID(), t: Date, account: String, what: AskWhat, outcome: AskOutcome, reply: String? = nil) {
        self.id = id
        self.t = t
        self.account = account
        self.what = what
        self.outcome = outcome
        self.reply = reply
    }
}
