import Foundation

/// Times the way the panel writes them.
public enum Times {
    public static func ago(_ since: Date, _ now: Date) -> String {
        let m = Int(now.timeIntervalSince(since) / 60)
        if m < 1 { return "now" }
        if m < 60 { return "\(m) min" }
        if m < 1440 { return "\(Int((Double(m) / 60).rounded())) h" }
        let d = m / 1440
        return d == 1 ? "1 day" : "\(d) days"
    }

    /// How long something took: "2 h 13 min".
    public static func length(_ t: TimeInterval) -> String {
        let m = max(1, Int((t / 60).rounded()))
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    public static func at(_ since: Date, _ now: Date, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(timeZone: calendar.timeZone)
        style = now.timeIntervalSince(since) < 86400 ? style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits) : style.day().month(.abbreviated)
        style.locale = Locale(identifier: "en_GB")
        return since.formatted(style)
    }
}
