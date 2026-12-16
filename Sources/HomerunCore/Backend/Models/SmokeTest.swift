import Foundation

/// The phase 2 smoke job: a tiny workflow the person adds to one of their repositories through
/// GitHub's own "new file" page (so Homerun needs no permission to write code). It runs on push
/// of that file, and on demand, on this Mac's runners. Homerun recognises it by its workflow name
/// in ``JobDetails`` and shows the result.
public enum SmokeTest {
    public static let workflowName = "Homerun smoke test"
    public static let path = ".github/workflows/homerun-smoke.yml"

    public static let workflow = """
        # Added by Homerun: checks that this repository's jobs run on a Homerun Mac.
        # Delete this file whenever you like.
        name: \(workflowName)
        on:
          push:
            paths: [\(path)]
          workflow_dispatch:
        jobs:
          smoke:
            runs-on: [self-hosted, homerun]
            timeout-minutes: 15
            steps:
              - name: Show the machine
                run: uname -a && cat /etc/os-release
              - name: Show Swift
                run: swift --version

        """

    /// GitHub's page that creates the workflow file on `branch`, prefilled. The person reviews
    /// and commits it there.
    public static func newFileURL(repository: String, branch: String) -> URL? {
        let parts = repository.split(separator: "/")
        guard parts.count == 2, !branch.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "github.com"
        components.path = "/\(parts[0])/\(parts[1])/new/\(branch)"
        components.queryItems = [URLQueryItem(name: "filename", value: path), URLQueryItem(name: "value", value: workflow)]
        return components.url
    }

    /// The run's page, to start it again with "Run workflow".
    public static func workflowURL(repository: String) -> URL? {
        URL(string: "https://github.com/\(repository)/actions/workflows/homerun-smoke.yml")
    }

    public enum Progress: Sendable, Equatable {
        /// No smoke job since `since` yet.
        case waiting
        case running(RunnerSnapshot)
        case finished(FinishedJob)
    }

    /// The newest smoke job in `repository` that started or finished after `since`.
    public static func progress(in status: RunnerPoolStatus?, repository: String, since: Date) -> Progress {
        func isSmoke(_ details: JobDetails?) -> Bool {
            details?.workflow == workflowName && details?.repository.lowercased() == repository.lowercased()
        }
        if let finished = status?.recentJobs.first(where: { isSmoke($0.details) && $0.finishedAt >= since }) {
            return .finished(finished)
        }
        if let running = status?.runners.first(where: { isSmoke($0.details) }) {
            return .running(running)
        }
        return .waiting
    }
}
