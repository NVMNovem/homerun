import Foundation

/// Runs first on every agent start, before anything is served: after a crash or `kill -9`, runners
/// may still be registered on GitHub with no VM behind them (they would look idle and be handed
/// jobs they can never run), VMs and their files may be left over, and the routing variable may
/// still point at this Mac.
public struct Reconciler: Sendable {
    public struct Report: Sendable, Equatable {
        public var removedRunners: [String] = []
        /// Homerun runners from another Mac or another macOS user; left alone, reported.
        public var foreignRunners: [String] = []
        public var removedLeftovers = 0
        public var variableReset = false
        public var problems: [String] = []
    }

    let registry: any RunnerRegistry
    let host: any VirtualMachineHost
    let machineID: String
    let scope: RunnerScope
    let fallbackVariable: FallbackVariable?

    public init(registry: any RunnerRegistry, host: any VirtualMachineHost, machineID: String,
                scope: RunnerScope, fallbackVariable: FallbackVariable?) {
        self.registry = registry
        self.host = host
        self.machineID = machineID
        self.scope = scope
        self.fallbackVariable = fallbackVariable
    }

    /// Never throws: each problem is reported and the rest still runs.
    public func run() async -> Report {
        var report = Report()
        report.removedLeftovers = await host.removeLeftovers()
        let own = RunnerName.prefix(machineID: machineID)
        for target in scope.targets {
            do {
                for runner in try await registry.runners(at: target) where runner.name.hasPrefix(RunnerName.product + "-") {
                    if runner.name.hasPrefix(own) {
                        // This agent owns no VM yet, so every runner with our prefix is an orphan.
                        do {
                            try await registry.remove(at: target, runnerID: runner.id)
                            report.removedRunners.append(runner.name)
                        } catch {
                            report.problems.append("could not remove \(runner.name) at \(target): \(error)")
                        }
                    } else {
                        report.foreignRunners.append(runner.name)
                    }
                }
            } catch {
                report.problems.append("could not list runners at \(target): \(error)")
            }
            if let variable = fallbackVariable {
                do {
                    try await registry.setVariable(at: target, name: variable.name, value: variable.fallbackValue)
                    report.variableReset = true
                } catch {
                    report.problems.append("could not reset \(variable.name) at \(target): \(error)")
                }
            }
        }
        return report
    }
}

/// Runner names: `homerun-<machine>-<random>`. The machine part lets the reconciler tell this
/// agent's orphans from another Mac's live runners.
public enum RunnerName {
    public static let product = "homerun"

    public static func prefix(machineID: String) -> String { "\(product)-\(machineID)-" }

    public static func make(machineID: String) -> String {
        prefix(machineID: machineID) + UUID().uuidString.prefix(8).lowercased()
    }
}
