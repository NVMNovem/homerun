import Foundation

/// Where a job goes on the token path: to Homerun while this Mac's heartbeat is fresh, else to a
/// GitHub-hosted runner. The `NVMNovem/homerun-route` action makes the same decision in bash;
/// this is the reference it is tested against, and what the app uses to say what a workflow
/// would do right now.
public enum RoutePolicy {
    /// A heartbeat older than this counts as gone: three missed writes at the default interval.
    public static let defaultMaxAgeSeconds = 180
    /// A heartbeat this far in the future is not trusted (a clock that is badly wrong).
    public static let allowedClockSkewSeconds = 60

    public enum Reason: String, Sendable, Equatable {
        case fresh, missing, malformed, stale, stopped
        /// Fresh, but this Mac does not serve the job's operating system.
        case otherOS = "other-os"
    }

    public struct Route: Sendable, Equatable {
        /// `runs-on` as JSON, for `fromJSON(...)` in the workflow.
        public var runsOn: String
        public var onHomerun: Bool
        public var reason: Reason
    }

    /// Labels a job routed to Homerun asks for.
    public static func defaultLabels(os: RunnerOS) -> [String] { ["self-hosted", LabelPolicy.product(for: os), os.label] }

    /// The GitHub-hosted runner a job falls back to.
    public static func defaultFallback(os: RunnerOS) -> String { os == .linux ? "ubuntu-24.04" : "macos-15" }

    public static func route(heartbeat value: String?, os: RunnerOS, now: Date,
                             maxAgeSeconds: Int = defaultMaxAgeSeconds,
                             labels: [String]? = nil, fallback: String? = nil) -> Route {
        let reason = decide(value, os: os, now: now, maxAgeSeconds: maxAgeSeconds)
        if reason == .fresh {
            return Route(runsOn: json(labels ?? defaultLabels(os: os)), onHomerun: true, reason: reason)
        }
        let fallback = fallback ?? defaultFallback(os: os)
        // A fallback given as a JSON list (several labels) is passed through as it is.
        let runsOn = fallback.hasPrefix("[") ? fallback : json(fallback)
        return Route(runsOn: runsOn, onHomerun: false, reason: reason)
    }

    static func decide(_ value: String?, os: RunnerOS, now: Date, maxAgeSeconds: Int) -> Reason {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .missing }
        guard let heartbeat = Heartbeat.parse(value) else { return .malformed }
        let age = Int(now.timeIntervalSince1970) - heartbeat.at
        if age < -allowedClockSkewSeconds { return .malformed }
        if age > maxAgeSeconds { return .stale }
        if heartbeat.os.isEmpty { return .stopped }
        return heartbeat.os.contains(os.heartbeatName) ? .fresh : .otherOS
    }

    private static func json(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }
}
