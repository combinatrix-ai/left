import Foundation

public enum TimeFormat {
    /// `2d17h`, `2h31m`, `31m`, `<1m`.
    public static func relative(from now: Date, to date: Date) -> String {
        let seconds = Int(date.timeIntervalSince(now))
        if seconds <= 0 { return "now" }
        let minutes = seconds / 60
        if minutes >= 1440 { return "\(minutes / 1440)d\(minutes % 1440 / 60)h" }
        if minutes >= 60 { return "\(minutes / 60)h\(minutes % 60)m" }
        return minutes == 0 ? "<1m" : "\(minutes)m"
    }

    /// `12/26 14:57` in the given time zone (local by default).
    public static func absolute(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter.string(from: date)
    }

    /// A reset time in the configured form: `2d17h` or `12/22 09:00`.
    public static func reset(_ date: Date, now: Date, format: ResetFormat, timeZone: TimeZone = .current) -> String {
        switch format {
        case .relative: relative(from: now, to: date)
        case .absolute: absolute(date, timeZone: timeZone)
        case .both: "\(relative(from: now, to: date)) · \(absolute(date, timeZone: timeZone))"
        }
    }
}
