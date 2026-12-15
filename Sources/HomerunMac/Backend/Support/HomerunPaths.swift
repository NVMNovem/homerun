import Foundation

/// Where Homerun keeps its files: `~/Library/Application Support/Homerun`.
public struct HomerunPaths: Sendable {
    /// launchd label and Mach service name of the agent.
    public static let agentLabel = "com.novem.homerun.agent"
    public static let agentPlist = "\(agentLabel).plist"

    public let root: URL

    public init(root: URL) { self.root = root }

    public static var standard: HomerunPaths {
        HomerunPaths(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Homerun"))
    }

    public var configuration: URL { root.appendingPathComponent("config.json") }
    /// Which Homerun service this Mac is signed in to (the session itself is in the Keychain).
    public var serviceAccount: URL { root.appendingPathComponent("service.json") }
    public var lock: URL { root.appendingPathComponent("agent.lock") }
    public var vms: URL { root.appendingPathComponent("vms") }
    public var logs: URL { root.appendingPathComponent("logs") }
    public var images: URL { root.appendingPathComponent("images") }
    /// Containerization's OCI image store (the vminit image).
    public var store: URL { root.appendingPathComponent("store") }
    public var kernel: URL { root.appendingPathComponent("kernel/vmlinux") }
    public var initfs: URL { root.appendingPathComponent("initfs.ext4") }

    /// `homerun-vm`, next to the running executable (all three live in Contents/MacOS).
    public var helper: URL {
        Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("homerun-vm")
    }
}
