import Foundation

/// Which built images can be deleted. Every job VM boots an APFS clone, which keeps its own blocks,
/// so a running job never needs the golden file again. Still, each environment keeps its previous
/// image one build longer: a VM that is starting right now may be cloning it.
public enum ImageRetention {
    /// - Parameters:
    ///   - files: the images in Homerun's own images directory (paths).
    ///   - environments: the configured environments.
    /// - Returns: the files no environment uses as its image or its previous image.
    public static func removable(files: [String], environments: [RunnerEnvironment]) -> [String] {
        let kept = Set(environments.flatMap { [$0.rootfs, $0.previousRootfs ?? ""] }.filter { !$0.isEmpty })
        return files.filter { !kept.contains($0) }.sorted()
    }
}
