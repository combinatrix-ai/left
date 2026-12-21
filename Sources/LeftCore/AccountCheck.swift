import Foundation

/// The result of one real fetch for an account that may not be configured yet.
public enum AccountCheck {
    /// Plain text for `left accounts check`: plan and every window's percent left, or what to do about the failure.
    public static func lines(_ status: AccountStatus) -> [String] {
        switch status {
        case .ok(let plan, let windows, _):
            ["ok" + (plan.map { " (\($0))" } ?? "")] + windows.map { "  \($0.id): \(percentText($0))" }
        case .failed(let failure):
            ["failed: " + Renderer.summary(failure)] + (Renderer.fix(failure).map { ["  run: \($0)"] } ?? [])
        }
    }

    public static func exitCode(_ status: AccountStatus) -> Int32 {
        if case .ok = status { 0 } else { 2 }
    }

    public static func percentText(_ window: QuotaWindow) -> String {
        switch window.state {
        case .active(let percent, _): "\(Int(percent.rounded()))% left"
        case .unused: "100% left (unused)"
        case .disabled(let reason): "disabled (\(reason))"
        }
    }
}
