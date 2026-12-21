import Foundation

/// Parses `agy usage --json`.
public enum AntigravityUsageParser {
    public static func parse(_ data: Data) -> AccountStatus {
        let output: Output
        do { output = try JSONDecoder().decode(Output.self, from: data) } catch {
            return .failed(.unexpected(message: "unreadable agy usage output"))
        }
        let windows = output.command.data.groups.flatMap { group in
            group.buckets.compactMap { window($0, group: shortName(group.name)) }
        }
        return .ok(plan: nil, windows: windows, credits: [])
    }

    /// The 5h window of the "Claude and GPT" group. It is small: one "hi" took about 3% of it and 1.5% of its week.
    public static let smallFiveHourID = "cgpt-5h"

    private static let ids = [
        "gemini-weekly": ("gemini-week", WindowSpan.week), "gemini-5h": ("gemini-5h", .fiveHour),
        "3p-weekly": ("cgpt-week", .week), "3p-5h": ("cgpt-5h", .fiveHour),
    ]

    private static func shortName(_ name: String) -> String {
        name.hasSuffix(" models") ? String(name.dropLast(" models".count)) : name.replacingOccurrences(of: " Models", with: "")
    }

    private static func window(_ bucket: Bucket, group: String) -> QuotaWindow? {
        let span = bucket.window == "5h" ? WindowSpan.fiveHour : .week
        let (id, resolvedSpan) = ids[bucket.id] ?? (bucket.id, span)
        let state: WindowState
        if bucket.disabled == true {
            state = .disabled(reason: "suspended by provider")
        } else if let reset = bucket.resetTime.flatMap(parseISODate), reset.timeIntervalSince1970 > 86_400 {
            state = .active(remainingPercent: clamp(bucket.remainingFraction * 100), resetsAt: reset)
        } else {
            state = .unused
        }
        return QuotaWindow(id: id, span: resolvedSpan, group: group, state: state)
    }

    private struct Output: Decodable { let command: Command }
    private struct Command: Decodable { let data: DataBlock }
    private struct DataBlock: Decodable { let groups: [Group] }
    private struct Group: Decodable {
        let name: String
        let buckets: [Bucket]
    }
    private struct Bucket: Decodable {
        let id: String
        let window: String
        let remainingFraction: Double
        let resetTime: String?
        let disabled: Bool?

        enum CodingKeys: String, CodingKey {
            case id, window, disabled
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }
}
