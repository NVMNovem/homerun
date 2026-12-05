import Foundation
import os

/// The agent's log: os.Logger (subsystem com.novem.homerun, dynamic values private) plus a
/// rotating file (5 × 5 MB) that `homerun logs` reads. Callers never pass a secret here; secrets
/// are ``Redacted`` and print as `<redacted>` anyway.
public final class AgentLog: @unchecked Sendable {
    public static let subsystem = "com.novem.homerun"
    private let logger: Logger
    private let directory: URL
    private let lock = NSLock()
    private let maxBytes = 5 * 1024 * 1024
    private let keep = 5

    public init(directory: URL, category: String = "agent") {
        self.directory = directory
        logger = Logger(subsystem: Self.subsystem, category: category)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private var file: URL { directory.appendingPathComponent("agent.log") }

    public func write(_ message: String) {
        logger.info("\(message, privacy: .private)")
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        lock.withLock {
            let fm = FileManager.default
            if !fm.fileExists(atPath: file.path) {
                _ = fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.write(contentsOf: Data(line.utf8))
            if size > UInt64(maxBytes) { rotate() }
        }
    }

    private func rotate() {
        let fm = FileManager.default
        try? fm.removeItem(at: directory.appendingPathComponent("agent.log.\(keep - 1)"))
        for n in stride(from: keep - 2, through: 1, by: -1) {
            try? fm.moveItem(at: directory.appendingPathComponent("agent.log.\(n)"),
                             to: directory.appendingPathComponent("agent.log.\(n + 1)"))
        }
        try? fm.moveItem(at: file, to: directory.appendingPathComponent("agent.log.1"))
    }

    /// The last `lines` lines of the agent's log, or of one runner's console output.
    public func tail(runner: String?, lines: Int) throws -> String {
        let url = runner.map { directory.appendingPathComponent("\($0).log") } ?? file
        guard FileManager.default.fileExists(atPath: url.path) else {
            return runner == nil ? "(the agent has not logged anything yet)" : "(no log for \(runner!))"
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines + 1).joined(separator: "\n")
    }
}
