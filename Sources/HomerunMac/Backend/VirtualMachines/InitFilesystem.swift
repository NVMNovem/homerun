import Containerization
import Foundation

/// The guest's init (vminitd), from Apple's published vminit image, unpacked once into
/// `initfs.ext4` and shared read-only by every VM. We do not build vminitd ourselves (spike S1).
public enum InitFilesystem {
    public static let image = "ghcr.io/apple/containerization/vminit:0.33.3"

    /// Unpacks the init filesystem if it is not there yet. Called by the agent at start.
    public static func ensure(paths: HomerunPaths) async throws {
        guard !FileManager.default.fileExists(atPath: paths.initfs.path) else { return }
        try FileManager.default.createDirectory(at: paths.store, withIntermediateDirectories: true)
        let store = try ImageStore(path: paths.store)
        _ = try await store.getInitImage(reference: image).initBlock(at: paths.initfs, for: .linuxArm)
    }
}
