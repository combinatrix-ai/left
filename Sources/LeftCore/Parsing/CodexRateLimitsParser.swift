import Foundation

/// Parses the JSON-RPC response to Codex app-server's `account/rateLimits/read`.
public enum CodexRateLimitsParser {
    public static func parse(_ data: Data, account: AccountID) -> AccountStatus {
        let envelope: Envelope
        do { envelope = try JSONDecoder().decode(Envelope.self, from: data) } catch {
            return .failed(.unexpected(message: "unreadable codex rate limit response"))
        }
        if let error = envelope.error {
            if error.needsLogin { return .failed(.needsLogin(command: loginCommand(for: account))) }
            return .failed(.unexpected(message: error.message ?? "codex returned an error"))
        }
        guard let result = envelope.result, let limits = result.rateLimits else {
            return .failed(.unexpected(message: "codex returned no rate limits"))
        }
        var windows: [QuotaWindow] = []
        for slot in [limits.primary, limits.secondary] {
            guard let slot, let window = percentWindow(slot), !windows.contains(where: { $0.id == window.id }) else { continue }
            windows.append(window)
        }
        if let individual = limits.individualLimit, let window = monthWindow(individual) { windows.append(window) }
        let credits = (result.rateLimitResetCredits?.credits ?? [])
            .filter { $0.status == "available" }
            .map { ResetCredit(id: $0.id, title: $0.title ?? "Rate limit reset", grantedAt: date($0.grantedAt), expiresAt: date($0.expiresAt)) }
        return .ok(plan: limits.planType, windows: windows, credits: credits)
    }

    static func loginCommand(for account: AccountID) -> String {
        account.dir.map { "CODEX_HOME=\($0) codex login" } ?? "codex login"
    }

    private static func date(_ epoch: Double?) -> Date? { epoch.map { Date(timeIntervalSince1970: $0) } }

    private static func span(minutes: Int) -> WindowSpan {
        if minutes >= 40_000 { return .month }
        return minutes <= 720 ? .fiveHour : .week
    }

    private static func percentWindow(_ slot: Slot) -> QuotaWindow? {
        let span = span(minutes: slot.windowDurationMins ?? 10080)
        let id = span == .fiveHour ? "5h" : span == .week ? "week" : "month"
        let reset = date(slot.resetsAt)
        if reset == nil, slot.usedPercent == 0 { return QuotaWindow(id: id, span: span, state: .unused) }
        return QuotaWindow(id: id, span: span, state: .active(remainingPercent: clamp(100 - slot.usedPercent), resetsAt: reset))
    }

    private static func monthWindow(_ limit: Individual) -> QuotaWindow? {
        guard let used = Decimal(string: limit.used), let cap = Decimal(string: limit.limit) else { return nil }
        let spend = Spend(used: used, limit: cap, currency: limit.unit)
        return QuotaWindow(
            id: "month", span: .month,
            state: .active(remainingPercent: clamp(limit.remainingPercent), resetsAt: date(limit.resetsAt)),
            spend: spend)
    }

    private struct Envelope: Decodable {
        let result: Result?
        let error: RPCError?
    }
    private struct RPCError: Decodable {
        let message: String?
        let data: ErrorData?

        /// A refresh that failed says so in `data`. An expired access token arrives only as the usage
        /// endpoint's 401, folded into `message`.
        var needsLogin: Bool {
            if data?.action == "relogin" || data?.statusCode == 401 { return true }
            let text = message ?? ""
            return text.contains("401 Unauthorized") || text.contains("token_expired")
        }
    }
    private struct ErrorData: Decodable {
        let action: String?
        let statusCode: Int?
    }
    private struct Result: Decodable {
        let rateLimits: Limits?
        let rateLimitResetCredits: Credits?
    }
    private struct Limits: Decodable {
        let primary: Slot?
        let secondary: Slot?
        let individualLimit: Individual?
        let planType: String?
    }
    private struct Slot: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Double?
    }
    private struct Individual: Decodable {
        let unit: String
        let limit: String
        let used: String
        let remainingPercent: Double
        let resetsAt: Double?
    }
    private struct Credits: Decodable { let credits: [Credit] }
    private struct Credit: Decodable {
        let id: String
        let status: String
        let title: String?
        let grantedAt: Double?
        let expiresAt: Double?
    }
}
