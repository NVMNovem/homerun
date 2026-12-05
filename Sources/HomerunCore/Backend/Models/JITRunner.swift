import Foundation

/// A runner GitHub registered for exactly one job.
public struct JITRunner: Sendable, Equatable {
    /// GitHub's id for the runner, used to ask whether it is busy and to remove it.
    public let id: Int
    public let name: String
    public let target: RunnerTarget
    /// The opaque blob the runner starts with. A credential: it only ever leaves this value to go
    /// into the VM helper's stdin.
    public let encodedConfiguration: Redacted<String>

    public init(id: Int, name: String, target: RunnerTarget, encodedConfiguration: Redacted<String>) {
        self.id = id
        self.name = name
        self.target = target
        self.encodedConfiguration = encodedConfiguration
    }
}

/// A runner as GitHub lists it, for reconciling after a crash.
public struct RegisteredRunner: Sendable, Equatable, Decodable {
    public let id: Int
    public let name: String
    public let status: String
    public let busy: Bool

    public init(id: Int, name: String, status: String = "online", busy: Bool = false) {
        self.id = id
        self.name = name
        self.status = status
        self.busy = busy
    }
}

/// A job GitHub has queued and no runner has taken yet.
public struct QueuedJob: Sendable, Equatable {
    public let id: Int
    public let runID: Int
    public let labels: [String]
    public let target: RunnerTarget

    public init(id: Int, runID: Int, labels: [String], target: RunnerTarget) {
        self.id = id
        self.runID = runID
        self.labels = labels
        self.target = target
    }
}
