import Foundation

/// One image build, as the app and `homerun status` show it.
public struct ImageBuild: Sendable, Equatable, Codable, Identifiable {
    public enum Phase: String, Sendable, Equatable, Codable {
        /// Waiting until running jobs leave room for the build VM.
        case waitingForMemory
        case downloading
        /// Installing macOS from its download (macOS environments, once per macOS version).
        case installing
        case building
        case succeeded
        case failed
        case cancelled

        public var isFinished: Bool { self == .succeeded || self == .failed || self == .cancelled }
    }

    public var id: String { environment }
    public var environment: String
    public var phase: Phase
    /// What is happening, or why it failed, for a person.
    public var detail: String?
    /// 0...1 while downloading or installing.
    public var progress: Double?
    public var steps: [BuildStep]
    public var changes: [String]
    public var startedAt: Date
    public var finishedAt: Date?

    public init(environment: String, phase: Phase, detail: String? = nil, progress: Double? = nil,
                steps: [BuildStep] = [], changes: [String] = [], startedAt: Date = Date(), finishedAt: Date? = nil) {
        self.environment = environment
        self.phase = phase
        self.detail = detail
        self.progress = progress
        self.steps = steps
        self.changes = changes
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    /// The step that failed, if one did.
    public var failedStep: BuildStep? { steps.first { $0.state == .failed } }

    /// The log name of a build: `homerun logs build-<environment>`.
    public static func logName(_ environment: String) -> String { "build-\(environment)" }
}

public struct BuildStep: Sendable, Equatable, Codable {
    public enum State: String, Sendable, Equatable, Codable { case pending, running, done, failed }
    public var name: String
    public var state: State

    public init(_ name: String, _ state: State = .pending) {
        self.name = name
        self.state = state
    }
}

/// Splits a build's output into steps: every `== HH:MM:SS <name>` line starts one.
public struct BuildLog: Sendable, Equatable {
    public private(set) var steps: [BuildStep]
    private var partial = ""

    /// `expected`: the steps the script will print, shown as pending until they start.
    public init(expected: [String]) {
        steps = expected.map { BuildStep($0) }
    }

    /// Feeds output as it arrives (any chunking).
    public mutating func feed(_ text: String) {
        partial += text
        while let newline = partial.firstIndex(of: "\n") {
            let line = String(partial[..<newline])
            partial = String(partial[partial.index(after: newline)...])
            consume(line)
        }
    }

    private mutating func consume(_ line: String) {
        guard let name = Self.stepName(line) else { return }
        for i in steps.indices where steps[i].state == .running { steps[i].state = .done }
        guard name != "done" else { return }
        if let i = steps.firstIndex(where: { $0.name == name && $0.state == .pending }) {
            // Anything skipped before it is done too (a step with nothing to do may print nothing).
            for j in steps.indices where j < i && steps[j].state == .pending { steps[j].state = .done }
            steps[i].state = .running
        } else {
            steps.append(BuildStep(name, .running))
        }
    }

    /// Marks the end: on success every step is done; otherwise the running step (or, if none ran,
    /// the first) failed.
    public mutating func finish(success: Bool) {
        if !partial.isEmpty { consume(partial); partial = "" }
        if success {
            for i in steps.indices { steps[i].state = .done }
        } else if let i = steps.firstIndex(where: { $0.state == .running }) ?? steps.firstIndex(where: { $0.state == .pending }) {
            steps[i].state = .failed
        }
    }

    static func stepName(_ line: String) -> String? {
        guard line.hasPrefix("== ") else { return nil }
        let rest = line.dropFirst(3)
        let parts = rest.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 8, parts[0].filter({ $0 == ":" }).count == 2 else { return nil }
        return String(parts[1]).trimmingCharacters(in: .whitespaces)
    }
}
