import ArgumentParser
import Foundation
import HomerunCore

/// `homerun check-workflow`: finds jobs that would run on Homerun but need Docker (M3.4), and, on a
/// Mac that is set up, labels no runner has and routing that is not turned on (M5.5).
struct CheckWorkflow: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "check-workflow",
        abstract: "Check workflow files for Homerun: container: or services:, labels no runner has, a missing fallback.",
        discussion: """
            homerun check-workflow .github/workflows/*.yml
            Labels and routing are checked against what this Mac serves, once it is set up. Fails when
            a job cannot run on Homerun; warnings and notes do not fail.
            """)

    @Argument(help: "Workflow files.") var files: [String]
    @Option(name: .customLong("repo"), help: "The repository, OWNER/NAME, to check that it is private.") var repository: String?

    func validate() throws {
        if let repository, RunnerTarget(repository: repository) == nil { throw ValidationError("\(repository) is not OWNER/NAME.") }
    }

    func run() async throws {
        let env = CLIEnvironment.current
        let context = await env.workflowContext(repository: repository)
        var refused = false, needsDocker = false
        for file in files {
            let path = (file as NSString).expandingTildeInPath
            guard let yaml = try? String(contentsOfFile: path, encoding: .utf8) else { throw fail("cannot read \(file)") }
            needsDocker = needsDocker || !WorkflowCheck.unsupportedJobs(in: yaml).isEmpty
            for problem in WorkflowCheck.problems(in: yaml, context: context) {
                env.output.line("\(file): \(problem.severity.rawValue): \(problem.message)")
                refused = refused || problem.severity == .error
            }
        }
        if !needsDocker { env.output.line("No job that runs on Homerun needs Docker.") }
        if repository != nil, context.repositoryIsPublic == nil {
            env.output.line("Could not check whether \(repository!) is private: this Mac's GitHub access does not list it.")
        }
        if refused { throw ExitCode.failure }
    }
}
