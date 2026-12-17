import Foundation

/// Free disk space a job needs before its VM starts (M3.3). A job VM boots an APFS clone of its
/// image and, with a build cache, a clone of the cache; both grow with what the job writes. When
/// the disk is this full, starting a job could fill it and break the running ones and macOS too.
/// Image builds have their own, larger floor (``ImageBuilder/minimumFreeDisk``).
public enum DiskGate {
    public static let minimumForJob: UInt64 = 10 * .gibibyte

    /// Why no job may start, for a person; nil when there is room.
    public static func refusalForJob(freeBytes: UInt64) -> String? {
        guard freeBytes < minimumForJob else { return nil }
        return "Only \(gigabytes(freeBytes)) of disk space is free; Homerun starts jobs again once \(gigabytes(minimumForJob)) is free. Clear a build cache in Environments or free up space on the Mac."
    }
}
