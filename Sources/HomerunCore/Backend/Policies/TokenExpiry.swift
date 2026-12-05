import Foundation

/// Fine-grained tokens expire. GitHub reports when on every response; the agent warns this many
/// days ahead.
public enum TokenExpiry {
    public static let warningDays = 14

    /// Parses `2027-01-02 20:06:15 UTC`, the format of `github-authentication-token-expiration`.
    public static func parse(_ header: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd HH:mm:ss zzz", "yyyy-MM-dd HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: header) { return date }
        }
        return nil
    }

    /// A warning for a person, or nil when the token is good for longer than ``warningDays``.
    public static func warning(expiresAt: Date, now: Date = Date()) -> String? {
        let seconds = expiresAt.timeIntervalSince(now)
        if seconds <= 0 { return "The GitHub token has expired. Create a new one and add it with `homerun token set`." }
        let days = Int(seconds / 86_400)
        guard days < warningDays else { return nil }
        let when = days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days"
        return "The GitHub token expires \(when). Create a new one before then and add it with `homerun token set`."
    }
}
