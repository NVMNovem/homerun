import Foundation

/// An environment's build cache: one sparse ext4 disk on the Mac that every job VM gets its own
/// APFS clone of, mounted as the runner's work folder. After a job that may update it, the clone
/// replaces the disk, so checkouts, dependencies and `.build` carry over to the next job.
public struct CacheSettings: Sendable, Equatable, Codable {
    public var enabled: Bool
    /// The disk's size. It is sparse: it takes only what is on it.
    public var limitBytes: UInt64
    /// Which jobs may update the cache. Every job reads it.
    public var updates: CacheUpdates

    public static let defaultLimitBytes: UInt64 = 40 * .gibibyte
    /// Limits offered in the app.
    public static let limitChoices: [UInt64] = [10, 20, 40, 80, 160].map { $0 * .gibibyte }

    public init(enabled: Bool = true, limitBytes: UInt64 = CacheSettings.defaultLimitBytes,
                updates: CacheUpdates = .allJobs) {
        self.enabled = enabled
        self.limitBytes = limitBytes
        self.updates = updates
    }

    /// What is wrong, for a person; nil when it is fine.
    public var problem: String? {
        limitBytes < .gibibyte ? "The cache needs at least 1 GB." : nil
    }
}

public enum CacheUpdates: String, Sendable, Equatable, Codable, CaseIterable {
    /// Every job that ends normally becomes the new cache.
    case allJobs
    /// Only pushes to the repository's default branch; pull requests and other events read the
    /// cache but leave it as it was.
    case defaultBranchPushes

    public var title: String {
        switch self {
        case .allJobs: "All jobs"
        case .defaultBranchPushes: "Only pushes to the default branch"
        }
    }

    /// The value the job-completed hook in the VM checks (``ProvisionScript``).
    public var hookValue: String { self == .allJobs ? "all" : "default-branch" }
}

/// The cache part of one ``HelperRequest``: where the disk is and where this VM's clone goes.
/// Both are on the same volume, so the clone is instant and promoting it is one `rename(2)`.
public struct CacheRequest: Sendable, Equatable, Codable {
    /// `<cache folder>/<environment>.ext4`.
    public var disk: String
    /// `<cache folder>/clones/<vm>.ext4`.
    public var clone: String
    public var limitBytes: UInt64
    public var updates: CacheUpdates
    /// Create the cache folder if it is missing. False for a folder the person chose (an external
    /// volume): when it is not there, the job runs without the cache.
    public var createDirectory: Bool

    public init(disk: String, clone: String, limitBytes: UInt64, updates: CacheUpdates, createDirectory: Bool) {
        self.disk = disk
        self.clone = clone
        self.limitBytes = limitBytes
        self.updates = updates
        self.createDirectory = createDirectory
    }
}
