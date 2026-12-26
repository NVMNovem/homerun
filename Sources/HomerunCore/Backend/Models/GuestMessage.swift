import Foundation

/// What `homerun-vm` and the guest agent (`homerun-guest`) in a macOS VM say to each other over
/// vsock: one JSON object per line. The guest speaks first with `hello`; the host answers `start`,
/// which carries the JIT config, and may send `stop`; the guest streams `output` and ends with
/// `exited`.
///
/// The guest agent is part of the image and may be older than Homerun, so everything that is
/// likely to change (the entrypoint) is sent with `start`, and `version` guards the rest.
public enum GuestMessage {
    public static let version = 1
    /// The vsock port the guest agent listens on.
    public static let port: UInt32 = 1024

    /// From the host.
    public enum ToGuest: Sendable, Equatable {
        /// Run `entrypoint` with bash as the runner user, with the JIT config in its environment.
        case start(jitConfig: Redacted<String>, entrypoint: String)
        /// Ask the runner to stop.
        case stop
    }

    /// From the guest.
    public enum FromGuest: Sendable, Equatable {
        case hello(version: Int)
        case output(Data)
        case exited(Int32)
        /// The guest cannot run the runner; the reason is for a person.
        case failed(String)
    }

    /// One flat frame for every message; only the fields a type uses are set.
    private struct Frame: Codable {
        var type: String
        var version: Int?
        var jit: String?
        var entrypoint: String?
        var data: Data?
        var code: Int32?
        var reason: String?
    }

    public static func encode(_ message: ToGuest) -> Data {
        switch message {
        case let .start(jit, entrypoint): line(Frame(type: "start", version: version, jit: jit.value, entrypoint: entrypoint))
        case .stop: line(Frame(type: "stop"))
        }
    }

    public static func encode(_ message: FromGuest) -> Data {
        switch message {
        case let .hello(version): line(Frame(type: "hello", version: version))
        case let .output(data): line(Frame(type: "output", data: data))
        case let .exited(code): line(Frame(type: "exited", code: code))
        case let .failed(reason): line(Frame(type: "failed", reason: reason))
        }
    }

    /// Nil for a line this version does not understand; the reader skips it.
    public static func decodeToGuest(_ line: Data) -> ToGuest? {
        guard let frame = try? JSONDecoder().decode(Frame.self, from: line) else { return nil }
        switch frame.type {
        case "start":
            guard let jit = frame.jit, !jit.isEmpty, let entrypoint = frame.entrypoint else { return nil }
            return .start(jitConfig: Redacted(jit), entrypoint: entrypoint)
        case "stop": return .stop
        default: return nil
        }
    }

    public static func decodeFromGuest(_ line: Data) -> FromGuest? {
        guard let frame = try? JSONDecoder().decode(Frame.self, from: line) else { return nil }
        switch frame.type {
        case "hello": return frame.version.map { .hello(version: $0) }
        case "output": return frame.data.map { .output($0) }
        case "exited": return frame.code.map { .exited($0) }
        case "failed": return .failed(frame.reason ?? "unknown")
        default: return nil
        }
    }

    private static func line(_ frame: Frame) -> Data {
        // Encoding plain fields cannot fail. JSON escapes newlines, so a frame is always one line.
        var data = (try? JSONEncoder().encode(frame)) ?? Data("{}".utf8)
        data.append(0x0A)
        return data
    }
}
