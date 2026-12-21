import Foundation

/// Renders the title template. Tokens: `{key}` `{min}` `{5h}` `{week}` `{month}` `{pace}` `{reset}`; text between
/// `{each}` and `{/each}` repeats per title account, repetitions joined by a space. Outside `{each}`
/// tokens read the first title account. Anything else passes through; a missing value shows `–`.
public enum Template {
    public static let missing = "–"

    /// A piece of rendered title; `account` is set for text produced inside `{each}` so callers can colour it.
    public struct Segment: Equatable, Sendable {
        public let text: String
        public let account: AccountID?
        /// True for the text a `{key}` token produced, so callers can tint it with the account colour.
        public var isKey = false
    }

    public static func render(
        _ template: String, views: [AccountView], groupPick: GroupPick, now: Date,
        resetFormat: ResetFormat = .relative, timeZone: TimeZone = .current
    ) -> String {
        segments(template, views: views, groupPick: groupPick, now: now, resetFormat: resetFormat, timeZone: timeZone)
            .map(\.text).joined()
    }

    public static func segments(
        _ template: String, views: [AccountView], groupPick: GroupPick, now: Date,
        resetFormat: ResetFormat = .relative, timeZone: TimeZone = .current
    ) -> [Segment] {
        let context = Context(groupPick: groupPick, now: now, resetFormat: resetFormat, timeZone: timeZone)
        var output: [Segment] = []
        func append(_ pieces: [(text: String, isKey: Bool)], view: AccountView?, tagged: Bool) {
            for piece in pieces {
                output.append(Segment(text: piece.text, account: tagged || piece.isKey ? view?.account.id : nil, isKey: piece.isKey))
            }
        }
        var rest = Substring(template)
        while let open = rest.range(of: "{each}") {
            append(expand(rest[..<open.lowerBound], view: views.first, context), view: views.first, tagged: false)
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "{/each}") else {
                append(expand(rest[open.lowerBound...], view: views.first, context), view: views.first, tagged: false)
                return output
            }
            let body = afterOpen[..<close.lowerBound]
            for (index, view) in views.enumerated() {
                if index > 0 { output.append(Segment(text: " ", account: nil)) }
                append(expand(body, view: view, context), view: view, tagged: true)
            }
            rest = afterOpen[close.upperBound...]
        }
        append(expand(rest, view: views.first, context), view: views.first, tagged: false)
        return output
    }

    private struct Context {
        let groupPick: GroupPick
        let now: Date
        let resetFormat: ResetFormat
        let timeZone: TimeZone
    }

    private static func expand(_ text: Substring, view: AccountView?, _ context: Context) -> [(text: String, isKey: Bool)] {
        var pieces: [(text: String, isKey: Bool)] = []
        var literal = ""
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index] == "{", let close = text[index...].firstIndex(of: "}"),
                  case let name = String(text[text.index(after: index)..<close]),
                  let value = token(name, view: view, context)
            else {
                literal.append(text[index])
                index = text.index(after: index)
                continue
            }
            if name == "key" {
                if !literal.isEmpty { pieces.append((literal, false)); literal = "" }
                pieces.append((value, true))
            } else {
                literal += value
            }
            index = text.index(after: close)
        }
        if !literal.isEmpty { pieces.append((literal, false)) }
        return pieces
    }

    private static func token(_ name: String, view: AccountView?, _ context: Context) -> String? {
        let groupPick = context.groupPick
        func percent(_ value: Representative?) -> String { value.map { String(Int($0.remainingPercent.rounded())) } ?? missing }
        switch name {
        case "key": return view?.account.key ?? missing
        case "min": return percent(view?.representative(groupPick: groupPick))
        case "5h": return percent(view?.representative(span: .fiveHour, groupPick: groupPick))
        case "week": return percent(view?.representative(span: .week, groupPick: groupPick))
        case "month": return percent(view?.representative(span: .month, groupPick: groupPick))
        case "pace": return view?.fastestPace(now: context.now).map { String(Int($0.perDay.rounded())) } ?? missing
        case "reset":
            guard let reset = view?.representative(groupPick: groupPick)?.resetsAt else { return missing }
            return TimeFormat.reset(reset, now: context.now, format: context.resetFormat, timeZone: context.timeZone)
        default: return nil
        }
    }
}
