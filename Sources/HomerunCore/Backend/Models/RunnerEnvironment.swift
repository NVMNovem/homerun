import Foundation

/// One runner image and the VM size it runs at. Maps to one label: `homerun-<name>`. The default
/// environment is what every Homerun runner gets; extra ones are selected by their label.
///
/// In Phase 1 an environment points at a golden ext4 rootfs that already exists (built by
/// `s1 provision` from the spikes); the Environments screen that builds them comes later.
public struct RunnerEnvironment: Sendable, Equatable, Codable, Identifiable {
    public var id: String { name }
    public var name: String
    public var os: RunnerOS
    public var arch: RunnerArch
    /// Golden ext4 rootfs. Every VM boots an APFS clone of it.
    public var rootfs: String
    public var cpus: Int
    public var memoryBytes: UInt64
    /// Is this the default environment.
    public var isDefault: Bool

    public init(name: String, os: RunnerOS = .linux, arch: RunnerArch = .arm64, rootfs: String,
                cpus: Int = 4, memoryBytes: UInt64 = 8 * .gibibyte, isDefault: Bool = true) {
        self.name = name
        self.os = os
        self.arch = arch
        self.rootfs = rootfs
        self.cpus = cpus
        self.memoryBytes = memoryBytes
        self.isDefault = isDefault
    }

    /// The label a job uses to pick this environment.
    public var label: String { "homerun-\(name)" }
}

public enum RunnerOS: String, Sendable, Codable, CaseIterable {
    case linux, macOS
    /// The label GitHub uses (`Linux`, `macOS`).
    public var label: String { self == .linux ? "Linux" : "macOS" }
}

public enum RunnerArch: String, Sendable, Codable, CaseIterable {
    case arm64, x64
    public var label: String { self == .arm64 ? "ARM64" : "X64" }
}

public extension UInt64 {
    static let gibibyte: UInt64 = 1 << 30
}
