import Foundation
import Testing
@testable import HomerunCore

@Suite struct JobEventStreamTests {

    /// One fake socket: frames the test pushes in, frames the stream sent out.
    final class FakeSocket: EventSocket, @unchecked Sendable {
        private let lock = NSLock()
        private var inbox: [String] = []
        private var waiter: CheckedContinuation<String, any Error>?
        private var outbox: [String] = []
        private var isClosed = false
        let answersPings: Bool

        init(answersPings: Bool = true) { self.answersPings = answersPings }

        var sent: [String] { lock.withLock { outbox } }
        var closed: Bool { lock.withLock { isClosed } }

        func push(_ frame: String) {
            let waiter: CheckedContinuation<String, any Error>? = lock.withLock {
                if let waiter = self.waiter { self.waiter = nil; return waiter }
                inbox.append(frame)
                return nil
            }
            waiter?.resume(returning: frame)
        }

        func send(_ text: String) async throws {
            try lock.withLock {
                if isClosed { throw HomerunError.refused("closed") }
                outbox.append(text)
            }
        }

        func receive() async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                let ready: Result<String, any Error>? = lock.withLock {
                    if !inbox.isEmpty { return .success(inbox.removeFirst()) }
                    if isClosed { return .failure(HomerunError.refused("closed")) }
                    waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(with: ready) }
            }
        }

        func ping() async throws {
            if !answersPings { try await Task.sleep(for: .seconds(3600)) }
        }

        func close() async {
            let waiter: CheckedContinuation<String, any Error>? = lock.withLock {
                isClosed = true
                defer { self.waiter = nil }
                return self.waiter
            }
            waiter?.resume(throwing: HomerunError.refused("closed"))
        }
    }

    final class FakeConnector: EventSocketConnector, @unchecked Sendable {
        private let lock = NSLock()
        private var made: [FakeSocket] = []
        private var plan: [FakeSocket?]
        private(set) var headers: [String: String] = [:]

        /// nil in `plan`: that attempt fails to connect.
        init(_ plan: [FakeSocket?]) { self.plan = plan }

        var sockets: [FakeSocket] { lock.withLock { made } }

        func connect(url: URL, headers: [String: String]) async throws -> any EventSocket {
            let next: FakeSocket?? = lock.withLock {
                self.headers = headers
                return plan.isEmpty ? .some(FakeSocket()) : plan.removeFirst()
            }
            guard let socket = next ?? nil else { throw HomerunError.refused("offline") }
            lock.withLock { made.append(socket) }
            return socket
        }
    }

    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.withLock { items.append(item) } }
        var all: [String] { lock.withLock { items } }
    }

    static let welcome = #"{"type":"welcome","heartbeat_seconds":30,"limit_seconds":600,"fallback_active":["vdk/app"]}"#

    func stream(_ connector: FakeConnector, events: Recorder, sleeps: Recorder) -> JobEventStream {
        JobEventStream(
            serviceURL: URL(string: "https://homerun.example.com/")!,
            session: { Redacted("hrs_secret") }, connector: connector,
            hello: { JobEventFrame.Hello(mac: "mac1", targets: [.repository(owner: "vdk", name: "app")],
                                         variable: FallbackVariable(), serving: true) },
            handlers: .init(
                onJob: { events.add("job \($0.action) \($0.id)") },
                onWelcome: { events.add("welcome \($0.fallback_active)") },
                onConnection: { events.add("connected \($0)") },
                serving: { true }),
            sleep: { duration in
                sleeps.add("\(duration.components.seconds)")
                try await Task.sleep(for: .milliseconds(min(duration.components.seconds, 20)))
            })
    }

    @Test func helloWelcomeJobsAndHeartbeats() async {
        let socket = FakeSocket()
        let connector = FakeConnector([socket])
        let events = Recorder(), sleeps = Recorder()
        let stream = stream(connector, events: events, sleeps: sleeps)
        let task = Task { await stream.run() }

        #expect(await eventually { socket.sent.count == 1 })
        let hello = try? JSONDecoder().decode(JobEventFrame.Hello.self, from: Data(socket.sent[0].utf8))
        #expect(hello?.mac == "mac1" && hello?.targets == [JobEventFrame.Target(.repository(owner: "vdk", name: "app"))])
        #expect(hello?.variable?.name == "HOMERUN_RUNNER")
        #expect(connector.headers["Authorization"] == "Bearer hrs_secret")

        socket.push(Self.welcome)
        socket.push(#"{"type":"job","action":"queued","repository":"vdk/app","id":5,"run_id":50,"labels":["homerun"]}"#)
        #expect(await eventually { events.all == ["connected true", #"welcome ["vdk/app"]"#, "job queued 5"] })
        #expect(await eventually { socket.sent.contains(#"{"serving":true,"type":"heartbeat"}"#) })

        await stream.stop()
        await task.value
        #expect(socket.sent.last == #"{"type":"bye"}"#)
        #expect(socket.closed)
        #expect(events.all.last == "connected false")
    }

    @Test func reconnectsWithBackoffAfterADropAndAfterFailedAttempts() async {
        let first = FakeSocket(), second = FakeSocket()
        let connector = FakeConnector([first, nil, nil, second])
        let events = Recorder(), sleeps = Recorder()
        let stream = stream(connector, events: events, sleeps: sleeps)
        let task = Task { await stream.run() }

        #expect(await eventually { first.sent.count == 1 })
        first.push(Self.welcome)
        #expect(await eventually { events.all.contains("connected true") })
        await first.close()   // the cable is pulled
        #expect(await eventually { second.sent.count == 1 })
        second.push(Self.welcome)
        #expect(await eventually { events.all.filter { $0 == "connected true" }.count == 2 })
        #expect(events.all.contains("connected false"))
        // 1 s after the drop, then 2 s and 4 s after the failed attempts.
        #expect(Array(sleeps.all.filter { $0 != "30" && $0 != "10" }.prefix(3)) == ["1", "2", "4"])
        task.cancel(); await task.value
    }

    @Test func aRefusalWaitsFiveMinutes() async {
        let socket = FakeSocket()
        let connector = FakeConnector([socket])
        let events = Recorder(), sleeps = Recorder()
        let stream = stream(connector, events: events, sleeps: sleeps)
        let task = Task { await stream.run() }
        #expect(await eventually { socket.sent.count == 1 })
        socket.push(#"{"type":"error","reason":"dev is not an admin of vdk/app."}"#)
        #expect(await eventually { sleeps.all.contains("300") })
        #expect(!events.all.contains("connected true"))
        task.cancel(); await task.value
    }

    @Test func anUnansweredPingCountsAsALostConnection() async {
        let silent = FakeSocket(answersPings: false)
        let connector = FakeConnector([silent])
        let events = Recorder(), sleeps = Recorder()
        let stream = stream(connector, events: events, sleeps: sleeps)
        let task = Task { await stream.run() }
        #expect(await eventually { silent.sent.count == 1 })
        silent.push(Self.welcome)
        #expect(await eventually { events.all.contains("connected false") })
        #expect(silent.closed)
        #expect(await eventually { connector.sockets.count == 2 })
        task.cancel(); await task.value
    }

    @Test func urlsAndBackoff() {
        #expect(JobEventStream.eventsURL(URL(string: "https://homerun.novem.international/")!).absoluteString
                == "wss://homerun.novem.international/v1/events")
        #expect(JobEventStream.eventsURL(URL(string: "http://localhost:8080")!).absoluteString == "ws://localhost:8080/v1/events")
        #expect((1...8).map { JobEventStream.backoff(after: $0, refused: false) } == [1, 2, 4, 8, 16, 32, 60, 60])
        #expect(JobEventStream.backoff(after: 1, refused: true) == 300)
    }

    @Test func jobFramesDecode() {
        let frame = JobEventFrame.decode(#"{"type":"job","action":"queued","repository":"vdk/app","id":5,"run_id":50,"labels":["homerun"]}"#)
        guard case let .job(job) = frame else { Issue.record("not a job"); return }
        #expect(job.queuedJob == QueuedJob(id: 5, runID: 50, labels: ["homerun"], target: .repository(owner: "vdk", name: "app")))
        #expect(JobEventFrame.decode("nonsense") == .other("?"))
    }
}
