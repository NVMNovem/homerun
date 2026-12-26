import Foundation

/// The guest's end of the protocol, run by `homerun-guest` inside a macOS VM: takes one job from
/// the host, runs the entrypoint and streams its output back. The JIT config is only ever in the
/// entrypoint's environment, never in a file, a log or this process's output.
public enum GuestSession {
    public struct Command: Sendable, Equatable {
        public var executable: String
        public var arguments: [String]

        public init(executable: String, arguments: [String]) {
            self.executable = executable
            self.arguments = arguments
        }
    }

    /// Serves one job on a connected socket and returns once the runner has exited and the host was
    /// told. Blocks its thread.
    /// - Parameter command: how to run an entrypoint (as the runner user, in its login session).
    public static func run(descriptor: Int32, command: (_ entrypoint: String) throws -> Command) {
        let channel = LineChannel(descriptor: descriptor)
        channel.write(GuestMessage.encode(.hello(version: GuestMessage.version)))

        var start: (jit: Redacted<String>, entrypoint: String)?
        while start == nil {
            guard let line = channel.readLine() else { return }
            switch GuestMessage.decodeToGuest(line) {
            case let .start(jit, entrypoint): start = (jit, entrypoint)
            case .stop: return
            case nil: continue
            }
        }
        guard let start else { return }

        let child: ChildProcess
        do {
            let command = try command(start.entrypoint)
            child = try ChildProcess(executable: command.executable, arguments: command.arguments, environment: [
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "JITCONFIG": start.jit.value,
            ])
        } catch {
            channel.write(GuestMessage.encode(.failed("\(error)")))
            return
        }

        // Output, until every process that has the pipe is gone.
        let drained = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            while true {
                let data = child.output.availableData
                guard !data.isEmpty else { break }
                // In pieces, so a frame stays far below the line limit.
                var rest = data[...]
                while !rest.isEmpty {
                    channel.write(GuestMessage.encode(.output(Data(rest.prefix(64 << 10)))))
                    rest = rest.dropFirst(64 << 10)
                }
            }
            drained.signal()
        }
        // `stop`, or the host going away, stops the runner. Not once it ended: its pid may be reused.
        let ended = ExitBox()
        Thread.detachNewThread {
            while let line = channel.readLine() {
                if GuestMessage.decodeToGuest(line) == .stop { break }
            }
            if ended.value == nil { child.terminate() }
        }

        let code = child.wait()
        ended.set(code)
        // A process the job left behind may hold the pipe open; the job is over all the same.
        _ = drained.wait(timeout: .now() + 2)
        channel.write(GuestMessage.encode(.exited(code)))
    }
}
