import Foundation
import Testing
@testable import HomerunCore

#if os(Linux) || os(macOS)
@Suite struct ProvisionScriptHookTests {
    /// Runs the job-started hook the way the runner does (bash -e) with a pull request's variables.
    @Test func theHookWritesALineTheParserReads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let hook = dir.appendingPathComponent("hook.sh")
        // The same script, writing into the test's own directory instead of /tmp.
        try ProvisionScript.jobStartedHook.replacingOccurrences(of: "/tmp/", with: dir.path + "/")
            .write(to: hook, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-e", hook.path]
        process.environment = [
            "PATH": "/usr/bin:/bin", "GITHUB_REPOSITORY": "vdk/app", "GITHUB_WORKFLOW": "CI\tnightly",
            "GITHUB_HEAD_REF": "feature/x", "GITHUB_REF_NAME": "12/merge", "GITHUB_REF": "refs/pull/12/merge",
            "GITHUB_SHA": "abc1234def", "GITHUB_EVENT_NAME": "pull_request", "GITHUB_SERVER_URL": "https://github.com",
            "GITHUB_RUN_ID": "99", "GITHUB_RUN_ATTEMPT": "2",
        ]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)

        let line = try String(contentsOf: dir.appendingPathComponent("homerun-job"), encoding: .utf8)
        #expect(JobDetails.parse(line) == JobDetails(
            repository: "vdk/app", workflow: "CI nightly", branch: "feature/x", pullRequest: 12, commit: "abc1234",
            event: "pull_request", runURL: URL(string: "https://github.com/vdk/app/actions/runs/99/attempts/2")))
    }
}
#endif
