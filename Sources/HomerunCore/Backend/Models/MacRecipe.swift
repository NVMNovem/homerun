import Foundation

/// What a macOS environment's image gets on top of macOS, the GitHub runner and Homebrew. Part of
/// an ``EnvironmentRecipe``, whose own script and runner version apply too.
public struct MacRecipe: Sendable, Equatable, Hashable, Codable {
    /// Xcode's `.xip`, downloaded by the person from developer.apple.com and kept in Homerun's own
    /// folder (``XcodeArchive``). Nil: only the Command Line Tools.
    public var xcode: String?
    /// Simulator platforms to install with Xcode (``simulatorPlatforms``).
    public var simulators: [String]
    public var homebrewPackages: [String]
    /// The oldest macOS this image may be built on, like `27.1`. Nil: whatever this Mac downloaded
    /// before, so that a rebuild never downloads 25 GB by surprise.
    public var minimumMacOS: String?

    public init(xcode: String? = nil, simulators: [String] = [], homebrewPackages: [String] = [], minimumMacOS: String? = nil) {
        self.xcode = xcode
        self.simulators = simulators
        self.homebrewPackages = homebrewPackages
        self.minimumMacOS = minimumMacOS
    }

    /// As `xcodebuild -downloadPlatform` names them.
    public static let simulatorPlatforms = ["iOS", "watchOS", "tvOS", "visionOS"]

    /// macOS 27 sets up a new VM without anyone clicking through Setup Assistant, when both the Mac
    /// and the VM run it.
    public static let requiredHostVersion = 27

    /// Why this Mac cannot build macOS images, for a person; nil when it can.
    public static func hostProblem(macOSMajorVersion: Int) -> String? {
        macOSMajorVersion >= requiredHostVersion ? nil
            : "Building a macOS image needs macOS \(requiredHostVersion) or later on this Mac (it runs macOS \(macOSMajorVersion))."
    }

    /// `Xcode 26.2` for `Xcode_26.2_Apple_silicon.xip`.
    public static func xcodeName(_ path: String) -> String {
        // Goes into the build's script, so only plain characters.
        let file = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
        let words = file.split(separator: "_").prefix { $0 == "Xcode" || $0.first?.isNumber == true || $0.lowercased() == "beta" }
        return words.first == "Xcode" ? words.joined(separator: " ") : file
    }

    public var problem: String? {
        if let xcode, !xcode.hasPrefix("/") || !xcode.hasSuffix(".xip") {
            return "\(xcode) is not an Xcode .xip file."
        }
        if let bad = simulators.first(where: { !Self.simulatorPlatforms.contains($0) }) { return "\(bad) is not a simulator platform." }
        if xcode == nil && !simulators.isEmpty { return "Simulators need Xcode." }
        if let bad = homebrewPackages.first(where: { !Self.isHomebrewName($0) }) { return "\(bad) is not a Homebrew package name." }
        if let runtime = homebrewPackages.first(where: { Self.containerRuntimes.contains($0.split(separator: "/").last.map(String.init) ?? $0) }) {
            return "\(runtime) is a container runtime. Homerun runs jobs in VMs and never in Docker or another container runtime; install the tools the job needs instead."
        }
        if let minimumMacOS {
            guard let major = Int(minimumMacOS.split(separator: ".").first ?? ""),
                  Int(minimumMacOS) != nil || SwiftVersion(string: minimumMacOS) != nil else {
                return "\(minimumMacOS) is not a macOS version (like 27.1)."
            }
            if major < Self.requiredHostVersion { return "macOS images need macOS \(Self.requiredHostVersion) or later." }
        }
        return nil
    }

    static let containerRuntimes: Set<String> = [
        "docker", "docker-desktop", "docker-compose", "docker-buildx", "colima", "podman", "podman-desktop",
        "orbstack", "rancher", "lima", "finch", "nerdctl",
    ]

    /// `swiftlint`, `node@22` or `owner/tap/name`. Anything else could change what the script does.
    static func isHomebrewName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, ("a"..."z").contains(first) || ("0"..."9").contains(first) else { return false }
        return name.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || "+-._@/".unicodeScalars.contains($0)
        }
    }

    public func changes(from old: MacRecipe) -> [String] {
        var changes: [String] = []
        if xcode != old.xcode {
            let name = { (path: String?) in path.map(Self.xcodeName) ?? "no Xcode" }
            changes.append("\(name(old.xcode)) → \(name(xcode))")
        }
        for (what, new, before) in [("simulators", simulators, old.simulators), ("packages", homebrewPackages, old.homebrewPackages)] {
            let added = new.filter { !before.contains($0) }, removed = before.filter { !new.contains($0) }
            if !added.isEmpty { changes.append("Adds \(what): \(added.joined(separator: ", "))") }
            if !removed.isEmpty { changes.append("Removes \(what): \(removed.joined(separator: ", "))") }
        }
        if minimumMacOS != old.minimumMacOS { changes.append("macOS \(minimumMacOS.map { "\($0) or later" } ?? "as downloaded before")") }
        return changes
    }

    /// Free disk a build needs. macOS itself takes about 28 GB, its download 26 GB more until it is
    /// installed; Xcode's archive and app about 25 GB, a simulator platform about 10 GB.
    public func minimumFreeDisk(hasBase: Bool) -> UInt64 {
        var needed = 30 + 10 * simulators.count
        if !hasBase { needed += 55 }
        if xcode != nil { needed += 25 }
        return UInt64(needed) * .gibibyte
    }
}
