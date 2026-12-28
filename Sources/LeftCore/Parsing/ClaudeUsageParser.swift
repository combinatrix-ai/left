import Foundation

/// Parses the `control_response` line that answers Claude Code's `get_usage` control request.
public enum ClaudeUsageParser {
    /// `profile` is the content of the file at `profileURL(for:home:)`.
    public static func parse(_ data: Data, account: AccountID, profile: Data? = nil, now: Date = Date()) -> AccountStatus {
        let envelope: Envelope
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            envelope = try decoder.decode(Envelope.self, from: data)
        } catch {
            return .failed(.unexpected(message: "unreadable claude usage response"))
        }
        let outer = envelope.response
        guard outer.subtype == "success", let usage = outer.response else {
            return .failed(failure(message: outer.error ?? "claude returned \(outer.subtype)", account: account))
        }
        let limits = usage.rateLimits
        var windows: [QuotaWindow] = []
        if let window = limits?.fiveHour { windows.append(percentWindow(id: "5h", span: .fiveHour, window)) }
        if let window = limits?.sevenDay { windows.append(percentWindow(id: "week", span: .week, window)) }
        if let extra = limits?.extraUsage, let month = monthWindow(extra, now: now) { windows.append(month) }
        return .ok(plan: usage.subscriptionType.map { currentPlan(profile) ?? $0 }, windows: windows, credits: [])
    }

    /// Claude Code's own state file, where it keeps the account profile. Only the plan is read from it.
    /// An older setup can still have it under the old name in the config folder, and Claude Code then uses that one.
    static func profileURL(for account: AccountID, home: URL) -> URL {
        let folder = account.absoluteDir(home: home).map { URL(fileURLWithPath: $0) }
        let old = (folder ?? home.appendingPathComponent(".claude")).appendingPathComponent(".config.json")
        if FileManager.default.fileExists(atPath: old.path) { return old }
        return (folder ?? home).appendingPathComponent(".claude.json")
    }

    /// `get_usage` repeats the plan stored at sign-in, so it stays on the old one after a plan change.
    /// Claude Code refreshes the profile about once a day.
    private static func currentPlan(_ profile: Data?) -> String? {
        guard let profile, let type = (try? JSONDecoder().decode(Profile.self, from: profile))?.oauthAccount?.organizationType,
              type.hasPrefix("claude_") else { return nil }
        return String(type.dropFirst("claude_".count))
    }

    static func loginCommand(for account: AccountID) -> String {
        account.dir.map { "CLAUDE_CONFIG_DIR=\($0) claude auth login" } ?? "claude auth login"
    }

    private static func failure(message: String, account: AccountID) -> FetchFailure {
        let lowered = message.lowercased()
        let needsLogin = ["login", "log in", "sign in", "unauthorized", "401", "authenticat"].contains { lowered.contains($0) }
        return needsLogin ? .needsLogin(command: loginCommand(for: account)) : .unexpected(message: message)
    }

    private static func percentWindow(id: String, span: WindowSpan, _ window: Window) -> QuotaWindow {
        let remaining = clamp(100 - window.utilization)
        let reset = window.resetsAt.flatMap(parseISODate)
        if reset == nil, window.utilization == 0 {
            return QuotaWindow(id: id, span: span, state: .unused)
        }
        return QuotaWindow(id: id, span: span, state: .active(remainingPercent: remaining, resetsAt: reset))
    }

    private static func monthWindow(_ extra: Extra, now: Date) -> QuotaWindow? {
        guard extra.isEnabled == true, let limit = extra.monthlyLimit else { return nil }
        let scale = pow(10, Double(extra.decimalPlaces ?? 0))
        let used = Decimal(extra.usedCredits ?? 0) / Decimal(scale)
        let capped = Decimal(limit) / Decimal(scale)
        let utilization = extra.utilization ?? (limit > 0 ? (extra.usedCredits ?? 0) / limit * 100 : 0)
        let spend = Spend(used: used, limit: capped, currency: extra.currency ?? "USD")
        return QuotaWindow(
            id: "month", span: .month,
            state: .active(remainingPercent: clamp(100 - utilization), resetsAt: startOfNextMonthUTC(after: now)),
            spend: spend)
    }

    private struct Profile: Decodable {
        struct Account: Decodable { let organizationType: String? }
        let oauthAccount: Account?
    }
    private struct Envelope: Decodable { let response: Outer }
    private struct Outer: Decodable {
        let subtype: String
        let error: String?
        let response: Usage?
    }
    private struct Usage: Decodable {
        let subscriptionType: String?
        let rateLimits: Limits?
    }
    private struct Limits: Decodable {
        let fiveHour: Window?
        let sevenDay: Window?
        let extraUsage: Extra?
    }
    private struct Window: Decodable {
        let utilization: Double
        let resetsAt: String?
    }
    private struct Extra: Decodable {
        let isEnabled: Bool?
        let monthlyLimit: Double?
        let usedCredits: Double?
        let utilization: Double?
        let currency: String?
        let decimalPlaces: Int?
    }
}

func clamp(_ percent: Double) -> Double { min(100, max(0, percent)) }

func parseISODate(_ text: String) -> Date? {
    let plain = ISO8601DateFormatter()
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return plain.date(from: text) ?? fractional.date(from: text)
}

func startOfNextMonthUTC(after date: Date) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let start = calendar.dateInterval(of: .month, for: date)!.start
    return calendar.date(byAdding: .month, value: 1, to: start)!
}
