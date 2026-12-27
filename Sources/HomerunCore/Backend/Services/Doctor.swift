import Foundation

/// What `homerun doctor` looks at, gathered on the Mac and judged here so the judging is tested
/// on Linux with made-up facts.
public struct SystemFacts: Sendable, Equatable, Codable {
    public var macOSMajorVersion: Int
    public var isAppleSilicon: Bool
    public var memoryBytes: UInt64
    public var freeDiskBytes: UInt64
    public var kernelPresent: Bool
    public var initfsPresent: Bool
    public var helperPresent: Bool
    /// Environment name → its golden rootfs exists.
    public var environments: [String: Bool]
    public var configurationProblem: String?
    public var agentReachable: Bool
    public var credential: Credential
    public var tokenExpiresAt: Date?
    /// The Homerun service this Mac is signed in to, if any.
    public var serviceAccount: ServiceAccount?
    public var onBattery: Bool
    /// Charge of the built-in battery; nil on a Mac without one (or from an older agent).
    public var batteryPercent: Int?
    /// This Mac may take jobs on battery (``PoolConfiguration/servesOnBattery``).
    public var servesOnBattery: Bool?
    /// Which Homerun the agent is (``BuildInfo/description``); nil from an agent older than 0.0.3.
    public var agentBuild: String?
    /// The Homerun.app launchd runs the agent from; nil from an agent older than 0.0.3.
    public var agentBundle: String?
    /// Rosetta is installed on the Mac; nil when not looked at (an older agent).
    public var rosettaInstalled: Bool?
    /// Some environment is X64 and so needs Rosetta (M3.5).
    public var needsRosetta: Bool?

    public enum Credential: String, Sendable, Codable { case none, token, service }

    public init(macOSMajorVersion: Int = 26, isAppleSilicon: Bool = true, memoryBytes: UInt64 = 16 * .gibibyte,
                freeDiskBytes: UInt64 = 100 * .gibibyte, kernelPresent: Bool = true, initfsPresent: Bool = true,
                helperPresent: Bool = true, environments: [String: Bool] = ["default": true],
                configurationProblem: String? = nil, agentReachable: Bool = true, credential: Credential = .token,
                tokenExpiresAt: Date? = nil, serviceAccount: ServiceAccount? = nil, onBattery: Bool = false,
                agentBuild: String? = nil, agentBundle: String? = nil, rosettaInstalled: Bool? = nil,
                needsRosetta: Bool? = nil, batteryPercent: Int? = nil, servesOnBattery: Bool? = nil) {
        self.batteryPercent = batteryPercent
        self.servesOnBattery = servesOnBattery
        self.rosettaInstalled = rosettaInstalled
        self.needsRosetta = needsRosetta
        self.macOSMajorVersion = macOSMajorVersion
        self.isAppleSilicon = isAppleSilicon
        self.memoryBytes = memoryBytes
        self.freeDiskBytes = freeDiskBytes
        self.kernelPresent = kernelPresent
        self.initfsPresent = initfsPresent
        self.helperPresent = helperPresent
        self.environments = environments
        self.configurationProblem = configurationProblem
        self.agentReachable = agentReachable
        self.credential = credential
        self.tokenExpiresAt = tokenExpiresAt
        self.serviceAccount = serviceAccount
        self.onBattery = onBattery
        self.agentBuild = agentBuild
        self.agentBundle = agentBundle
    }
}

public struct DoctorCheck: Sendable, Equatable, Codable {
    public enum Outcome: String, Sendable, Codable { case ok, warning, failure }
    public var name: String
    public var outcome: Outcome
    public var detail: String

    public init(_ name: String, _ outcome: Outcome, _ detail: String) {
        self.name = name
        self.outcome = outcome
        self.detail = detail
    }
}

public enum Doctor {
    /// Refuse a Linux job under this much free disk (plan, "Resource policy").
    public static let minimumFreeDiskForLinux: UInt64 = 20 * .gibibyte

    /// - Parameter client: the asking app or CLI; when given, an agent of another build or from
    ///   another Homerun.app fails the "Agent version" check.
    public static func check(_ f: SystemFacts, now: Date = Date(), client: AgentClient? = nil) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        func add(_ name: String, _ ok: Bool, _ good: String, _ bad: String, warnOnly: Bool = false) {
            checks.append(DoctorCheck(name, ok ? .ok : (warnOnly ? .warning : .failure), ok ? good : bad))
        }
        add("Mac", f.isAppleSilicon && f.macOSMajorVersion >= 26,
            "Apple silicon, macOS \(f.macOSMajorVersion)",
            "Homerun needs an Apple silicon Mac on macOS 26 or later (this is \(f.isAppleSilicon ? "Apple silicon" : "Intel"), macOS \(f.macOSMajorVersion)).")
        let budget = MemoryBudget(installedBytes: f.memoryBytes)
        add("Memory", budget.defaultConcurrency >= 1,
            "\(f.memoryBytes / .gibibyte) GB, budget \(budget.budgetBytes / .gibibyte) GB: \(budget.defaultConcurrency) job(s) at once",
            "\(f.memoryBytes / .gibibyte) GB leaves no room for an 8 GB job VM next to the host reserve.")
        add("Disk", f.freeDiskBytes >= minimumFreeDiskForLinux,
            "\(f.freeDiskBytes / .gibibyte) GB free",
            "Only \(f.freeDiskBytes / .gibibyte) GB free; Linux jobs need \(minimumFreeDiskForLinux / .gibibyte) GB.")
        add("VM helper", f.helperPresent, "homerun-vm found", "homerun-vm is missing next to the agent. Reinstall Homerun.")
        add("Kernel", f.kernelPresent, "Linux kernel found", "The Linux kernel is missing. See Docs/ManualTests/M1.5.md for where it goes.")
        add("Init filesystem", f.initfsPresent, "vminit found", "The init filesystem is missing; the agent unpacks it on first start.", warnOnly: true)
        if f.environments.isEmpty {
            checks.append(DoctorCheck("Environments", .failure, "No environment is configured. Run `homerun setup`."))
        }
        for (name, present) in f.environments.sorted(by: { $0.key < $1.key }) {
            add("Environment \(name)", present, "image found", "The image for \(name) is missing.")
        }
        if let problem = f.configurationProblem {
            checks.append(DoctorCheck("Configuration", .failure, problem))
        } else {
            checks.append(DoctorCheck("Configuration", .ok, "valid"))
        }
        switch f.credential {
        case .none:
            checks.append(DoctorCheck("GitHub access", .failure, "Not signed in. Run `homerun sign-in`, or add a token with `homerun token set`."))
        case .service:
            let detail = f.serviceAccount.map { "signed in to \($0.service.host ?? "the Homerun service") as \($0.login)" }
            checks.append(DoctorCheck("GitHub access", .ok, detail ?? "through a Homerun service"))
        case .token:
            if let expiry = f.tokenExpiresAt, let warning = TokenExpiry.warning(expiresAt: expiry, now: now) {
                checks.append(DoctorCheck("GitHub access", expiry <= now ? .failure : .warning, warning))
            } else {
                checks.append(DoctorCheck("GitHub access", .ok, "fine-grained token in the Keychain"))
            }
        }
        add("Agent", f.agentReachable, "homerund is running",
            "homerund is not running. Run `homerun start`, or `homerun setup` if it was never registered.")
        if f.agentReachable, let client, let mismatch = client.mismatch(f) {
            checks.append(DoctorCheck("Agent version", .failure, mismatch))
        }
        if f.needsRosetta == true {
            add("Rosetta", f.rosettaInstalled != false, "installed, for X64 environments",
                "An X64 environment needs Rosetta. Install it: softwareupdate --install-rosetta")
        }
        let pauseReason = ServingPolicy.decide(PowerState(onBattery: f.onBattery, batteryPercent: f.batteryPercent),
                                               servesOnBattery: f.servesOnBattery == true).pauseReason
        add("Power", pauseReason == nil,
            f.onBattery ? "on battery (\(f.batteryPercent ?? 0)%), takes jobs down to \(ServingPolicy.minimumBatteryPercent)%" : "on AC power",
            pauseReason ?? "", warnOnly: true)
        return checks
    }
}

/// The app or CLI asking the agent: which build it is and which Homerun.app it is in.
public struct AgentClient: Sendable, Equatable {
    public var build: String
    public var bundle: String?
    /// The build of `bundle` as it is on disk now. Differs from `build` when Homerun was updated
    /// while this process kept running: then this process is the old one.
    public var installedBuild: String?

    public init(build: String, bundle: String?, installedBuild: String? = nil) {
        self.build = build
        self.bundle = bundle
        self.installedBuild = installedBuild
    }

    /// This process's, from its bundle; the installed build is read from disk again.
    public static var current: AgentClient {
        let path = Bundle.main.bundlePath
        let plist = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
        let installed = (try? Data(contentsOf: plist))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
            .map { BuildInfo(info: $0).description }
        return AgentClient(build: BuildInfo.current.description, bundle: path, installedBuild: installed)
    }

    /// Homerun was updated on disk while this process kept running the old version.
    public var isOutdated: Bool { installedBuild.map { $0 != build } ?? false }

    /// Why the agent is not this one's, for a person; nil when it is. launchd runs the agent from
    /// whichever Homerun.app registered it first, such as an older build from source.
    public func mismatch(_ facts: SystemFacts) -> String? {
        let sameBuild = facts.agentBuild == build
        let sameBundle = facts.agentBundle == nil || bundle == nil || facts.agentBundle == bundle
        if sameBuild && sameBundle { return nil }
        if isOutdated, sameBundle, facts.agentBuild == installedBuild {
            return "Homerun was updated to \(installedBuild ?? "a newer build") while this window kept running \(build). Quit Homerun and open it again."
        }
        let agent = facts.agentBuild ?? "an older Homerun"
        let place = facts.agentBundle.map { " from \($0)" } ?? ""
        return "launchd runs the agent\(place) (\(agent)), not this \(build). Run `homerun agent reset` to run it from this app."
    }
}
