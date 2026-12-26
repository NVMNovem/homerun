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

@Suite struct MacProvisionScriptTests {
    let full = EnvironmentRecipe(script: "echo hi", macOS: MacRecipe(
        xcode: "/x/Xcode_26.2_Apple_silicon.xip", simulators: ["iOS", "tvOS"], homebrewPackages: ["swiftlint", "node@22"]))

    @Test func theScriptPrintsTheAnnouncedSteps() {
        for recipe in [full, EnvironmentRecipe(macOS: MacRecipe())] {
            let steps = MacProvisionScript.render(recipe, runnerVersion: "2.340.0")
                .split(separator: "\n").filter { $0.hasPrefix("step ") }.map { String($0.dropFirst(5)) }
            #expect(steps == ProvisionScript.stepNames(for: recipe) + ["done"])
        }
    }

    @Test func theScriptIsValidShellAndHasTheChosenTools() throws {
        let script = MacProvisionScript.render(full, runnerVersion: "2.340.0")
        #expect(script.hasPrefix("#!/bin/bash\n"))
        #expect(script.contains("actions-runner-osx-arm64-2.340.0.tar.gz"))
        #expect(script.contains("\nretry as_runner brew install swiftlint node@22\n"))
        #expect(script.contains("-downloadPlatform tvOS"))
        #expect(script.contains("\nPLIST\n"))
        #expect(!script.contains("CommandLineTools"))
        for text in [script, MacProvisionScript.render(EnvironmentRecipe(macOS: MacRecipe()), runnerVersion: "2.340.0")] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("mac-setup-\(UUID()).sh")
            defer { try? FileManager.default.removeItem(at: file) }
            try text.write(to: file, atomically: true, encoding: .utf8)
            let bash = Process()
            bash.executableURL = URL(fileURLWithPath: "/bin/bash")
            bash.arguments = ["-n", file.path]
            try bash.run()
            bash.waitUntilExit()
            #expect(bash.terminationStatus == 0)
        }
    }
}
