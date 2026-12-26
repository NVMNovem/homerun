import Foundation

/// What an environment's image is built from: stock Ubuntu, the GitHub runner, Swift toolchains
/// and the person's own steps. Homerun turns it into a setup script (``ProvisionScript``) that runs
/// once in a build VM; the result is the golden ext4 every job VM clones (spike S8, plan B).
///
/// A macOS environment's recipe has ``macOS`` set and no toolchains, Ubuntu packages or base image.
public struct EnvironmentRecipe: Sendable, Equatable, Hashable, Codable {
    /// Swift toolchains (6.0 or later), each installed in `/opt/swift/<version>`.
    public var swiftVersions: [String]
    /// The toolchain on PATH (`/opt/swift/bin`). Nil: the newest one.
    public var defaultSwift: String?
    /// Extra Ubuntu packages.
    public var aptPackages: [String]
    /// Shell run as root after everything else (bash -euo pipefail). Empty: none.
    public var script: String
    /// actions/runner version. Nil: the latest when the image is built.
    public var runnerVersion: String?
    public var baseImage: String
    /// Xcode, simulators and Homebrew packages; set for macOS environments only.
    public var macOS: MacRecipe?

    public init(swiftVersions: [String] = [], defaultSwift: String? = nil, aptPackages: [String] = [],
                script: String = "", runnerVersion: String? = nil,
                baseImage: String = EnvironmentRecipe.ubuntu, macOS: MacRecipe? = nil) {
        self.swiftVersions = swiftVersions
        self.defaultSwift = defaultSwift
        self.aptPackages = aptPackages
        self.script = script
        self.runnerVersion = runnerVersion
        self.baseImage = baseImage
        self.macOS = macOS
    }

    public static let ubuntu = "docker.io/library/ubuntu:24.04"

    /// The toolchain that ends up on PATH.
    public var effectiveDefaultSwift: String? {
        if let defaultSwift, swiftVersions.contains(defaultSwift) { return defaultSwift }
        return swiftVersions.max(by: SwiftVersion.isOrderedBefore)
    }

    /// What is wrong, for a person; nil when it can be built.
    public var problem: String? {
        if let macOS {
            if !swiftVersions.isEmpty { return "A macOS environment gets Swift from Xcode or the Command Line Tools." }
            if !aptPackages.isEmpty { return "A macOS environment installs Homebrew packages, not Ubuntu ones." }
            if let problem = macOS.problem { return problem }
        }
        if let bad = swiftVersions.first(where: { SwiftVersion(string: $0) == nil }) {
            return "\(bad) is not a Swift version (like 6.2.4)."
        }
        if let old = swiftVersions.first(where: { (SwiftVersion(string: $0)?.major ?? 0) < 6 }) {
            return "Swift \(old) is too old; Homerun installs Swift 6.0 or later."
        }
        if Set(swiftVersions).count != swiftVersions.count { return "A Swift version is listed twice." }
        if let defaultSwift, !swiftVersions.contains(defaultSwift) {
            return "The default Swift \(defaultSwift) is not one of the installed toolchains."
        }
        if let bad = aptPackages.first(where: { !Self.isPackageName($0) }) {
            return "\(bad) is not an Ubuntu package name."
        }
        if let runtime = aptPackages.first(where: Self.containerRuntimes.contains) {
            return "\(runtime) is a container runtime. Homerun runs jobs in VMs and never in Docker or another container runtime; install the tools the job needs instead."
        }
        if let runnerVersion, SwiftVersion(string: runnerVersion) == nil {
            return "\(runnerVersion) is not a runner version (like 2.338.2)."
        }
        return nil
    }

    /// Packages that would bring a container runtime into the job VM (M3.4).
    public static let containerRuntimes: Set<String> = [
        "docker.io", "docker-ce", "docker-ce-cli", "docker-compose", "docker-compose-plugin", "docker-compose-v2",
        "docker-buildx", "containerd", "containerd.io", "podman", "podman-docker", "buildah", "runc", "crun",
        "lxc", "lxd", "nerdctl",
    ]

    /// Ubuntu package names: lowercase letters, digits, `+ - .`, starting with a letter or digit.
    /// Anything else could change the meaning of the generated script.
    static func isPackageName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count >= 2,
              CharacterSet.lowercaseLetters.union(.decimalDigits).contains(first) else { return false }
        return name.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || "+-.".unicodeScalars.contains($0)
        }
    }

    /// What building `self` changes compared with the image built from `old`, for a person.
    public func changes(from old: EnvironmentRecipe?) -> [String] {
        guard let old else { return ["Builds a new image."] }
        var changes: [String] = []
        let added = swiftVersions.filter { !old.swiftVersions.contains($0) }
        let removed = old.swiftVersions.filter { !swiftVersions.contains($0) }
        changes += added.map { "Adds Swift \($0)" }
        changes += removed.map { "Removes Swift \($0)" }
        if let now = effectiveDefaultSwift, let before = old.effectiveDefaultSwift, now != before {
            changes.append("Default Swift \(before) → \(now)")
        }
        let addedPackages = aptPackages.filter { !old.aptPackages.contains($0) }
        let removedPackages = old.aptPackages.filter { !aptPackages.contains($0) }
        if !addedPackages.isEmpty { changes.append("Adds packages: \(addedPackages.joined(separator: ", "))") }
        if !removedPackages.isEmpty { changes.append("Removes packages: \(removedPackages.joined(separator: ", "))") }
        if let macOS, let before = old.macOS { changes += macOS.changes(from: before) }
        if script != old.script { changes.append(script.isEmpty ? "Removes your script" : "Changes your script") }
        if runnerVersion != old.runnerVersion {
            changes.append("Runner \(old.runnerVersion ?? "latest") → \(runnerVersion ?? "latest")")
        }
        if baseImage != old.baseImage { changes.append("Base image \(old.baseImage) → \(baseImage)") }
        return changes
    }
}

/// A dotted version (6.2, 6.2.4, 2.338.2), compared numerically.
public struct SwiftVersion: Sendable, Equatable, Comparable {
    public var parts: [Int]

    public init?(string: String) {
        let pieces = string.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(pieces.count) else { return nil }
        var parts: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.allSatisfy(\.isASCII), let n = Int(piece), n >= 0 else { return nil }
            parts.append(n)
        }
        self.parts = parts
    }

    public var major: Int { parts[0] }

    public static func < (a: SwiftVersion, b: SwiftVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    /// Orders version strings numerically; anything unparsable by text.
    public static func isOrderedBefore(_ a: String, _ b: String) -> Bool {
        switch (SwiftVersion(string: a), SwiftVersion(string: b)) {
        case let (x?, y?): x < y
        default: a < b
        }
    }
}

/// What an environment's current image was built from, and when. Nil for an image made elsewhere.
public struct BuiltImage: Sendable, Equatable, Codable {
    public var recipe: EnvironmentRecipe
    public var runnerVersion: String
    public var builtAt: Date
    /// Bytes on disk (the file is sparse; this is what it really takes).
    public var allocatedBytes: UInt64
    /// The macOS in the image; nil for Linux.
    public var macOSVersion: String?

    public init(recipe: EnvironmentRecipe, runnerVersion: String, builtAt: Date, allocatedBytes: UInt64, macOSVersion: String? = nil) {
        self.macOSVersion = macOSVersion
        self.recipe = recipe
        self.runnerVersion = runnerVersion
        self.builtAt = builtAt
        self.allocatedBytes = allocatedBytes
    }
}
