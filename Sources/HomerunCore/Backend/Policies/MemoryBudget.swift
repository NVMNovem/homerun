import Foundation

/// How much memory job VMs may use together. Installed memory minus a host reserve of the larger
/// of 6 GB and 25 percent. A job starts only if its VM fits in what is left; that, not a fixed pool
/// size, decides how many jobs run at once.
public struct MemoryBudget: Sendable, Equatable {
    public let installedBytes: UInt64
    public let performanceCores: Int

    public init(installedBytes: UInt64, performanceCores: Int = 8) {
        self.installedBytes = installedBytes
        self.performanceCores = performanceCores
    }

    public var reserveBytes: UInt64 { max(6 * .gibibyte, installedBytes / 4) }

    public var budgetBytes: UInt64 { installedBytes > reserveBytes ? installedBytes - reserveBytes : 0 }

    public func fits(_ bytes: UInt64, alreadyUsed used: UInt64) -> Bool {
        used + bytes <= budgetBytes
    }

    /// The default Linux VM size for this Mac (plan, "Resource policy for small Macs"). CPUs never
    /// exceed performance cores minus 2.
    public var defaultLinuxVM: (cpus: Int, memoryBytes: UInt64) {
        let wanted = installedBytes >= 64 * .gibibyte ? (6, 12 * UInt64.gibibyte) : (4, 8 * UInt64.gibibyte)
        return (max(1, min(wanted.0, performanceCores - 2)), wanted.1)
    }

    /// How many default-sized Linux jobs fit at once, capped at 4.
    public var defaultConcurrency: Int {
        min(4, Int(budgetBytes / defaultLinuxVM.memoryBytes))
    }
}
