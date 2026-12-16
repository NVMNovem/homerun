import Foundation

/// Keeps this Mac's WebSocket to its Homerun service open (`GET /v1/events`): says `hello` with
/// what it serves, sends a heartbeat every `heartbeat_seconds`, hands pushed `job` frames to the
/// pool, and reconnects with backoff when the connection drops (1 s doubling to 60 s; 5 min after
/// a refusal, which a retry will not fix).
///
/// The heartbeats are what the service's watchdog watches. A Mac that is away past its limit with
/// jobs waiting gets its routing variable set to the fallback; on the next `welcome` the service
/// says where (`fallback_active`) and the pool takes the variable back.
public actor JobEventStream {

    public struct Handlers: Sendable {
        public var onJob: @Sendable (JobEventFrame.Job) async -> Void
        public var onWelcome: @Sendable (JobEventFrame.Welcome) async -> Void
        /// True once welcomed, false when the connection is lost.
        public var onConnection: @Sendable (Bool) async -> Void
        /// Whether the pool serves, for heartbeats.
        public var serving: @Sendable () async -> Bool

        public init(onJob: @escaping @Sendable (JobEventFrame.Job) async -> Void,
                    onWelcome: @escaping @Sendable (JobEventFrame.Welcome) async -> Void,
                    onConnection: @escaping @Sendable (Bool) async -> Void,
                    serving: @escaping @Sendable () async -> Bool) {
            self.onJob = onJob
            self.onWelcome = onWelcome
            self.onConnection = onConnection
            self.serving = serving
        }
    }

    /// How long a ping may go unanswered before the connection counts as lost.
    public static let pingTimeout = 10

    private let url: URL
    private let session: @Sendable () async throws -> Redacted<String>
    private let connector: any EventSocketConnector
    private let hello: @Sendable () async -> JobEventFrame.Hello
    private let handlers: Handlers
    private let sleep: RunnerPool.Sleep
    private let log: @Sendable (String) -> Void
    private var current: (any EventSocket)?
    private var stopped = false

    public init(serviceURL: URL, session: @escaping @Sendable () async throws -> Redacted<String>,
                connector: any EventSocketConnector, hello: @escaping @Sendable () async -> JobEventFrame.Hello,
                handlers: Handlers, sleep: @escaping RunnerPool.Sleep = { try await Task.sleep(for: $0) },
                log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.url = Self.eventsURL(serviceURL)
        self.session = session
        self.connector = connector
        self.hello = hello
        self.handlers = handlers
        self.sleep = sleep
        self.log = log
    }

    /// `https://host/base` → `wss://host/base/v1/events`.
    public static func eventsURL(_ service: URL) -> URL {
        var text = service.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasPrefix("https://") { text = "wss://" + text.dropFirst("https://".count) }
        else if text.hasPrefix("http://") { text = "ws://" + text.dropFirst("http://".count) }
        return URL(string: text + "/v1/events") ?? service
    }

    /// Delay before reconnect attempt `failures` (1-based).
    public static func backoff(after failures: Int, refused: Bool) -> Int {
        refused ? 300 : min(60, 1 << min(max(failures, 1) - 1, 6))
    }

    struct Refused: Error, CustomStringConvertible {
        var reason: String
        var description: String { "the Homerun service refused job events: \(reason)" }
    }

    struct Unexpected: Error, CustomStringConvertible {
        var description: String { "the Homerun service did not welcome this Mac" }
    }

    struct PingTimeout: Error, CustomStringConvertible {
        var description: String { "the Homerun service stopped answering" }
    }

    /// Connects and reconnects until ``stop()`` or cancellation.
    public func run() async {
        await withTaskCancellationHandler {
            await loop()
        } onCancel: {
            Task { await self.closeCurrent() }
        }
    }

    /// Says `bye` (the Mac stops on purpose, so the watchdog leaves it alone) and closes.
    public func stop() async {
        stopped = true
        if let current { try? await current.send(JobEventFrame.encode(JobEventFrame.Bye())) }
        await closeCurrent()
    }

    private func closeCurrent() async {
        let socket = current
        current = nil
        await socket?.close()
    }

    private func loop() async {
        var failures = 0
        var wasConnected = false
        while !Task.isCancelled && !stopped {
            var refused = false
            do {
                let token = try await session()
                let socket = try await connector.connect(url: url, headers: [
                    "Authorization": "Bearer \(token.value)", "User-Agent": GitHubClient.userAgent,
                ])
                current = socket
                if stopped { await closeCurrent(); return }
                try await socket.send(JobEventFrame.encode(await hello()))
                let welcome: JobEventFrame.Welcome
                switch JobEventFrame.decode(try await socket.receive()) {
                case let .welcome(value): welcome = value
                case let .refusal(reason): throw Refused(reason: reason)
                default: throw Unexpected()
                }
                failures = 0
                wasConnected = true
                log("job events: connected (heartbeat every \(welcome.heartbeat_seconds) s, watchdog after \(welcome.limit_seconds) s)")
                await handlers.onConnection(true)
                await handlers.onWelcome(welcome)
                try await serve(socket, heartbeat: max(5, welcome.heartbeat_seconds))
            } catch {
                if stopped || Task.isCancelled { break }
                refused = error is Refused
                failures += 1
                await closeCurrent()
                if wasConnected { await handlers.onConnection(false); wasConnected = false }
                let delay = Self.backoff(after: failures, refused: refused)
                log("job events: \(error); reconnecting in \(delay) s")
                do { try await sleep(.seconds(delay)) } catch { break }
            }
        }
        if wasConnected { await handlers.onConnection(false) }
    }

    /// Heartbeats and pings out, job frames in, until one side fails.
    private func serve(_ socket: any EventSocket, heartbeat: Int) async throws {
        let handlers = handlers, sleep = sleep
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                while true {
                    try await sleep(.seconds(heartbeat))
                    try await socket.send(JobEventFrame.encode(JobEventFrame.Heartbeat(serving: await handlers.serving())))
                    // A pulled cable can leave a socket that accepts sends but never delivers them.
                    try await Self.within(Self.pingTimeout, sleep: sleep) { try await socket.ping() }
                }
            }
            group.addTask {
                while true {
                    switch JobEventFrame.decode(try await socket.receive()) {
                    case let .job(job): await handlers.onJob(job)
                    case let .refusal(reason): throw Refused(reason: reason)
                    case .welcome, .other: break
                    }
                }
            }
            // A socket read does not end on cancellation; closing the socket ends it.
            do { try await group.next() } catch {
                group.cancelAll()
                await socket.close()
                throw error
            }
        }
    }

    /// Runs `body`, or throws ``PingTimeout`` after `seconds`. Does not wait for `body` to notice
    /// cancellation: a ping without a pong only ends when its socket closes.
    static func within(_ seconds: Int, sleep: @escaping RunnerPool.Sleep,
                       _ body: @escaping @Sendable () async throws -> Void) async throws {
        let once = Once()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            once.set(continuation)
            Task {
                do { try await body(); once.resume(.success(())) } catch { once.resume(.failure(error)) }
            }
            Task {
                try? await sleep(.seconds(seconds))
                once.resume(.failure(PingTimeout()))
            }
        }
    }

    /// Resumes a continuation the first time only.
    final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, any Error>?
        func set(_ continuation: CheckedContinuation<Void, any Error>) { lock.lock(); self.continuation = continuation; lock.unlock() }
        func resume(_ result: Result<Void, any Error>) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(with: result)
        }
    }
}
