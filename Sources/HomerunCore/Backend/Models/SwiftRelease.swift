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

    /// Used when swift.org cannot be reached.
    public static let fallback = SwiftRelease(version: "6.2.4")
}
