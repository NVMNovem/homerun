import HomerunCore

/// One job's VM in a `homerun-vm` process, whichever framework runs it.
public protocol JobVirtualMachine: Sendable {
    /// Boots, runs the runner and returns its exit code. Always tears down, also on error.
    func run(jitConfig: Redacted<String>) async throws -> Int32
    /// Asks the runner to stop; `force` turns the VM off.
    func stop(force: Bool) async
}

extension LinuxVirtualMachine: JobVirtualMachine {}
extension MacVirtualMachine: JobVirtualMachine {}
