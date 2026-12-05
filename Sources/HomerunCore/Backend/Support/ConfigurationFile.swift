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

    /// Problems a person must fix before serving, or nil.
    public static func problem(in configuration: PoolConfiguration) -> String? {
        if configuration.environments.isEmpty { return "no environment is configured" }
        if configuration.environments.filter(\.isDefault).count > 1 { return "more than one default environment" }
        if Set(configuration.environments.map { $0.name.lowercased() }).count != configuration.environments.count {
            return "two environments share a name"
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
