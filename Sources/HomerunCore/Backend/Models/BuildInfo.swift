import Foundation

/// Which Homerun this is: the version, CI's build number, the commit and when it was built, from
/// the bundle's Info.plist (Scripts/make-bundle.sh writes them). A build from source without the
/// bundle says "development".
public struct BuildInfo: Sendable, Equatable {
    public var version: String
    public var build: String
    public var commit: String?
    public var builtAt: String?

    public init(version: String, build: String, commit: String? = nil, builtAt: String? = nil) {
        self.version = version
        self.build = build
        self.commit = commit
        self.builtAt = builtAt
    }

    public init(info: [String: Any]?) {
        let info = info ?? [:]
        version = info["CFBundleShortVersionString"] as? String ?? "development"
        build = info["CFBundleVersion"] as? String ?? "0"
        commit = info["HomerunCommit"] as? String
        builtAt = info["HomerunBuiltAt"] as? String
    }

    /// The running bundle's. Executables in Contents/MacOS share the app's Info.plist.
    public static var current: BuildInfo { BuildInfo(info: Bundle.main.infoDictionary) }

    /// `Homerun 0.0.3 (build 24, 3aa8803, 2026-12-15 15:40 UTC)`; shorter when parts are missing.
    public var description: String {
        var details = ["build \(build)"]
        if let commit, commit != version { details.append(commit) }
        if let builtAt { details.append(builtAt) }
        return "Homerun \(version) (\(details.joined(separator: ", ")))"
    }
}
