import Foundation

/// How much attention something wants: yellow for `warn`, red for `crit`.
/// For quota this is waste (see `Pace.waste`), never how little is left.
public enum Severity: Int, Comparable, Sendable {
    case ok, warn, crit

    public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
}

/// What the menubar title shows, decided here so the app only has to draw it.
public struct TitleLabel: Equatable, Sendable {
    public struct Run: Equatable, Sendable {
        public let text: String
        public let severity: Severity
        /// `#RRGGBB` for a key letter, which takes the account's colour instead of a severity colour.
        public var tint: String? = nil
        /// Set by the logo preset: draw this provider's logo (in `tint`) where a key letter would be. `text` stays the key.
        public var logo: ProviderKind? = nil
    }

    public struct Bar: Equatable, Sendable {
        public let key: String
        /// 0...1
        public let fraction: Double
        public let severity: Severity
        public var tint: String? = nil
    }

    public enum Content: Equatable, Sendable {
        /// One or more lines (a custom template may break lines) of coloured runs.
        case text([[Run]])
        /// Stacked bars, `perColumn` to a column.
        case bars([Bar], perColumn: Int)
    }

    public let content: Content

    /// The title without colour, for previews. Lines are joined with a space.
    public var plainText: String {
        switch content {
        case .text(let lines): lines.map { $0.map(\.text).joined() }.joined(separator: " ")
        case .bars(let bars, _): bars.map { "\($0.key) \(Int(($0.fraction * 100).rounded()))" }.joined(separator: " ")
        }
    }

    /// The worst thing in the title, for tinting a neutral mark.
    public var severity: Severity {
        switch content {
        case .text(let lines): lines.flatMap { $0 }.map(\.severity).max() ?? .ok
        case .bars(let bars, _): bars.map(\.severity).max() ?? .ok
        }
    }

    public static func make(titleViews: [AccountView], display: DisplayConfig, now: Date, timeZone: TimeZone = .current) -> TitleLabel {
        func level(_ view: AccountView) -> Severity {
            view.failure != nil ? .crit : view.waste(now: now)
        }
        let views = titleViews
        let fallback = TitleLabel(content: .text([[Run(text: "left", severity: .ok)]]))
        switch display.titlePreset {
        case .bars:
            let shown = display.barsColumns == .one ? Array(views.prefix(display.barsPerColumn)) : views
            let bars = shown.map { view in
                Bar(key: view.account.key,
                    fraction: (view.representative(groupPick: display.groupPick)?.remainingPercent ?? 0) / 100,
                    severity: level(view), tint: display.tintKeys ? view.account.colorHex : nil)
            }
            return TitleLabel(content: .bars(bars, perColumn: display.barsPerColumn))
        case .next:
            guard let view = Report.useNext(views, now: now).first else { return fallback }
            let key = Run(text: view.account.key, severity: .ok, tint: display.tintKeys ? view.account.colorHex : nil, logo: view.account.id.kind)
            guard let window = view.nextSummary(now: now)?.binding else {
                return TitleLabel(content: .text([[key, Run(text: "!", severity: level(view))]]))
            }
            var runs = [key]
            if let percent = window.remainingPercent { runs.append(Run(text: "\(Int(percent.rounded()))%", severity: level(view))) }
            if let reset = window.resetsAt, reset > now {
                runs.append(Run(text: " " + TimeFormat.relative(from: now, to: reset), severity: level(view)))
            }
            return TitleLabel(content: .text([runs]))
        case .logoNumber, .custom:
            break
        }
        if views.isEmpty { return fallback }

        let severities = Dictionary(uniqueKeysWithValues: views.map { ($0.account.id, level($0)) })
        let colors = Dictionary(uniqueKeysWithValues: views.map { ($0.account.id, $0.account.colorHex) })
        let withLogos = display.titlePreset == .logoNumber
        let segments = Template.segments(
            display.effectiveTemplate, views: views, groupPick: display.groupPick, now: now,
            resetFormat: display.resetFormat, timeZone: timeZone)
        var lines: [[Run]] = [[]]
        for segment in segments {
            let severity = segment.isKey ? .ok : segment.account.flatMap { severities[$0] } ?? .ok
            let tint = segment.isKey && display.tintKeys ? segment.account.flatMap { colors[$0] } : nil
            let logo = segment.isKey && withLogos ? segment.account?.kind : nil
            let parts = segment.text.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, part) in parts.enumerated() {
                if index > 0 { lines.append([]) }
                if !part.isEmpty { lines[lines.count - 1].append(Run(text: String(part), severity: severity, tint: tint, logo: logo)) }
            }
        }
        return TitleLabel(content: .text(lines))
    }
}
