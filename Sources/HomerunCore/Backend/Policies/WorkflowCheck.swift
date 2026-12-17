import Foundation

/// Finds jobs in a workflow file that Homerun cannot run: `container:` and `services:` need
/// Docker, which Homerun's VMs do not have (M3.4). A light reading of the YAML (indentation and
/// keys), enough for workflow files as people write them; `homerun check-workflow` uses it.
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
        let lines = yaml.split(separator: "\n", omittingEmptySubsequences: false).map(Line.init).filter { !$0.isBlank }
        guard let jobsIndex = lines.firstIndex(where: { $0.indent == 0 && $0.key == "jobs" }) else { return [] }
        let body = lines[(jobsIndex + 1)...].prefix { $0.indent > 0 }
        guard let jobIndent = body.first?.indent else { return [] }

        var findings: [Finding] = []
        var index = body.startIndex
        while index < body.endIndex {
            let header = body[index]
            index += 1
            guard header.indent == jobIndent, let job = header.key else { continue }
            let jobLines = body[index...].prefix { $0.indent > jobIndent }
            index += jobLines.count
            guard let keyIndent = jobLines.first?.indent else { continue }

            var keys: [String] = []
            var runsOnText = ""
            var current: String?
            for line in jobLines {
                if line.indent == keyIndent {
                    current = line.key
                    if let key = current, ["container", "services"].contains(key) { keys.append(key) }
                    if current == "runs-on" { runsOnText += line.value }
                } else if current == "runs-on" {
                    runsOnText += " " + line.text
                }
            }
            guard !keys.isEmpty else { continue }
            let lowered = runsOnText.lowercased()
            if lowered.contains("homerun") {
                findings.append(Finding(job: job, keys: keys, runsOn: .homerun))
            } else if lowered.contains("${{") {
                findings.append(Finding(job: job, keys: keys, runsOn: .maybe))
            }
        }
        return findings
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
