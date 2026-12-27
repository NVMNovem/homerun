import Foundation

/// Checks a workflow file for Homerun: jobs it cannot run (`container:` and `services:` need Docker,
/// which Homerun's VMs do not have, M3.4), labels no runner has, a public repository and a missing
/// fallback (M5.5). `homerun check-workflow` and the MCP server share it. A light reading of the YAML (indentation and
/// keys), enough for workflow files as people write them.
public enum WorkflowCheck {
    public struct Finding: Sendable, Equatable {
        public enum RunsOn: Sendable, Equatable {
            /// `runs-on` names Homerun (a `homerun` label or the routing variable).
            case homerun
            /// `runs-on` is an expression that may pick Homerun (the route action's output).
            case maybe
        }

        public var job: String
        /// `container`, `services`, or both.
        public var keys: [String]
        public var runsOn: RunsOn

        public var message: String {
            let what = keys.map { "\($0):" }.joined(separator: " and ")
            let lead = runsOn == .homerun ? "runs on Homerun" : "may run on Homerun"
            return "\(job) \(lead) but uses \(what), which needs Docker. Homerun VMs have no Docker: install what the job needs in an environment and use run: steps, or keep this job on a GitHub-hosted runner."
        }
    }

    public static func unsupportedJobs(in yaml: String) -> [Finding] {
        jobs(in: yaml).compactMap(unsupported)
    }

    private static func unsupported(_ job: Job) -> Finding? {
        guard !job.dockerKeys.isEmpty else { return nil }
        let lowered = job.runsOn.lowercased()
        if lowered.contains("homerun") { return Finding(job: job.name, keys: job.dockerKeys, runsOn: .homerun) }
        return lowered.contains("${{") ? Finding(job: job.name, keys: job.dockerKeys, runsOn: .maybe) : nil
    }

    // MARK: The whole check

    /// Something about a workflow the person should know before its jobs go to Homerun.
    public struct Problem: Sendable, Equatable, Codable {
        public enum Severity: String, Sendable, Equatable, Codable {
            /// The job cannot run on Homerun as written.
            case error
            /// The job probably does not do what its author means.
            case warning
            /// Works, with something to know.
            case note
        }

        public var severity: Severity
        /// Nil: about the whole workflow.
        public var job: String?
        public var message: String

        public init(_ severity: Severity, job: String? = nil, _ message: String) {
            self.severity = severity
            self.job = job
            self.message = message
        }
    }

    /// What this Mac serves, as far as it is known. Nil fields are not checked.
    public struct Context: Sendable, Equatable {
        /// The labels of each environment's runners.
        public var runnerLabels: [[String]]?
        /// The routing variable this Mac maintains; nil inside a known configuration: none.
        public var fallbackVariable: String?
        /// This Mac writes the heartbeat the route action reads.
        public var writesHeartbeat: Bool
        public var repositoryIsPublic: Bool?

        /// - Parameter configuration: nil when nothing is set up here or the agent cannot be asked.
        public init(configuration: PoolConfiguration? = nil, repositoryIsPublic: Bool? = nil) {
            runnerLabels = configuration.map { c in c.environments.map { LabelPolicy.labels(for: $0, extra: c.extraLabels) } }
            fallbackVariable = configuration?.fallbackVariable?.name
            writesHeartbeat = configuration?.heartbeatVariable != nil
            self.repositoryIsPublic = repositoryIsPublic
        }
    }

    /// Everything wrong with `yaml` for Homerun: jobs that need Docker, labels no runner here has, a
    /// public repository, no way to fall back when the Mac is away, and routing that is not turned on.
    public static func problems(in yaml: String, context: Context = Context()) -> [Problem] {
        var problems: [Problem] = []
        var usesHomerun = false
        let usesRouteAction = yaml.contains("NVMNovem/homerun-route")
        for job in jobs(in: yaml) {
            if let finding = unsupported(job) {
                problems.append(Problem(finding.runsOn == .homerun ? .error : .warning, job: job.name, finding.message))
            }
            if job.runsOn.contains("${{") {
                if let variable = job.variable, variable.uppercased().contains("HOMERUN") || variable == context.fallbackVariable {
                    usesHomerun = true
                    problems += variableProblems(variable, job: job, context: context)
                } else if usesRouteAction, job.runsOn.contains("needs.") {
                    usesHomerun = true
                    if context.runnerLabels != nil && !context.writesHeartbeat {
                        problems.append(Problem(.warning, job: job.name, "\(job.name) is routed by the heartbeat, which this Mac does not write, so it always runs on GitHub-hosted. Turn the heartbeat on in the Homerun app, GitHub."))
                    }
                }
                continue
            }
            let labels = job.labels
            guard labels.contains(where: { $0.lowercased().hasPrefix(LabelPolicy.product) }) else { continue }
            usesHomerun = true
            if let runners = context.runnerLabels, !runners.contains(where: { LabelPolicy.matches(job: labels, runner: $0) }) {
                let have = runners.map { "[\($0.joined(separator: ", "))]" }.joined(separator: " and ")
                problems.append(Problem(.warning, job: job.name, "\(job.name) asks for [\(labels.joined(separator: ", "))], and no runner of this Mac has all of those labels, so it waits forever unless another Mac has them. This Mac's runners: \(have)."))
            }
            problems.append(Problem(.note, job: job.name, "\(job.name) has no fallback: it waits while the Mac is away, and GitHub fails it after 24 hours. `homerun route` shows how to fall back to a GitHub-hosted runner."))
        }
        if usesHomerun && context.repositoryIsPublic == true {
            problems.insert(Problem(.error, "The repository is public. \(SafetyGate.publicRepositoryText)"), at: 0)
        }
        return problems
    }

    private static func variableProblems(_ variable: String, job: Job, context: Context) -> [Problem] {
        var problems: [Problem] = []
        if !job.runsOn.contains("||") {
            problems.append(Problem(.warning, job: job.name, "\(job.name) uses vars.\(variable) without a fallback, so it fails while the variable is not set. Write ${{ vars.\(variable) || 'ubuntu-24.04' }}."))
        }
        if context.runnerLabels != nil && context.fallbackVariable != variable {
            problems.append(Problem(.warning, job: job.name, "\(job.name) is routed by vars.\(variable), which this Mac does not set, so it does not come here unless something else sets it. Turn the routing variable on in the Homerun app, GitHub."))
        }
        return problems
    }

    // MARK: Reading the YAML

    private struct Job {
        var name: String
        /// `container` and `services`, as far as the job has them.
        var dockerKeys: [String]
        /// Every line of `runs-on`, a list's items separated by newlines.
        var runsOnLines: [String]

        var runsOn: String { runsOnLines.joined(separator: " ") }

        /// The labels of a `runs-on` without expressions: a name, a list, or a `labels:` key.
        var labels: [String] {
            let texts = runsOnLines.compactMap { line -> String? in
                if line.hasPrefix("group:") { return nil }
                if line.hasPrefix("labels:") { return String(line.dropFirst("labels:".count)) }
                return line.hasPrefix("- ") ? String(line.dropFirst(2)) : line
            }
            return LabelPolicy.normalize(texts.flatMap { $0.split(whereSeparator: { ",[]".contains($0) }) }
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) })
        }

        /// The name in `vars.NAME`, the first one.
        var variable: String? {
            guard let start = runsOn.range(of: "vars.") else { return nil }
            let name = runsOn[start.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            return name.isEmpty ? nil : String(name)
        }
    }

    private static func jobs(in yaml: String) -> [Job] {
        let lines = yaml.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(Line.init).filter { !$0.isBlank }
        guard let jobsIndex = lines.firstIndex(where: { $0.indent == 0 && $0.key == "jobs" }) else { return [] }
        let body = lines[(jobsIndex + 1)...].prefix { $0.indent > 0 }
        guard let jobIndent = body.first?.indent else { return [] }

        var jobs: [Job] = []
        var index = body.startIndex
        while index < body.endIndex {
            let header = body[index]
            index += 1
            guard header.indent == jobIndent, let name = header.key else { continue }
            let jobLines = body[index...].prefix { $0.indent > jobIndent }
            index += jobLines.count
            guard let keyIndent = jobLines.first?.indent else { continue }

            var job = Job(name: name, dockerKeys: [], runsOnLines: [])
            var current: String?
            for line in jobLines {
                // A list may sit at its key's own indentation; its items have no key of the job.
                if line.indent == keyIndent && !line.text.hasPrefix("- ") {
                    current = line.key
                    if let key = current, ["container", "services"].contains(key) { job.dockerKeys.append(key) }
                    if current == "runs-on", !line.value.isEmpty { job.runsOnLines.append(line.value) }
                } else if current == "runs-on" {
                    job.runsOnLines.append(line.text)
                }
            }
            jobs.append(job)
        }
        return jobs
    }

    private struct Line {
        var indent: Int
        var text: String

        init(_ raw: Substring) {
            var text = String(raw)
            // A comment: `#` at the start or after a space (not inside `${{ }}` or a URL fragment).
            if text.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                text = ""
            } else if let range = text.range(of: " #") {
                text = String(text[..<range.lowerBound])
            }
            indent = text.prefix { $0 == " " }.count
            self.text = text.trimmingCharacters(in: .whitespaces)
        }

        var isBlank: Bool { text.isEmpty }

        /// The mapping key on this line (`runs-on` in `runs-on: x`), quotes removed.
        var key: String? {
            guard !text.hasPrefix("-"), let colon = text.firstIndex(of: ":") else { return nil }
            let rest = text[text.index(after: colon)...]
            guard rest.isEmpty || rest.first == " " else { return nil }
            return String(text[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        }

        var value: String {
            guard let colon = text.firstIndex(of: ":") else { return "" }
            return String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
    }
}
