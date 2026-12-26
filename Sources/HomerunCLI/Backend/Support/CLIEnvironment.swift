import Foundation
import HomerunCore

/// The seams commands use, set once by the `homerun` executable (or by a test).
public struct CLIEnvironment: Sendable {
    public var connection: any AgentConnection
    public var service: any AgentService
    public var output: any OutputSink
    public var secrets: any SecretReader
    public var fileExists: @Sendable (String) -> Bool
    /// Facts the CLI gathers itself, for `homerun doctor` when the agent cannot be asked.
    public var localFacts: @Sendable () -> SystemFacts
    /// Opens a URL in the browser (the device-flow page). Does nothing in tests.
    public var openURL: @Sendable (URL) -> Void
    /// Where copies of Xcode archives go (``XcodeArchive``).
    public var xcodeFolder: URL
    /// This CLI, to tell whether the agent is the same build from the same app. Nil in tests.
    public var client: AgentClient?

    public init(connection: any AgentConnection, service: any AgentService, output: any OutputSink = StandardOutput(),
                secrets: any SecretReader = TerminalSecretReader(),
                fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                localFacts: @escaping @Sendable () -> SystemFacts = { SystemFacts(agentReachable: false) },
                openURL: @escaping @Sendable (URL) -> Void = { _ in },
                xcodeFolder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-xcode"),
                client: AgentClient? = nil) {
        self.xcodeFolder = xcodeFolder
        self.connection = connection
        self.service = service
        self.output = output
        self.secrets = secrets
        self.fileExists = fileExists
        self.localFacts = localFacts
        self.openURL = openURL
        self.client = client
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _current: CLIEnvironment?

    public static var current: CLIEnvironment {
        get {
            lock.withLock {
                guard let env = _current else { fatalError("CLIEnvironment.current is not set") }
                return env
            }
        }
        set { lock.withLock { _current = newValue } }
    }
}
