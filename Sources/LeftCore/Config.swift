import Foundation

/// What one account contributes to the menubar title.
public enum TitleChoice: Hashable, Sendable {
    case off
    /// The lowest of the account's dropdown windows.
    case min
    /// One window, by id, even when the dropdown hides it.
    case window(String)
}

/// Stored as one string: `off`, `min` or a window id.
extension TitleChoice: Codable {
    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "off": self = .off
        case "min": self = .min
        case let id: self = .window(id)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .off: try c.encode("off")
        case .min: try c.encode("min")
        case .window(let id): try c.encode(id)
        }
    }
}

/// The per-window Menu/Title/Off switch of earlier versions, kept only to read old files.
private enum LegacyWindowVisibility: String, Decodable {
    case menu, title, off
}

public enum GroupPick: String, Codable, Sendable {
    case best, worst
}

public enum BarsColumns: String, Codable, Sendable, CaseIterable { case one, all }

public enum SortRule: String, Sendable, CaseIterable {
    /// Config order, no reordering.
    case custom
    /// Soonest reset among windows that still have quota; exhausted, unused and disabled ones after.
    case deadlineLeft
    /// Soonest reset regardless of what is left.
    case deadline
    /// Highest `Pace.perDay` first (week and month windows only; 5h, exhausted and reset-less ones after).
    /// Old configs wrote this as `burn`.
    case useFastest
    /// Least remaining first.
    case least
    /// Most remaining first.
    case most
}

extension SortRule: Codable {
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let rule = text == "burn" ? .useFastest : SortRule(rawValue: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown sort '\(text)'"))
        }
        self = rule
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// The picture next to an account's name. `providerLogo` is the default.
public enum AccountIcon: Hashable, Sendable {
    case providerLogo
    case sfSymbol(String)
    case emoji(String)
    /// The account's key letter.
    case letter
}

extension AccountIcon: Codable {
    private enum Keys: String, CodingKey { case kind, value }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        switch try c.decode(String.self, forKey: .kind) {
        case "sfSymbol": self = .sfSymbol(value)
        case "emoji": self = .emoji(value)
        case "letter": self = .letter
        default: self = .providerLogo
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .providerLogo: try c.encode("providerLogo", forKey: .kind)
        case .sfSymbol(let name): try c.encode("sfSymbol", forKey: .kind); try c.encode(name, forKey: .value)
        case .emoji(let text): try c.encode("emoji", forKey: .kind); try c.encode(text, forKey: .value)
        case .letter: try c.encode("letter", forKey: .kind)
        }
    }
}

public struct AccountConfig: Codable, Equatable, Sendable {
    public var id: String
    public var key: String
    public var title: TitleChoice
    public var hidden: Bool
    /// Window ids the dropdown (and notifications) leave out.
    public var hiddenWindows: [String]
    /// Display name; nil means the one derived from the directory.
    public var name: String?
    /// `#RRGGBB`; nil means the provider's colour.
    public var color: String?
    public var icon: AccountIcon?

    public init(
        id: String, key: String, title: TitleChoice = .min, hidden: Bool = false, hiddenWindows: [String] = [],
        name: String? = nil, color: String? = nil, icon: AccountIcon? = nil
    ) {
        self.id = id
        self.key = key
        self.title = title
        self.hidden = hidden
        self.hiddenWindows = hiddenWindows
        self.name = name
        self.color = color
        self.icon = icon
    }

    /// Back to the derived name, provider colour and logo.
    public mutating func resetAppearance() {
        name = nil
        color = nil
        icon = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, key, title, hidden, hiddenWindows, name, color, icon
        // Written by earlier versions.
        case inTitle, windows
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        name = try c.decodeIfPresent(String.self, forKey: .name).flatMap { $0.isEmpty ? nil : $0 }
        color = try c.decodeIfPresent(String.self, forKey: .color).flatMap(HexColor.normalized)
        icon = try c.decodeIfPresent(AccountIcon.self, forKey: .icon)
        if let choice = try c.decodeIfPresent(TitleChoice.self, forKey: .title) {
            title = choice
            hiddenWindows = try c.decodeIfPresent([String].self, forKey: .hiddenWindows) ?? []
        } else {
            let old = try c.decodeIfPresent([String: LegacyWindowVisibility].self, forKey: .windows) ?? [:]
            (title, hiddenWindows) = Self.migrate(inTitle: try c.decodeIfPresent(Bool.self, forKey: .inTitle) ?? false, windows: old)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(key, forKey: .key)
        try c.encode(title, forKey: .title)
        try c.encode(hidden, forKey: .hidden)
        try c.encode(hiddenWindows, forKey: .hiddenWindows)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(icon, forKey: .icon)
    }

    /// Old files: windows marked `off` leave the dropdown. An account in the title keeps its minimum, except that
    /// a lone window left in the title (the others set to `menu`) becomes that window's own choice. With several such
    /// windows the old title set cannot be named without the account's fetched windows, so the minimum stands.
    private static func migrate(inTitle: Bool, windows: [String: LegacyWindowVisibility]) -> (TitleChoice, [String]) {
        let hiddenWindows = windows.filter { $0.value == .off }.keys.sorted()
        guard inTitle else { return (.off, hiddenWindows) }
        let titled = windows.filter { $0.value == .title }.keys.sorted()
        let menuOnly = windows.contains { $0.value == .menu }
        return (menuOnly && titled.count == 1 ? .window(titled[0]) : .min, hiddenWindows)
    }
}

extension AccountConfig {
    /// The dropdown's per-span checkbox: shows or hides every window in `windows` (one span of one account).
    public mutating func setDropdown(_ shown: Bool, for windows: [QuotaWindow]) {
        let ids = Set(windows.map(\.id))
        hiddenWindows = shown ? hiddenWindows.filter { !ids.contains($0) } : Array(Set(hiddenWindows).union(ids)).sorted()
    }
}

public enum HexColor {
    /// `#RRGGBB` upper-cased, or nil when the text is not a colour.
    public static func normalized(_ text: String) -> String? {
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + hex.uppercased()
    }

    public static func components(_ text: String) -> (red: Double, green: Double, blue: Double)? {
        guard let hex = normalized(text), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return (Double(value >> 16 & 255) / 255, Double(value >> 8 & 255) / 255, Double(value & 255) / 255)
    }

    public static func providerDefault(_ kind: ProviderKind) -> String {
        switch kind {
        case .claude: "#D97757"
        case .codex: "#10A37F"
        case .antigravity: "#4285F4"
        }
    }
}

extension KeyedDecodingContainer {
    /// A missing key reads as the default, so configs written by older versions keep working.
    fileprivate func value<T: Decodable>(_ key: Key, _ fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}

public struct DisplayConfig: Codable, Equatable, Sendable {
    public static let defaultTemplate = "{each}{key}{min}{/each}"

    /// Order of the title accounts; nil follows the dropdown. `custom` keeps the Accounts order.
    public var titleSort: SortRule? = nil
    /// Used when `titlePreset` is `custom`.
    public var template = DisplayConfig.defaultTemplate
    public var titlePreset: TitlePreset = .next
    /// How `{reset}` reads in a custom title template. The dropdown always says "in 2d17h".
    public var resetFormat: ResetFormat = .relative
    /// The two levels the "runs low" notification fires at.
    public var warn: Double = 20
    public var crit: Double = 5
    public var groupPick: GroupPick = .best
    /// Key letters (and the logo preset's logos) take the account colour instead of the title's text colour.
    public var tintKeys = true
    /// A small line chart of the current cycle under each week and month row.
    public var showGraph = false
    /// Bars preset: how many bars stack in one column before a new column starts (2...4).
    public var barsPerColumn = 3
    /// Bars preset: `one` shows only the first column (the top of the title order), `all` adds columns.
    public var barsColumns: BarsColumns = .all

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = DisplayConfig()
        tintKeys = try c.value(.tintKeys, defaults.tintKeys)
        showGraph = try c.value(.showGraph, defaults.showGraph)
        barsPerColumn = min(max(try c.value(.barsPerColumn, defaults.barsPerColumn), 2), 4)
        titleSort = try c.decodeIfPresent(SortRule.self, forKey: .titleSort)
        barsColumns = try c.value(.barsColumns, defaults.barsColumns)
        template = try c.value(.template, defaults.template)
        resetFormat = try c.value(.resetFormat, defaults.resetFormat)
        warn = try c.value(.warn, defaults.warn)
        crit = try c.value(.crit, defaults.crit)
        groupPick = try c.value(.groupPick, defaults.groupPick)
        // Phase 1 configs had only a template: keep honouring a customised one.
        let legacy: TitlePreset = template == Self.defaultTemplate ? defaults.titlePreset : .custom
        titlePreset = try c.value(.titlePreset, legacy)
    }

    /// What `left --short` and the text title render: the custom template, or the default one for the drawn presets.
    public var effectiveTemplate: String {
        titlePreset == .custom ? template : Self.defaultTemplate
    }
}

public struct RefreshConfig: Codable, Equatable, Sendable {
    /// Minutes between automatic refreshes; 0 means manual only.
    public var minutes = 5
    /// Refresh when the menu opens and the cache is older than this many seconds.
    public var onOpenIfOlderThan: Double = 60

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        minutes = max(0, try c.value(.minutes, 5))
        onOpenIfOlderThan = try c.value(.onOpenIfOlderThan, 60)
    }
}

public struct NotificationConfig: Codable, Equatable, Sendable {
    public var low = true
    public var exhausted = true
    public var recovered = true
    /// Every reset, not only of a window that had run low.
    public var reset = true
    public var creditArrival = true
    public var creditExpiry = true
    public var needsLogin = true
    /// 5h windows never notify unless this is on.
    public var fiveHour = true
    /// Enterprise (monthly cap) accounts only notify when they cross the red level.
    public var enterpriseCritOnly = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationConfig()
        low = try c.value(.low, d.low)
        exhausted = try c.value(.exhausted, d.exhausted)
        recovered = try c.value(.recovered, d.recovered)
        reset = try c.value(.reset, d.reset)
        creditArrival = try c.value(.creditArrival, d.creditArrival)
        creditExpiry = try c.value(.creditExpiry, d.creditExpiry)
        needsLogin = try c.value(.needsLogin, d.needsLogin)
        fiveHour = try c.value(.fiveHour, d.fiveHour)
        enterpriseCritOnly = try c.value(.enterpriseCritOnly, d.enterpriseCritOnly)
    }
}

/// `~/.config/left/config.json`. Reading a missing file yields defaults; nothing is created until `save`.
public struct Config: Codable, Equatable, Sendable {
    public var accounts: [AccountConfig] = []
    public var display = DisplayConfig()
    public var refresh = RefreshConfig()
    public var notifications = NotificationConfig()
    public var autoAsking = AutoAskingConfig()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoAsking = try c.value(.autoAsking, AutoAskingConfig())
        accounts = try c.value(.accounts, [])
        display = try c.value(.display, DisplayConfig())
        refresh = try c.value(.refresh, RefreshConfig())
        notifications = try c.value(.notifications, NotificationConfig())
    }

    public static func defaultURL(home: URL) -> URL {
        home.appendingPathComponent(".config/left/config.json")
    }

    public static func load(from url: URL) throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else { return Config() }
        return try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

/// An account with its configuration applied, in config order followed by newly discovered ones.
public struct ResolvedAccount: Hashable, Sendable {
    public let id: AccountID
    public let key: String
    public let title: TitleChoice
    public let hidden: Bool
    public let hiddenWindows: Set<String>
    /// What the user typed, if anything; `name` is what to show.
    public var customName: String? = nil
    public var customColor: String? = nil
    public var customIcon: AccountIcon? = nil

    public var name: String { customName ?? id.displayName }
    public var colorHex: String { customColor ?? HexColor.providerDefault(id.kind) }
    public var icon: AccountIcon { customIcon ?? .providerLogo }

    public var inTitle: Bool { title != .off }

    public func showsInDropdown(_ windowID: String) -> Bool { !hiddenWindows.contains(windowID) }
}

extension AccountID {
    public init?(parsing text: String) {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        guard let kind = parts.first.flatMap(ProviderKind.init(rawValue:)) else { return nil }
        self.init(kind: kind, dir: parts.count == 2 ? parts[1] : nil)
    }
}

extension Config {
    /// Configured accounts keep their order and settings; discovered ones not yet configured get defaults.
    public func resolve(discovered: [AccountID]) -> [ResolvedAccount] {
        var resolved: [ResolvedAccount] = []
        var taken = Set(accounts.map(\.key).filter { !$0.isEmpty })
        for entry in accounts {
            guard let id = AccountID(parsing: entry.id) else { continue }
            resolved.append(ResolvedAccount(
                id: id, key: entry.key.isEmpty ? Self.freeKey(for: id, taken: &taken) : entry.key,
                title: entry.title, hidden: entry.hidden, hiddenWindows: Set(entry.hiddenWindows),
                customName: entry.name, customColor: entry.color.flatMap(HexColor.normalized), customIcon: entry.icon))
        }
        let known = Set(resolved.map(\.id))
        for id in discovered where !known.contains(id) {
            let isDefault = id.dir == nil
            resolved.append(ResolvedAccount(
                id: id, key: Self.freeKey(for: id, taken: &taken), title: isDefault ? .min : .off, hidden: false, hiddenWindows: []))
        }
        return resolved
    }

    private static let defaultKeys: [ProviderKind: String] = [.claude: "C", .codex: "X", .antigravity: "G"]

    private static func freeKey(for id: AccountID, taken: inout Set<String>) -> String {
        let preferred = id.dir == nil ? [defaultKeys[id.kind]!] : []
        let fromName = (AccountID.suffix(kind: id.kind, dir: id.dir) ?? "").uppercased().map(String.init)
        let fallback = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map(String.init)
        let reserved = Set(defaultKeys.values)
        let candidates = preferred + fromName.filter { $0.first!.isLetter || $0.first!.isNumber } + fallback
        for key in candidates where !taken.contains(key) && (preferred.contains(key) || !reserved.contains(key)) {
            taken.insert(key)
            return key
        }
        return "?"
    }
}

extension Config {
    /// Writes every resolved account into `accounts`, so that edits and ordering have something to stick to.
    public mutating func adopt(_ resolved: [ResolvedAccount]) {
        accounts = resolved.map {
            AccountConfig(
                id: $0.id.description, key: $0.key, title: $0.title, hidden: $0.hidden, hiddenWindows: $0.hiddenWindows.sorted(),
                name: $0.customName, color: $0.customColor, icon: $0.customIcon)
        }
    }

    /// Drag-and-drop in settings: moves one account and makes the title follow that order.
    /// `destination` is the index in the list as it was before the move (SwiftUI's `onMove` convention).
    public mutating func moveAccount(in resolved: [ResolvedAccount], from source: Int, to destination: Int) {
        var order = resolved
        guard order.indices.contains(source) else { return }
        let moved = order.remove(at: source)
        order.insert(moved, at: min(max(destination > source ? destination - 1 : destination, 0), order.count))
        adopt(order)
        display.titleSort = .custom
    }
}
