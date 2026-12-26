import Foundation

/// One runner image and the VM size it runs at. Maps to one label: `homerun-<name>`. The default
/// environment is what every Homerun runner gets; extra ones are selected by their label.
///
/// An environment with a ``recipe`` gets its image built by Homerun (``ImageBuilder``); one without
/// points at a golden ext4 made elsewhere (`homerun setup --image`).
public struct RunnerEnvironment: Sendable, Equatable, Codable, Identifiable {
    public var id: String { name }
    public var name: String
    public var os: RunnerOS
    public var arch: RunnerArch
    /// Golden ext4 rootfs, or for macOS a VM bundle folder. Every VM boots an APFS clone of it.
    /// Empty until the first build.
    public var rootfs: String
    public var cpus: Int
    public var memoryBytes: UInt64
    /// Is this the default environment.
    public var isDefault: Bool
    /// What Homerun builds the image from. Nil: an image made elsewhere.
    public var recipe: EnvironmentRecipe?
    /// What the current image was built from. Nil until Homerun built one.
    public var built: BuiltImage?
    /// The image before the last build, kept one build longer (``ImageRetention``).
    public var previousRootfs: String?
    /// The build cache. Nil: the defaults (on, 40 GB, every job updates it).
    public var cache: CacheSettings?

    public init(name: String, os: RunnerOS = .linux, arch: RunnerArch = .arm64, rootfs: String,
                cpus: Int = 4, memoryBytes: UInt64 = 8 * .gibibyte, isDefault: Bool = true,
                recipe: EnvironmentRecipe? = nil, built: BuiltImage? = nil, previousRootfs: String? = nil,
                cache: CacheSettings? = nil) {
        self.name = name
        self.os = os
        self.arch = arch
        self.rootfs = rootfs
        self.cpus = cpus
        self.memoryBytes = memoryBytes
        self.isDefault = isDefault
        self.recipe = recipe
        self.built = built
        self.previousRootfs = previousRootfs
        self.cache = cache
    }

    /// The cache settings in effect.
    public var cacheSettings: CacheSettings {
        get { cache ?? CacheSettings() }
        set { cache = newValue }
    }

    /// Jobs get a build cache. Linux VMs only for now.
    public var usesCache: Bool { os == .linux && cacheSettings.enabled }

    /// Has an image to boot.
    public var hasImage: Bool { !rootfs.isEmpty }

    /// The recipe differs from what the image was built from (or nothing was built yet).
    public var needsBuild: Bool {
        guard let recipe else { return false }
        return built?.recipe != recipe || !hasImage
    }

    /// The label a job uses to pick this environment.
    public var label: String { "homerun-\(name)" }
}

public enum RunnerOS: String, Sendable, Codable, CaseIterable {
    case linux, macOS
    /// The label GitHub uses (`Linux`, `macOS`).
    public var label: String { self == .linux ? "Linux" : "macOS" }
}

public enum RunnerArch: String, Sendable, Codable, CaseIterable {
    case arm64, x64
    public var label: String { self == .arm64 ? "ARM64" : "X64" }
}

public extension UInt64 {
    static let gibibyte: UInt64 = 1 << 30
}
