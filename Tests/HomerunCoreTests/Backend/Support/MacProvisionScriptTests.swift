import Foundation
import Testing
@testable import HomerunCore

extension ProcessTests {
@Suite struct MacEntrypointTests {
    /// Runs the entrypoint in a made-up home with a stand-in `run.sh` and `sudo`.
    @Test func startsTheRunnerAndHidesTheJITFromIt() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("mac-entry-\(UUID().uuidString)")
        let runner = home.appendingPathComponent("actions-runner")
        try FileManager.default.createDirectory(at: runner, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func script(_ name: String, _ text: String) throws {
            let file = runner.appendingPathComponent(name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        try script("run.sh", """
            #!/bin/bash
            echo "args $*"
            echo "env ${JITCONFIG:-hidden}"
            echo "hook $ACTIONS_RUNNER_HOOK_JOB_STARTED"
            printf 'homerun-job\\tvdk/app\\n' > "$HOME/tmp-homerun-job"
            sleep 2
            exit 3
            """)
        // Nothing outside the test's own folder is touched.
        let entrypoint = MacProvisionScript.entrypoint
            .replacingOccurrences(of: "/tmp/", with: home.path + "/tmp-")
            .replacingOccurrences(of: "/usr/local/bin/docker", with: home.path + "/docker")
            .replacingOccurrences(of: "sudo ", with: "")
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", entrypoint]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "JITCONFIG": "SECRET"]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 3)
        #expect(text.contains("args --jitconfig SECRET\n"))
        #expect(text.contains("env hidden\n"))
        #expect(text.contains("hook \(home.path)/tmp-homerun-job-started.sh\n"))
        #expect(text.contains("homerun-job\tvdk/app\n"))
        let docker = try String(contentsOf: home.appendingPathComponent("docker"), encoding: .utf8)
        #expect(docker.hasPrefix("#!/bin/sh\n"))
    }
}
}
