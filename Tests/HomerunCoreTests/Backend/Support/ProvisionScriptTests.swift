import Foundation
import Testing
@testable import HomerunCore

@Suite struct ProvisionScriptTests {
    let recipe = EnvironmentRecipe(swiftVersions: ["6.2.4", "6.3"], defaultSwift: "6.2.4",
                                   aptPackages: ["libssl-dev", "git"], script: "echo custom")

    @Test func everyStepTheScriptPrintsIsExpected() {
        let script = ProvisionScript.render(recipe, runnerVersion: "2.338.2")
        let printed = script.split(separator: "\n").filter { $0.hasPrefix("step ") }.map { String($0.dropFirst(5)) }
        #expect(printed == ProvisionScript.stepNames(for: recipe) + ["done"])
    }

    @Test func toolchainsAreVerifiedAndInstalledSideBySide() {
        let script = ProvisionScript.render(recipe, runnerVersion: "2.338.2")
        #expect(script.contains("VALIDSIG \(ProvisionScript.swiftKeyFingerprint)"))
        #expect(script.contains("tar xzf \"$P/swift-6.3-RELEASE-ubuntu24.04-aarch64.tar.gz\" -C /opt/swift/6.3 --strip-components=1"))
        #expect(script.contains("ln -sfn /opt/swift/6.2.4 /opt/swift/default"))
        #expect(script.contains("ln -sfn /opt/swift/default/usr/bin /opt/swift/bin"))
        #expect(script.contains("actions-runner-linux-arm64-2.338.2.tar.gz"))
        #expect(script.contains("bash -euo pipefail \"$P/custom.sh\""))
        // Extra packages once, after the base ones.
        #expect(script.contains("zlib1g-dev libssl-dev\n"))
    }

    @Test func noSwiftNoKeyAndNoScriptStep() {
        let bare = EnvironmentRecipe()
        let script = ProvisionScript.render(bare, runnerVersion: "2.338.2")
        #expect(!script.contains("gpg"))
        #expect(!script.contains("your script"))
        #expect(ProvisionScript.downloads(for: bare, runnerVersion: "2.338.2").map(\.fileName) == ["actions-runner-linux-arm64-2.338.2.tar.gz"])
    }

    @Test func downloadsComeFromTheOfficialPlaces() {
        let d = ProvisionScript.downloads(for: recipe, runnerVersion: "2.338.2")
        #expect(d.map(\.url.absoluteString) == [
            "https://github.com/actions/runner/releases/download/v2.338.2/actions-runner-linux-arm64-2.338.2.tar.gz",
            "https://download.swift.org/swift-6.2.4-release/ubuntu2404-aarch64/swift-6.2.4-RELEASE/swift-6.2.4-RELEASE-ubuntu24.04-aarch64.tar.gz",
            "https://download.swift.org/swift-6.2.4-release/ubuntu2404-aarch64/swift-6.2.4-RELEASE/swift-6.2.4-RELEASE-ubuntu24.04-aarch64.tar.gz.sig",
            "https://download.swift.org/swift-6.3-release/ubuntu2404-aarch64/swift-6.3-RELEASE/swift-6.3-RELEASE-ubuntu24.04-aarch64.tar.gz",
            "https://download.swift.org/swift-6.3-release/ubuntu2404-aarch64/swift-6.3-RELEASE/swift-6.3-RELEASE-ubuntu24.04-aarch64.tar.gz.sig",
            "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x52BB7E3DE28A71BE22EC05FFEF80A866B47A981F",
        ])
    }

    @Test func theEntrypointKeepsTheJITOutOfTheJob() {
        #expect(ProvisionScript.entrypoint.contains("unset JITCONFIG"))
        // The hook is embedded whole and the runner is told about it.
        #expect(ProvisionScript.entrypoint.contains(ProvisionScript.jobStartedHook))
        #expect(ProvisionScript.entrypoint.contains("export ACTIONS_RUNNER_HOOK_JOB_STARTED="))
        #expect(!ProvisionScript.jobStartedHook.contains("JITCONFIG"))
        #expect(ProvisionScript.usageSnippet(swift: "6.3") == #"- run: echo /opt/swift/6.3/usr/bin >> "$GITHUB_PATH""#)
    }
}

@Suite struct ProvisionScriptCacheTests {
    @Test func theEntrypointKeepsTheCacheNonceFromTheJob() {
        let entry = ProvisionScript.entrypoint
        #expect(entry.contains("unset HOMERUN_CACHE_NONCE HOMERUN_CACHE_UPDATES"))
        #expect(entry.contains("export ACTIONS_RUNNER_HOOK_JOB_COMPLETED="))
        #expect(entry.contains(ProvisionScript.jobCompletedHook))
        #expect(entry.contains(#"echo "homerun-cache $nonce keep""#))
        // Promoted only after a normal exit and the hook's yes.
        #expect(entry.contains(#"[ "$status" -eq 0 ] && [ -f /tmp/homerun-cache-keep ]"#))
        #expect(ProvisionScript.workFolder == "/home/runner/actions-runner/_work")
    }
}
