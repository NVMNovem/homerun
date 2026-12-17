import Foundation

/// What the agent writes to the `HOMERUN_HEARTBEAT` Actions variable every minute while it serves,
/// so workflows on the token path (no Homerun service, so no watchdog) can tell whether this Mac
/// is there. The `NVMNovem/homerun-route` action reads it and picks Homerun or a GitHub-hosted
/// runner (``RoutePolicy``). Compact JSON, for example `{"at":1766005200,"os":["linux"],"v":1}`.
public struct Heartbeat: Sendable, Equatable, Codable {
    public static let formatVersion = 1

    /// Format version, so the action can refuse a value it does not understand.
    public var v: Int
    /// When it was written, in seconds since 1970 (UTC).
    public var at: Int
    /// The operating systems this Mac serves right now (`linux`, `macos`). Empty: it stopped on
    /// purpose, so workflows fall back at once instead of after the heartbeat goes stale.
    public var os: [String]

    public init(at date: Date, os: [RunnerOS]) {
        v = Self.formatVersion
        at = Int(date.timeIntervalSince1970)
        self.os = Array(Set(os.map(\.heartbeatName))).sorted()
    }

    /// A heartbeat that says this Mac stopped serving.
    public static func stopped(at date: Date) -> Heartbeat { Heartbeat(at: date, os: []) }

    /// The variable's value.
    public var encoded: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Encoding three plain fields cannot fail.
        return String(decoding: (try? encoder.encode(self)) ?? Data(), as: UTF8.self)
    }

    /// Nil for anything that is not a heartbeat this version understands.
    public static func parse(_ value: String?) -> Heartbeat? {
        guard let value, let data = value.data(using: .utf8),
              let heartbeat = try? JSONDecoder().decode(Heartbeat.self, from: data),
              heartbeat.v == formatVersion else { return nil }
        return heartbeat
    }

    public var date: Date { Date(timeIntervalSince1970: TimeInterval(at)) }
}

/// The heartbeat variable's settings. Nil in ``PoolConfiguration``: not written.
public struct HeartbeatVariable: Sendable, Equatable, Codable {
    public static let defaultName = "HOMERUN_HEARTBEAT"

    public var name: String
    /// How often it is written while serving.
    public var intervalSeconds: Int

    public init(name: String = HeartbeatVariable.defaultName, intervalSeconds: Int = 60) {
        self.name = name
        self.intervalSeconds = intervalSeconds
    }
}

public extension RunnerOS {
    /// The name in a heartbeat and in the route action's `os` input.
    var heartbeatName: String { self == .linux ? "linux" : "macos" }
}
