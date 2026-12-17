import Foundation

/// A Swift release that has an Ubuntu 24.04 build for arm64, from swift.org's release list
/// (`https://www.swift.org/api/v1/install/releases.json`). The app offers these as toolchains.
public struct SwiftRelease: Sendable, Equatable, Identifiable {
    public var id: String { version }
    public var version: String
    public var date: String?

    public init(version: String, date: String? = nil) {
        self.version = version
        self.date = date
    }

    public static let releasesURL = URL(string: "https://www.swift.org/api/v1/install/releases.json")!

    /// Releases from 6.0 on with an Ubuntu 24.04 aarch64 build, newest first.
    public static func parse(_ data: Data) throws -> [SwiftRelease] {
        struct Entry: Decodable {
            struct Platform: Decodable {
                var name: String
                var archs: [String]?
            }
            var name: String
            var date: String?
            var platforms: [Platform]?
        }
        return try JSONDecoder().decode([Entry].self, from: data)
            .filter { entry in
                (SwiftVersion(string: entry.name)?.major ?? 0) >= 6
                    && (entry.platforms ?? []).contains { $0.name == "Ubuntu 24.04" && ($0.archs ?? []).contains("aarch64") }
            }
            .map { SwiftRelease(version: $0.name, date: $0.date) }
            .sorted { SwiftVersion.isOrderedBefore($1.version, $0.version) }
    }

    /// For each installed toolchain with a newer patch release of the same minor version, that
    /// release ("6.2.3" → "6.2.4"). A new minor (6.3) is a choice, not an update, so it is left out.
    public static func updates(installed: [String], releases: [SwiftRelease]) -> [String: String] {
        var result: [String: String] = [:]
        for version in installed {
            guard let have = SwiftVersion(string: version) else { continue }
            let newest = releases.compactMap { release -> (String, SwiftVersion)? in
                guard let v = SwiftVersion(string: release.version), v.parts.prefix(2) == have.parts.prefix(2), have < v,
                      !installed.contains(release.version) else { return nil }
                return (release.version, v)
            }.max { $0.1 < $1.1 }
            if let newest { result[version] = newest.0 }
        }
        return result
    }

    /// Used when swift.org cannot be reached.
    public static let fallback = SwiftRelease(version: "6.2.4")
}
