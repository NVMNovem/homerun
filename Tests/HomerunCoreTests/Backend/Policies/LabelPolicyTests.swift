import Testing
@testable import HomerunCore

@Suite struct LabelPolicyTests {
    @Test func everyRunnerGetsTheBaseLabelsFirst() {
        let labels = LabelPolicy.labels(for: environment("swift", isDefault: false), extra: ["gpu"])
        #expect(labels == ["self-hosted", "Linux", "ARM64", "homerun", "homerun-swift", "gpu"])
    }

    @Test func normalisationTrimsAndDropsCaseInsensitiveDuplicates() {
        #expect(LabelPolicy.normalize([" self-hosted", "Self-Hosted", "", "linux", "Linux ", "x"])
                == ["self-hosted", "linux", "x"])
    }

    @Test func extraLabelsCannotDuplicateBaseOnes() {
        let labels = LabelPolicy.labels(for: environment(), extra: ["SELF-HOSTED", "arm64", "homerun-default"])
        #expect(labels == ["self-hosted", "Linux", "ARM64", "homerun", "homerun-default"])
    }

    @Test func validationRefusesMissingBaseLabels() throws {
        try LabelPolicy.validate(["self-hosted", "linux", "arm64", "HOMERUN"], os: .linux, arch: .arm64)
        #expect(throws: HomerunError.self) {
            try LabelPolicy.validate(["linux", "arm64", "homerun"], os: .linux, arch: .arm64)
        }
        #expect(throws: HomerunError.self) {
            try LabelPolicy.validate(["self-hosted", "Linux", "X64", "homerun"], os: .linux, arch: .arm64)
        }
    }

    @Test func jobsMatchOnlyWhenEveryLabelIsOnTheRunner() {
        let runner = LabelPolicy.labels(for: environment())
        #expect(LabelPolicy.matches(job: ["self-hosted", "homerun"], runner: runner))
        // `runs-on: ${{ vars.HOMERUN_RUNNER }}` gives just `homerun`.
        #expect(LabelPolicy.matches(job: ["homerun"], runner: runner))
        #expect(LabelPolicy.matches(job: ["Self-Hosted", "linux", "ARM64"], runner: runner))
        #expect(!LabelPolicy.matches(job: ["self-hosted", "macOS"], runner: runner))
        #expect(!LabelPolicy.matches(job: ["ubuntu-latest"], runner: runner))
        // Without self-hosted the job is for GitHub-hosted runners.
        #expect(!LabelPolicy.matches(job: ["linux"], runner: runner))
    }

    @Test func aJobNamingAnEnvironmentGetsItOthersGetTheDefault() {
        let envs = [environment("default"), environment("lean", memory: 4 * gib, isDefault: false)]
        let target = RunnerTarget.repository(owner: "o", name: "r")
        let lean = QueuedJob(id: 1, runID: 1, labels: ["self-hosted", "homerun", "homerun-lean"], target: target)
        let plain = QueuedJob(id: 2, runID: 1, labels: ["self-hosted", "homerun"], target: target)
        let other = QueuedJob(id: 3, runID: 1, labels: ["self-hosted", "homerun-xcode-26"], target: target)
        #expect(LabelPolicy.environment(for: lean, in: envs)?.name == "lean")
        #expect(LabelPolicy.environment(for: plain, in: envs)?.name == "default")
        #expect(LabelPolicy.environment(for: other, in: envs) == nil)
    }

    @Test func x64RunnersNeverTakeJobsMeantForARM64Linux() throws {
        let x64 = RunnerEnvironment(name: "intel", arch: .x64, rootfs: "/i.ext4", isDefault: false)
        let labels = LabelPolicy.labels(for: x64, extra: ["Homerun", "homerun-macos", "gpu"])
        #expect(labels == ["self-hosted", "Linux", "X64", "homerun-x64", "homerun-intel", "gpu"])
        #expect(!LabelPolicy.labels(for: environment(), extra: ["homerun-x64"]).contains("homerun-x64"))
        try LabelPolicy.validate(labels, os: .linux, arch: .x64)
        #expect(throws: HomerunError.self) {
            try LabelPolicy.validate(["self-hosted", "Linux", "X64", "homerun"], os: .linux, arch: .x64)
        }
        #expect(!LabelPolicy.matches(job: ["self-hosted", "homerun"], runner: labels))
        #expect(!LabelPolicy.matches(job: ["homerun"], runner: labels))
        #expect(LabelPolicy.matches(job: ["self-hosted", "homerun-x64"], runner: labels))
        #expect(LabelPolicy.matches(job: ["homerun-x64"], runner: labels))
        #expect(LabelPolicy.matches(job: ["self-hosted", "homerun-intel"], runner: labels))
        #expect(!LabelPolicy.takesPlainJobs(x64))
        #expect(LabelPolicy.takesPlainJobs(environment()))
        // An ARM64 environment named x64 would carry the label of the X64 ones.
        let scope = RunnerScope.repositories(["o/r"])
        let arm = PoolConfiguration(scope: scope, environments: [environment(), environment("x64", isDefault: false)])
        #expect(ConfigurationFile.problem(in: arm)?.contains("x64") == true)
        let intel = PoolConfiguration(scope: scope, environments: [
            environment(), RunnerEnvironment(name: "x64", arch: .x64, rootfs: "/i.ext4", isDefault: false)])
        #expect(ConfigurationFile.problem(in: intel) == nil)
    }

    @Test func macRunnersNeverCarryTheLinuxLabel() throws {
        let mac = LabelPolicy.labels(for: macEnvironment("xcode"), extra: ["Homerun", "gpu"])
        #expect(mac == ["self-hosted", "macOS", "ARM64", "homerun-macos", "homerun-xcode", "gpu"])
        #expect(LabelPolicy.labels(for: macEnvironment()) == ["self-hosted", "macOS", "ARM64", "homerun-macos"])
        #expect(!LabelPolicy.labels(for: environment(), extra: ["homerun-macos"]).contains("homerun-macos"))
        try LabelPolicy.validate(mac, os: .macOS, arch: .arm64)
        #expect(throws: HomerunError.self) {
            try LabelPolicy.validate(["self-hosted", "macOS", "ARM64", "homerun"], os: .macOS, arch: .arm64)
        }
        // The Linux workflows people have keep going to Linux.
        #expect(!LabelPolicy.matches(job: ["self-hosted", "homerun"], runner: mac))
        #expect(!LabelPolicy.matches(job: ["homerun"], runner: mac))
        #expect(LabelPolicy.matches(job: ["homerun-macos"], runner: mac))
        #expect(LabelPolicy.matches(job: ["self-hosted", "macOS"], runner: mac))
    }
}
