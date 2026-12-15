import Foundation
import HomerunCore

/// Registers the agent with launchd (SMAppService) and says whether it is. Separate from the
/// connection because it works when the agent is not running.
public protocol AgentService: Sendable {
    var isRegistered: Bool { get }
    func register() throws
    func unregister() throws
    /// Opens System Settings, General, Login Items.
    func openLoginItems()
}

/// Where command output goes. Standard output, or a buffer in tests.
public protocol OutputSink: Sendable {
    func line(_ text: String)
    func error(_ text: String)
}

public struct StandardOutput: OutputSink {
    public init() {}
    public func line(_ text: String) { print(text) }
    public func error(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }
}

/// Reads a secret without echoing it or putting it on the command line.
public protocol SecretReader: Sendable {
    func readSecret(prompt: String) -> String?
}

public struct TerminalSecretReader: SecretReader {
    public init() {}
    public func readSecret(prompt: String) -> String? {
        if isatty(STDIN_FILENO) != 0, let p = getpass(prompt) { return String(cString: p) }
        return readLine(strippingNewline: true)
    }
}
