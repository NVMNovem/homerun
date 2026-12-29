import Foundation

/// The one place runner labels are decided. A JIT runner gets exactly the labels it is registered
/// with: GitHub adds neither `self-hosted` nor the OS nor the architecture, and a
/// `runs-on: [self-hosted, …]` job queues forever for a runner that lacks them.
public enum LabelPolicy {
    /// The label every ARM64 Linux runner carries, so `runs-on: [self-hosted, homerun]` finds one.
    public static let product = "homerun"
    /// The label every macOS runner carries instead. GitHub hands a job to any runner that has all
    /// its labels, so a macOS runner with `homerun` would be given the Linux jobs that ask for just
    /// `[self-hosted, homerun]`.
    public static let macProduct = "homerun-macos"

    /// The label every X64 (Intel) Linux runner carries instead, for the same reason: with `homerun`
    /// an idle X64 runner would be given ordinary Linux jobs, which need ARM64 tools or would run
    /// several times slower through Rosetta.
    public static let x64Product = "homerun-x64"

    /// Homerun's own label for runners of `os` and `arch`.
    public static func product(for os: RunnerOS, arch: RunnerArch = .arm64) -> String {
        if os == .macOS { return macProduct }
        return arch == .x64 ? x64Product : product
    }

    /// Whether runners of `environment` take the jobs that ask for just `homerun`.
    public static func takesPlainJobs(_ environment: RunnerEnvironment) -> Bool {
        product(for: environment.os, arch: environment.arch) == product
    }

    /// Labels for a runner of `environment`: `self-hosted`, OS, arch, `homerun` (`homerun-macos` on
    /// macOS, `homerun-x64` on X64), the environment's label, then `extra` without duplicates
    /// (compared case-insensitively, as GitHub does). An extra label never gives a runner another
    /// kind's product label.
    public static func labels(for environment: RunnerEnvironment, extra: [String] = []) -> [String] {
        let own = product(for: environment.os, arch: environment.arch)
        let others = [product, macProduct, x64Product].filter { $0 != own }
        return normalize(required(os: environment.os, arch: environment.arch) + [environment.label] + extra)
            .filter { !others.contains($0.lowercased()) }
    }

    public static func required(os: RunnerOS, arch: RunnerArch) -> [String] {
        ["self-hosted", os.label, arch.label, product(for: os, arch: arch)]
    }

    /// Trims, drops empty labels and case-insensitive duplicates, keeps the first spelling and order.
    public static func normalize(_ labels: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in labels {
            let label = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, seen.insert(label.lowercased()).inserted else { continue }
            out.append(label)
        }
        return out
    }

    /// Throws unless `labels` include every required label. Registration calls this, so a runner
    /// without its base labels can never be registered.
    public static func validate(_ labels: [String], os: RunnerOS, arch: RunnerArch) throws {
        let have = Set(labels.map { $0.lowercased() })
        let missing = required(os: os, arch: arch).filter { !have.contains($0.lowercased()) }
        guard missing.isEmpty else {
            throw HomerunError.invalidConfiguration("runner labels lack \(missing.joined(separator: ", "))")
        }
    }

    /// Whether a runner with `runnerLabels` can take a job that asked for `jobLabels`: every label
    /// the job names must be on the runner. A job must ask for `self-hosted`, `homerun`
    /// (`runs-on: ${{ vars.HOMERUN_RUNNER }}` gives just that), `homerun-macos` or `homerun-x64`;
    /// anything else is for GitHub-hosted runners and never matches.
    public static func matches(job jobLabels: [String], runner runnerLabels: [String]) -> Bool {
        let job = Set(jobLabels.map { $0.lowercased() })
        guard job.contains("self-hosted") || !job.isDisjoint(with: [product, macProduct, x64Product]) else { return false }
        return job.isSubset(of: Set(runnerLabels.map { $0.lowercased() }))
    }

    /// The environment a queued job should run in: the one whose label it names, or the default.
    /// Nil when no environment's runner would match the job.
    public static func environment(for job: QueuedJob, in environments: [RunnerEnvironment],
                                   extra: [String] = []) -> RunnerEnvironment? {
        let named = Set(job.labels.map { $0.lowercased() })
        let ordered = environments.filter { named.contains($0.label.lowercased()) }
            + environments.filter(\.isDefault) + environments
        return ordered.first { matches(job: job.labels, runner: labels(for: $0, extra: extra)) }
    }
}
