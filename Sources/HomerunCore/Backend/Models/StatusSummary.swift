import Foundation

/// What the menu bar and the Overview say about this Mac in one glance. Worked out here from the
/// agent's status so the wording is tested on Linux.
public struct StatusSummary: Sendable, Equatable {
    public enum Tone: String, Sendable, Equatable {
        /// Serving, nothing running.
        case idle
        /// At least one job is running.
        case working
        /// Not serving on purpose, or not set up yet.
        case off
        /// Something needs the person.
        case attention
    }

    public var tone: Tone
    public var title: String
    public var detail: String?
    /// SF Symbol for the menu bar and the Overview header.
    public var symbolName: String

    public init(tone: Tone, title: String, detail: String? = nil, symbolName: String) {
        self.tone = tone
        self.title = title
        self.detail = detail
        self.symbolName = symbolName
    }

    /// - Parameters:
    ///   - status: the agent's status; nil when the agent cannot be reached.
    ///   - facts: the agent's system facts, for the credential; nil when unknown.
    ///   - configuration: what this Mac serves; nil when nothing is set up.
    public static func make(status: RunnerPoolStatus?, facts: SystemFacts?,
                            configuration: PoolConfiguration?) -> StatusSummary {
        guard let status else {
            return StatusSummary(tone: .attention, title: "Agent not running",
                                 detail: "Open Homerun to start it.", symbolName: "exclamationmark.triangle")
        }
        guard let configuration else {
            return StatusSummary(tone: .off, title: "Not set up",
                                 detail: "Open Homerun to finish setting up.", symbolName: "circle.dashed")
        }
        if facts?.credential == SystemFacts.Credential.none {
            return StatusSummary(tone: .attention, title: "Not signed in",
                                 detail: "Sign in to GitHub in Homerun.", symbolName: "person.crop.circle.badge.exclamationmark")
        }
        if let problem = status.problem {
            return StatusSummary(tone: .attention, title: status.serving ? "Serving with a problem" : "Not serving",
                                 detail: problem, symbolName: "exclamationmark.triangle")
        }
        guard status.serving else {
            return StatusSummary(tone: .off, title: "Paused", detail: "Not taking jobs.", symbolName: "pause.circle")
        }
        let memory = "\(gigabytes(status.usedBytes)) of \(gigabytes(status.budgetBytes)) in use"
        let busy = status.busyCount
        if busy > 0 {
            return StatusSummary(tone: .working, title: busy == 1 ? "Running 1 job" : "Running \(busy) jobs",
                                 detail: status.paused.map { "\(memory). No new jobs: \($0)" } ?? memory,
                                 symbolName: "play.circle.fill")
        }
        if let paused = status.paused {
            return StatusSummary(tone: .off, title: "Paused", detail: paused, symbolName: "pause.circle")
        }
        if let build = status.builds.first(where: { !$0.phase.isFinished }) {
            return StatusSummary(tone: .working, title: "Building the \(build.environment) image",
                                 detail: build.detail, symbolName: "hammer.circle")
        }
        let waiting: String
        switch configuration.scope {
        case let .organization(name, _):
            let ready = status.runners.filter { $0.state == .waiting }.count
            waiting = ready == 1 ? "1 runner ready for \(name)" : "\(ready) runners ready for \(name)"
        case let .repositories(list):
            waiting = list.count == 1 ? "Watching \(list[0])" : "Watching \(list.count) repositories"
        }
        return StatusSummary(tone: .idle, title: "Waiting for jobs", detail: waiting, symbolName: "checkmark.circle")
    }
}

/// "8 GB", or "7.5 GB" when it is not whole.
public func gigabytes(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / Double(UInt64.gibibyte)
    return gb == gb.rounded() ? "\(Int(gb)) GB" : String(format: "%.1f GB", gb)
}
