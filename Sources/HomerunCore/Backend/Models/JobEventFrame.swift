import Foundation

/// The frames of the Homerun service's `GET /v1/events` WebSocket (`Docs/API.md` in
/// NVMNovem/homerun-service). One JSON object per text frame, told apart by `type`.
public enum JobEventFrame {

    public struct Target: Codable, Sendable, Equatable {
        public var owner: String
        public var repository: String?

        public init(_ target: RunnerTarget) {
            switch target {
            case let .organization(org): owner = org; repository = nil
            case let .repository(o, r): owner = o; repository = r
            }
        }
    }

    public struct Variable: Codable, Sendable, Equatable {
        public var name: String
        public var serving_value: String
        public var fallback_value: String

        public init(_ variable: FallbackVariable) {
            name = variable.name
            serving_value = variable.servingValue
            fallback_value = variable.fallbackValue
        }
    }

    public struct Hello: Codable, Sendable, Equatable {
        public var type = "hello"
        public var mac: String
        public var targets: [Target]
        public var variable: Variable?
        public var limit_seconds: Int?
        public var serving: Bool

        public init(mac: String, targets: [RunnerTarget], variable: FallbackVariable?, limitSeconds: Int? = nil, serving: Bool) {
            self.mac = mac
            self.targets = targets.map(Target.init)
            self.variable = variable.map(Variable.init)
            self.limit_seconds = limitSeconds
            self.serving = serving
        }
    }

    public struct Heartbeat: Codable, Sendable, Equatable {
        public var type = "heartbeat"
        public var serving: Bool
        public init(serving: Bool) { self.serving = serving }
    }

    public struct Bye: Codable, Sendable, Equatable {
        public var type = "bye"
        public init() {}
    }

    public struct Welcome: Codable, Sendable, Equatable {
        public var type = "welcome"
        public var heartbeat_seconds: Int
        public var limit_seconds: Int
        public var fallback_active: [String]

        public init(heartbeat_seconds: Int, limit_seconds: Int, fallback_active: [String]) {
            self.heartbeat_seconds = heartbeat_seconds
            self.limit_seconds = limit_seconds
            self.fallback_active = fallback_active
        }
    }

    public struct Job: Codable, Sendable, Equatable {
        public var type = "job"
        public var action: String
        public var repository: String
        public var id: Int
        public var run_id: Int
        public var labels: [String]

        public init(action: String, repository: String, id: Int, run_id: Int, labels: [String]) {
            self.action = action
            self.repository = repository
            self.id = id
            self.run_id = run_id
            self.labels = labels
        }

        public var queuedJob: QueuedJob? {
            RunnerTarget(repository: repository).map { QueuedJob(id: id, runID: run_id, labels: labels, target: $0) }
        }
    }

    public struct Refusal: Codable, Sendable, Equatable {
        public var type = "error"
        public var reason: String
        public init(reason: String) { self.reason = reason }
    }

    /// A frame from the service.
    public enum Incoming: Sendable, Equatable {
        case welcome(Welcome)
        case job(Job)
        case refusal(String)
        case other(String)
    }

    public static func decode(_ text: String) -> Incoming {
        struct Envelope: Decodable { var type: String }
        let data = Data(text.utf8)
        let decoder = JSONDecoder()
        guard let type = try? decoder.decode(Envelope.self, from: data).type else { return .other("?") }
        switch type {
        case "welcome": return (try? decoder.decode(Welcome.self, from: data)).map(Incoming.welcome) ?? .other(type)
        case "job": return (try? decoder.decode(Job.self, from: data)).map(Incoming.job) ?? .other(type)
        case "error": return .refusal((try? decoder.decode(Refusal.self, from: data))?.reason ?? "refused")
        default: return .other(type)
        }
    }

    public static func encode(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: (try? encoder.encode(value)) ?? Data("{}".utf8), as: UTF8.self)
    }
}
