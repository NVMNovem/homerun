import Foundation

/// A macOS version Apple offers for VMs: Apple's restore image.
public struct MacRestoreImage: Sendable, Equatable, Codable {
    public var version: String
    public var build: String
    public var url: URL

    public init(version: String, build: String, url: URL) {
        self.version = version
        self.build = build
        self.url = url
    }

    /// The name of the ``MacBaseImage`` it is installed into.
    public var baseName: String { "macos-\(version)-\(build).\(MacBaseImage.fileExtension)" }
    public var fileName: String { "macos-\(version)-\(build).ipsw" }
}

/// A freshly installed macOS that was never started, kept once per Mac. Every macOS image is a clone
/// of it with the runner and tools set up. Its folder name says which macOS it is.
public struct MacBaseImage: Sendable, Equatable {
    public static let fileExtension = "macbase"

    public var version: String
    public var build: String
    public var path: String

    public init?(path: String) {
        let url = URL(fileURLWithPath: path)
        let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-").map(String.init)
        guard url.pathExtension == Self.fileExtension, parts.count == 3, parts[0] == "macos" else { return nil }
        self.path = path
        version = parts[1]
        build = parts[2]
    }

    /// The newest of `paths` that is `minimum` or later.
    public static func best(of paths: [String], minimum: String?) -> MacBaseImage? {
        paths.compactMap(MacBaseImage.init).filter { base in minimum.map { isVersion(base.version, atLeast: $0) } ?? true }
            .max { !isVersion($0.version, atLeast: $1.version) }
    }

    static func isVersion(_ version: String, atLeast minimum: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }, b = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }
}

/// What the agent tells `homerun-vm macos-install`, on stdin as JSON: install `restoreImage` into
/// the new VM folder `output`. The helper prints `homerun-progress 0.42` lines.
public struct MacInstallRequest: Sendable, Equatable, Codable {
    public var restoreImage: String
    public var output: String
    public var cpus: Int
    public var memoryBytes: UInt64
    /// Size of the sparse disk; jobs get this much.
    public var diskBytes: UInt64

    public init(restoreImage: String, output: String, cpus: Int = 4, memoryBytes: UInt64 = 8 * .gibibyte,
                diskBytes: UInt64 = 160 * .gibibyte) {
        self.restoreImage = restoreImage
        self.output = output
        self.cpus = cpus
        self.memoryBytes = memoryBytes
        self.diskBytes = diskBytes
    }

    private static let progressPrefix = "homerun-progress "
    public static func progressLine(_ fraction: Double) -> String { progressPrefix + String(format: "%.2f", fraction) }

    /// The last progress in `output`, if it has any.
    public static func progress(in output: String) -> Double? {
        output.split(separator: "\n").last { $0.hasPrefix(progressPrefix) }.flatMap { Double($0.dropFirst(progressPrefix.count)) }
    }
}
