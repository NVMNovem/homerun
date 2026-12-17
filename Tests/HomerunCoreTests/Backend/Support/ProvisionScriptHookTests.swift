import Foundation
import Testing
@testable import HomerunCore

extension ProcessTests {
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
}

extension ProcessTests {
/// The job-completed hook: which jobs may update the build cache.
@Suite struct CacheHookTests {
    func run(updates: String, event: String, ref: String, defaultBranch: String = "main") throws -> (keep: Bool, touched: Bool) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cache-hook-\(UUID().uuidString)")
        let work = dir.appendingPathComponent("_work"), repo = work.appendingPathComponent("app")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = Date(timeIntervalSinceNow: -30 * 86400)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: repo.path)
        let payload = dir.appendingPathComponent("event.json")
        try Data("""
            {
              "ref": "\(ref)",
              "repository": {
                "name": "app",
                "default_branch": "\(defaultBranch)",
                "master_branch": "\(defaultBranch)"
              }
            }
            """.utf8).write(to: payload)
        let hook = dir.appendingPathComponent("hook.sh")
        try ("#!/bin/bash\nupdates=\(updates)\n" + ProvisionScript.jobCompletedHook.replacingOccurrences(of: "/tmp/", with: dir.path + "/"))
            .write(to: hook, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-e", hook.path]
        process.environment = [
            "PATH": "/usr/bin:/bin", "HOMERUN_CACHE": work.path, "RUNNER_WORKSPACE": repo.path,
            "GITHUB_EVENT_NAME": event, "GITHUB_REF": ref, "GITHUB_EVENT_PATH": payload.path,
        ]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let modified = try FileManager.default.attributesOfItem(atPath: repo.path)[.modificationDate] as? Date
        return (FileManager.default.fileExists(atPath: dir.appendingPathComponent("homerun-cache-keep").path),
                (modified ?? old) > old.addingTimeInterval(60))
    }

    @Test func everyJobUpdatesByDefault() throws {
        let result = try run(updates: "all", event: "pull_request", ref: "refs/pull/3/merge")
        #expect(result.keep)
        // The repository's folder counts as used, for the 14-day clean-up.
        #expect(result.touched)
    }

    @Test func onlyPushesToTheDefaultBranchWhenSoChosen() throws {
        #expect(try run(updates: "default-branch", event: "push", ref: "refs/heads/main").keep)
        #expect(try run(updates: "default-branch", event: "push", ref: "refs/heads/develop", defaultBranch: "develop").keep)
        #expect(try !run(updates: "default-branch", event: "push", ref: "refs/heads/feature").keep)
        #expect(try !run(updates: "default-branch", event: "pull_request", ref: "refs/heads/main").keep)
        #expect(try !run(updates: "default-branch", event: "workflow_dispatch", ref: "refs/heads/main").keep)
        #expect(try !run(updates: "none", event: "push", ref: "refs/heads/main").keep)
    }

    @Test func theEntrypointIsValidBash() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("entry-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("entrypoint.sh")
        try ProvisionScript.entrypoint.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n", script.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
}
