import ArgumentParser
import Foundation
import HomerunCore

/// `homerun check-workflow`: finds jobs that would run on Homerun but need Docker (M3.4).
struct CheckWorkflow: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check-workflow",
        abstract: "Find jobs that run on Homerun but use container: or services:.",
        discussion: "homerun check-workflow .github/workflows/*.yml")

    @Argument(help: "Workflow files.") var files: [String]

    func run() async throws {
        let env = CLIEnvironment.current
        var refused = 0, found = 0
        for file in files {
            let path = (file as NSString).expandingTildeInPath
            guard let yaml = try? String(contentsOfFile: path, encoding: .utf8) else { throw fail("cannot read \(file)") }
            for finding in WorkflowCheck.unsupportedJobs(in: yaml) {
                env.output.line("\(file): \(finding.message)")
                found += 1
                if finding.runsOn == .homerun { refused += 1 }
            }
        }
        if found == 0 { env.output.line("No job that runs on Homerun needs Docker.") }
        if refused > 0 { throw ExitCode.failure }
    }
}
