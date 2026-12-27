import Foundation

/// Everything the agent needs to serve, minus secrets. Stored as JSON next to the agent's state;
/// the credential lives in the Keychain.
public struct PoolConfiguration: Sendable, Equatable, Codable {
    public var scope: RunnerScope
    public var environments: [RunnerEnvironment]
    /// Extra labels every runner gets on top of the required ones.
    public var extraLabels: [String]
    /// How long a warm runner may sit idle before it is replaced. GitHub drops a JIT runner that
    /// never gets a job after a while, so an old one would be offline without us knowing.
    public var idleRecycleSeconds: Int
    /// How often picked repositories are polled for queued jobs (personal accounts, token path).
    public var pollSeconds: Int
    /// Repositories the user explicitly allowed to be public, after a typed confirmation.
    public var publicRepositoryOverrides: [String]
    /// The `vars.X || 'ubuntu-24.04'` routing variable. Nil: not turned on.
    public var fallbackVariable: FallbackVariable?
    /// The `HOMERUN_HEARTBEAT` variable written every minute while serving, read by the
    /// `NVMNovem/homerun-route` action. Nil: not written.
    public var heartbeatVariable: HeartbeatVariable?
    /// Where the build caches live: a folder the person chose, such as one on an external APFS
    /// volume. Homerun keeps them in a `Homerun Cache` folder inside it. Nil: in Application Support.
    public var cacheDirectory: String?
    /// Take new jobs on battery too, down to ``ServingPolicy/minimumBatteryPercent``. Nil: no.
    public var servesOnBattery: Bool?

    public init(scope: RunnerScope, environments: [RunnerEnvironment], extraLabels: [String] = [],
                idleRecycleSeconds: Int = 6 * 3600, pollSeconds: Int = 20,
                publicRepositoryOverrides: [String] = [], fallbackVariable: FallbackVariable? = nil,
                heartbeatVariable: HeartbeatVariable? = nil, cacheDirectory: String? = nil,
                servesOnBattery: Bool? = nil) {
        self.scope = scope
        self.environments = environments
        self.extraLabels = extraLabels
        self.idleRecycleSeconds = idleRecycleSeconds
        self.pollSeconds = pollSeconds
        self.publicRepositoryOverrides = publicRepositoryOverrides
        self.fallbackVariable = fallbackVariable
        self.heartbeatVariable = heartbeatVariable
        self.cacheDirectory = cacheDirectory
        self.servesOnBattery = servesOnBattery
    }

    public var defaultEnvironment: RunnerEnvironment? {
        environments.first(where: \.isDefault) ?? environments.first
    }
}

/// An Actions variable workflows read in `runs-on`. Set to `servingValue` once a runner is
/// online, and back to `fallbackValue` when the agent stops serving.
public struct FallbackVariable: Sendable, Equatable, Codable {
    public var name: String
    public var servingValue: String
    public var fallbackValue: String

    public init(name: String = "HOMERUN_RUNNER", servingValue: String = "homerun",
                fallbackValue: String = "ubuntu-24.04") {
        self.name = name
        self.servingValue = servingValue
        self.fallbackValue = fallbackValue
    }
}
