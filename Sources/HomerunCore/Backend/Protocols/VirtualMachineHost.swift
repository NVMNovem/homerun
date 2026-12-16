import Foundation

/// Starts and stops the VMs runners live in. On the Mac this spawns one `homerun-vm` helper per
/// VM; tests use fakes.
public protocol VirtualMachineHost: Sendable {
    /// Makes sure machines can start (kernel, init image and rootfs present), called before every
    /// registration: throwing here leaves nothing behind on GitHub. The default does nothing.
    func prepare(_ environment: RunnerEnvironment) async throws

    /// Starts a VM from `environment` running the runner with `jitConfig`. Returns once the VM
    /// process is running. `onEvent` receives what the runner reports, from any thread.
    func start(name: String, environment: RunnerEnvironment, jitConfig: Redacted<String>,
               onEvent: @escaping @Sendable (MachineEvent) -> Void) async throws -> any RunningMachine

    /// Removes VMs and files a previous agent left behind (after a crash). Returns how many.
    func removeLeftovers() async -> Int
}

public extension VirtualMachineHost {
    func prepare(_ environment: RunnerEnvironment) async throws {}
    func removeLeftovers() async -> Int { 0 }
}

public enum MachineEvent: Sendable, Equatable {
    /// The runner printed "Listening for Jobs".
    case listening
    /// The runner printed "Running job": GitHub handed it a job.
    case jobStarted(String)
    /// The job-started hook in the VM printed which repository, workflow and branch it is.
    case jobDetails(JobDetails)
    /// The runner printed that the job finished.
    case jobFinished(String)
}

public protocol RunningMachine: Sendable {
    /// Suspends until the VM exits, however it exits, and returns the runner's exit code.
    @discardableResult func waitUntilExit() async -> Int32

    /// Stops the VM and deletes its files. Safe to call after it has exited, and more than once.
    func stop() async
}
