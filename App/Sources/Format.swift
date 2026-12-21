import AppKit
import LeftCore
import SwiftUI

/// Yellow is quota going unused at this pace; orange means its reset is close. Red is left for failures.
/// Text is darker than the fill in light mode, where the fill's yellow cannot be read on a light background.
extension Severity {
    var textColor: NSColor {
        switch self {
        case .ok: .labelColor
        case .warn: .adaptive(light: "#A87900", dark: "#F5C518")
        case .crit: .adaptive(light: "#C85A00", dark: "#FF9F0A")
        }
    }

    var fillColor: NSColor {
        switch self {
        case .ok: .labelColor
        case .warn: NSColor(hex: "#F5C518")
        case .crit: .adaptive(light: "#F28C28", dark: "#FF9F0A")
        }
    }

    var tint: Color { self == .ok ? .primary : Color(nsColor: textColor) }
    var fill: Color { Color(nsColor: fillColor) }
}

extension TitlePreset {
    var title: String {
        switch self {
        case .next: "Next to use"
        case .bars: "Bars"
        case .logoNumber: "Numbers"
        case .custom: "Custom"
        }
    }
}

extension SortRule {
    var title: String {
        switch self {
        case .custom: "Accounts order"
        case .deadlineLeft: "Soonest reset with quota left"
        case .deadline: "Soonest reset"
        case .useFastest: "Use fastest (%/day)"
        case .least: "Least left"
        case .most: "Most left"
        }
    }
}

extension GroupPick {
    var title: String { self == .best ? "Best group" : "Worst group" }
}

extension ProviderKind {
    var title: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }

    /// How left reads this provider's numbers (see LiveFetcher).
    var fetchMethod: String {
        switch self {
        case .claude: "claude (get_usage)"
        case .codex: "codex app-server"
        case .antigravity: "agy usage"
        }
    }
}

extension AccountCategory {
    var title: String { self == .subscription ? "Subscription" : "Enterprise" }
}

enum Format {
    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }


    static func failure(_ failure: FetchFailure) -> String {
        switch failure {
        case .needsLogin: "Needs login"
        case .cliMissing(let name): "\(name) not installed"
        case .timedOut: "Timed out"
        case .folderMissing: "Folder not found"
        case .unexpected(let message): message
        }
    }

    static func updated(_ checkedAt: Date?, now: Date) -> String {
        guard let checkedAt else { return "Not updated yet" }
        let seconds = max(0, Int(now.timeIntervalSince(checkedAt)))
        if seconds < 60 { return "Updated just now" }
        if seconds < 3600 { return "Updated \(seconds / 60)m ago" }
        return "Updated \(seconds / 3600)h ago"
    }

    static func creditExpiry(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE HH:mm"
        return formatter.string(from: date)
    }

    static func creditsLine(_ credits: [ResetCredit]) -> String {
        var line = credits.count == 1 ? "Reset credit 1" : "Reset credits \(credits.count)"
        if let next = credits.compactMap(\.expiresAt).min() { line += " · expires \(creditExpiry(next))" }
        return line
    }

    static func spend(_ spend: Spend) -> String {
        func amount(_ value: Decimal) -> String {
            var input = value, output = Decimal()
            NSDecimalRound(&output, &input, 0, .plain)
            return "\(output)"
        }
        let symbol = spend.currency == "USD" ? "$" : ""
        let suffix = spend.currency == "USD" ? "" : " \(spend.currency)"
        guard let limit = spend.limit else { return "\(symbol)\(amount(spend.used))\(suffix)" }
        return "\(symbol)\(amount(spend.used)) / \(symbol)\(amount(limit))\(suffix)"
    }
}

/// One window of one account, ready to draw.
struct WindowRow: Identifiable {
    let id: String
    let label: String
    /// `label` without the group: "week".
    let spanLabel: String
    let percent: Double?
    /// How much of this window is about to go unused.
    let severity: Severity
    let resetsAt: Date?
    /// "not started", "paused" and spend, which replace or extend the reset text.
    let note: String?
    /// Nil for 5h, unused and no-reset windows, and for ones shown as 0%: those have nothing left to pace.
    let pace: Pace?

    func resetText(now: Date) -> String {
        if let note, resetsAt == nil { return note }
        guard let resetsAt else { return "" }
        let text = "resets in \(TimeFormat.relative(from: now, to: resetsAt))"
        return note.map { "\(text) · \($0)" } ?? text
    }

    static func rows(of view: AccountView, display: DisplayConfig, now: Date) -> [WindowRow] {
        view.windows.map { window in
            let spanLabel: String
            switch window.span {
            case .fiveHour: spanLabel = "5h"
            case .week: spanLabel = "week"
            case .month: spanLabel = "month"
            }
            let label = window.group.map { "\($0) \(spanLabel)" } ?? spanLabel
            let note: String?
            switch window.state {
            case .unused: note = "not started"
            case .disabled: note = "paused"
            case .active: note = window.spend.map(Format.spend)
            }
            let percent = window.remainingPercent
            let pace = (percent ?? 0).rounded() == 0 ? nil : Pace(window, now: now)
            return WindowRow(
                id: window.id, label: label, spanLabel: spanLabel, percent: percent,
                severity: pace?.waste ?? .ok, resetsAt: window.resetsAt, note: note, pace: pace)
        }
    }
}

extension Color {
    init(hex: String) {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        self.init(red: c.red, green: c.green, blue: c.blue)
    }

    /// `#RRGGBB` in sRGB, for the ColorPicker.
    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        func byte(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(ns.redComponent), byte(ns.greenComponent), byte(ns.blueComponent))
    }
}

extension NSColor {
    convenience init(hex: String) {
        let c = HexColor.components(hex) ?? (0.5, 0.5, 0.5)
        self.init(srgbRed: c.red, green: c.green, blue: c.blue, alpha: 1)
    }

    /// Resolved each time it is drawn, so the menubar (whose appearance follows the wallpaper) gets the right one.
    static func adaptive(light: String, dark: String) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light) }
    }
}

/// An account's picture in its colour. The provider default is the service's logo (Lobe Icons, see THIRD_PARTY_NOTICES.md).
struct AccountIconView: View {
    let account: ResolvedAccount
    var size: CGFloat = 14

    static func providerLogo(_ kind: ProviderKind) -> Image {
        Image("logo-\(kind.rawValue)").renderingMode(.template).resizable()
    }

    var body: some View {
        let tint = Color(hex: account.colorHex)
        Group {
            switch account.icon {
            case .providerLogo: Self.providerLogo(account.id.kind).scaledToFit().frame(width: size, height: size).foregroundStyle(tint)
            case .sfSymbol(let name):
                Image(systemName: NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil ? "questionmark.circle" : name)
                    .foregroundStyle(tint)
            case .emoji(let text): Text(text.prefix(2))
            case .letter:
                Text(account.key.prefix(1)).font(.system(size: size * 0.7, weight: .bold)).foregroundStyle(.white)
                    .frame(width: size + 2, height: size + 2).background(tint, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .font(.system(size: size * 0.9))
        .frame(width: size + 4, height: size + 4)
    }
}
