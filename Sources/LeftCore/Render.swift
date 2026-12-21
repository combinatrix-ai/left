import Foundation

/// Text output shared by the CLI and anything else that wants the same wording.
public struct Renderer: Sendable {
    public var display: DisplayConfig
    public var now: Date
    public var color: Bool
    public var timeZone: TimeZone

    public init(display: DisplayConfig, now: Date = Date(), color: Bool = false, timeZone: TimeZone = .current) {
        self.display = display
        self.now = now
        self.color = color
        self.timeZone = timeZone
    }

    // MARK: One line

    /// `claude 63% (week · 2d17h)   codex 73% (week · 3d19h)   antigravity 100% (claude and gpt)`
    public func oneLine(_ titleViews: [AccountView]) -> String {
        if titleViews.isEmpty { return "no accounts in the title" }
        return titleViews.map(segment).joined(separator: "   ")
    }

    private func segment(_ view: AccountView) -> String {
        let name = view.account.name
        if let failure = view.failure { return "\(name) \(paint("✗ " + Self.summary(failure), .red))" }
        guard let rep = view.representative(groupPick: display.groupPick) else { return "\(name) –" }
        let detail = rep.resetsAt.map { "\(rep.label) · \(TimeFormat.relative(from: now, to: $0))" } ?? rep.label
        return "\(name) \(percent(rep.remainingPercent)) (\(detail))"
    }

    // MARK: Verbose

    public func verbose(_ views: [AccountView]) -> String {
        var lines: [String] = []
        for category in [AccountCategory.subscription, .enterprise] {
            let members = views.filter { $0.category == category }
            guard !members.isEmpty else { continue }
            lines.append(category.rawValue)
            for view in members { lines += block(view) }
        }
        let failed = views.filter { $0.failure != nil }
        if !failed.isEmpty {
            lines.append("failed")
            for view in failed {
                let failure = view.failure!
                var line = "  \(view.account.name)  \(paint(Self.summary(failure), .red))"
                if let fix = Self.fix(failure) { line += " → \(fix)" }
                lines.append(line)
            }
        }
        return lines.isEmpty ? "no accounts found" : lines.joined(separator: "\n")
    }

    private func block(_ view: AccountView) -> [String] {
        var header = "  \(view.account.name) [\(paintKey(view.account))]"
        if let plan = view.plan { header += " · \(plan)" }
        var lines = [header]
        for window in view.windows { lines.append("    " + windowLine(window)) }
        if !view.credits.isEmpty {
            var line = "    reset credit \(view.credits.count)"
            if let expiry = view.credits.compactMap(\.expiresAt).min() { line += " · expires \(TimeFormat.absolute(expiry, timeZone: timeZone))" }
            lines.append(line)
        }
        return lines
    }

    private func windowLine(_ window: QuotaWindow) -> String {
        let label = window.id.padding(toLength: 12, withPad: " ", startingAt: 0)
        var line = label
        switch window.state {
        case .active(let remaining, let reset):
            line += percent(remaining, width: 4)
            if let reset {
                line += "  resets \(TimeFormat.absolute(reset, timeZone: timeZone)) (\(TimeFormat.relative(from: now, to: reset)))"
            }
            if let pace = Pace(window, now: now) { line += "  " + paintPace(pace) }
        case .unused:
            line += percent(100, width: 4) + "  not started"
        case .disabled(let reason):
            line += "  disabled (\(reason))"
        }
        if let spend = window.spend { line += "  · \(Self.spendText(spend))" }
        if let group = window.group { line += "  [\(group)]" }
        return line
    }

    // MARK: Accounts

    public func accounts(_ accounts: [ResolvedAccount], snapshot: Snapshot) -> String {
        let rows = accounts.map { account -> [String] in
            let fetched = snapshot.accounts.first { $0.account == account.id }
            let status: String
            switch fetched?.status {
            case .ok?: status = "ok"
            case .failed(let failure)?: status = Self.summary(failure)
            case nil: status = account.hidden ? "hidden" : "not fetched"
            }
            return [account.key, account.name, fetched?.status.category?.rawValue ?? "–", status, account.id.dir ?? "(default)"]
        }
        let header = ["KEY", "ACCOUNT", "CATEGORY", "STATUS", "DIR"]
        let all = [header] + rows
        let widths = (0..<header.count).map { column in all.map { $0[column].count }.max()! }
        return all.map { row in
            row.enumerated().map { $1.padding(toLength: widths[$0], withPad: " ", startingAt: 0) }.joined(separator: "  ")
                .trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }

    // MARK: Helpers

    func percent(_ value: Double, width: Int = 0) -> String {
        let text = "\(Int(value.rounded()))%".leftPadded(to: width)
        if value < display.crit { return paint(text, .red) }
        if value < display.warn { return paint(text, .yellow) }
        return text
    }

    /// The key in the account's own colour (true colour), when colour output is on.
    private func paintKey(_ account: ResolvedAccount) -> String {
        guard color, let rgb = HexColor.components(account.colorHex) else { return account.key }
        func byte(_ v: Double) -> Int { Int((v * 255).rounded()) }
        return "\u{1B}[38;2;\(byte(rgb.red));\(byte(rgb.green));\(byte(rgb.blue))m\(account.key)\u{1B}[0m"
    }

    private func paintPace(_ pace: Pace) -> String {
        pace.isOverspending ? "\(pace.perDayText) \(paint(pace.surplusText, .yellow))" : pace.text
    }

    private enum Color: String { case red = "31", yellow = "33" }

    private func paint(_ text: String, _ color: Color) -> String {
        self.color ? "\u{1B}[\(color.rawValue)m\(text)\u{1B}[0m" : text
    }

    static func summary(_ failure: FetchFailure) -> String {
        switch failure {
        case .needsLogin: "needs login"
        case .cliMissing(let name): "\(name) not installed"
        case .timedOut: "timed out"
        case .folderMissing: "folder not found"
        case .unexpected(let message): message
        }
    }

    static func fix(_ failure: FetchFailure) -> String? {
        if case .needsLogin(let command) = failure { command } else { nil }
    }

    static func spendText(_ spend: Spend) -> String {
        let used = rounded(spend.used)
        guard let limit = spend.limit else { return "\(used) \(spend.currency)" }
        return "\(used)/\(rounded(limit)) \(spend.currency)"
    }

    private static func rounded(_ value: Decimal) -> String {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, 2, .plain)
        return "\(output)"
    }
}

extension String {
    fileprivate func leftPadded(to width: Int) -> String {
        String(repeating: " ", count: max(0, width - count)) + self
    }
}

extension Report {
    /// 0 fine, 1 a title account is below `warn`, 2 an account failed (wins over 1).
    public static func exitCode(views: [AccountView], titleViews: [AccountView], display: DisplayConfig) -> Int32 {
        if views.contains(where: { $0.failure != nil }) { return 2 }
        let low = titleViews.contains { ($0.representative(groupPick: display.groupPick)?.remainingPercent ?? 100) < display.warn }
        return low ? 1 : 0
    }
}
