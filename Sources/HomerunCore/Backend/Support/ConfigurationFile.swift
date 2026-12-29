import Foundation

/// The agent's non-secret settings as JSON, readable by the user only.
public struct ConfigurationFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() throws -> PoolConfiguration? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do { return try JSONDecoder().decode(PoolConfiguration.self, from: Data(contentsOf: url)) } catch {
            throw HomerunError.invalidConfiguration("\(url.path) cannot be read: \(error)")
        }
    }

    public func save(_ configuration: PoolConfiguration) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(configuration)
        let temp = url.appendingPathExtension("new")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw HomerunError.invalidConfiguration("cannot write \(temp.path)")
        }
        _ = try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temp, to: url)
    }

    /// Environment names become a label (`homerun-<name>`) and file names.
    public static func isEnvironmentName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, ("a"..."z").contains(first), name.count <= 32 else { return false }
        return name.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    /// Problems a person must fix before serving, or nil.
    public static func problem(in configuration: PoolConfiguration) -> String? {
        if configuration.environments.isEmpty { return "no environment is configured" }
        if configuration.environments.filter(\.isDefault).count > 1 { return "more than one default environment" }
        if Set(configuration.environments.map { $0.name.lowercased() }).count != configuration.environments.count {
            return "two environments share a name"
        }
        if let bad = configuration.environments.first(where: { !Self.isEnvironmentName($0.name) }) {
            return "\(bad.name) is not an environment name (lowercase letters, digits and dashes)"
        }
        // Every macOS runner carries homerun-macos, so no Linux environment may have it as its label.
        if configuration.environments.contains(where: { $0.os == .linux && $0.label == LabelPolicy.macProduct }) {
            return "the name macos is for a macOS environment"
        }
        // The same for homerun-x64, which every X64 runner carries.
        if configuration.environments.contains(where: { $0.arch != .x64 && $0.label == LabelPolicy.x64Product }) {
            return "the name x64 is for an X64 environment"
        }
        if configuration.environments.contains(where: { $0.os == .macOS && $0.isDefault }) {
            return "a macOS environment cannot be the default; jobs pick it with \(LabelPolicy.macProduct) or its own label"
        }
        if configuration.environments.contains(where: { $0.os == .macOS && $0.arch != .arm64 }) {
            return "macOS environments are ARM64 only"
        }
        if let bad = configuration.environments.first(where: { $0.recipe != nil && ($0.recipe?.macOS != nil) != ($0.os == .macOS) }) {
            return "\(bad.name): the recipe is not for \(bad.os.label)"
        }
        if let problem = MacVirtualMachineLimit.problem(environments: configuration.environments, scope: configuration.scope) {
            return problem
        }
        if let bad = configuration.environments.first(where: { $0.recipe?.problem != nil }) {
            return "\(bad.name): \(bad.recipe!.problem!)"
        }
        if let bad = configuration.environments.first(where: { $0.cache?.problem != nil }) {
            return "\(bad.name): \(bad.cache!.problem!)"
        }
        if let folder = configuration.cacheDirectory, !folder.hasPrefix("/") {
            return "the cache folder \(folder) is not an absolute path"
        }
        if let heartbeat = configuration.heartbeatVariable {
            if !heartbeat.name.hasPrefix("HOMERUN_") { return "the heartbeat variable must start with HOMERUN_" }
            if !(15...600).contains(heartbeat.intervalSeconds) { return "the heartbeat interval must be 15 to 600 seconds" }
        }
        switch configuration.scope {
        case let .organization(name, group):
            if name.isEmpty { return "the organisation name is empty" }
            if group < 1 { return "the runner group id is invalid" }
        case let .repositories(list):
            if list.isEmpty { return "no repository is picked" }
            if let bad = list.first(where: { RunnerTarget(repository: $0) == nil }) { return "\(bad) is not OWNER/NAME" }
        }
        return nil
    }
}
