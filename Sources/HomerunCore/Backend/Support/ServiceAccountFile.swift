import Foundation

/// Which Homerun service this Mac is signed in to, as JSON readable by the user only. Gone when
/// signed out.
public struct ServiceAccountFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() throws -> ServiceAccount? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do { return try JSONDecoder().decode(ServiceAccount.self, from: Data(contentsOf: url)) } catch {
            throw HomerunError.invalidConfiguration("\(url.path) cannot be read: \(error)")
        }
    }

    public func save(_ account: ServiceAccount?) throws {
        guard let account else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.appendingPathExtension("new")
        guard FileManager.default.createFile(atPath: temp.path, contents: try JSONEncoder().encode(account),
                                             attributes: [.posixPermissions: 0o600]) else {
            throw HomerunError.invalidConfiguration("cannot write \(temp.path)")
        }
        _ = try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temp, to: url)
    }
}
