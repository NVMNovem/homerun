import Foundation

/// The host's end of the guest protocol: `homerun-vm` gives one job to the guest agent in a macOS
/// VM and copies the runner's output until it exits.
public final class GuestLink: Sendable {
    private let channel: LineChannel

    /// - Parameter descriptor: the connected vsock socket. Stays open; the caller owns it.
    public init(descriptor: Int32) { channel = LineChannel(descriptor: descriptor) }

    /// Starts the runner and returns its exit code. Blocks its thread, so give it one.
    public func run(jitConfig: Redacted<String>, entrypoint: String, output: (Data) -> Void) throws -> Int32 {
        guard let first = channel.readLine(), case let .hello(version)? = GuestMessage.decodeFromGuest(first) else {
            throw HomerunError.host("the VM's guest agent did not answer")
        }
        guard version == GuestMessage.version else {
            throw HomerunError.host("the image's guest agent speaks version \(version), Homerun \(GuestMessage.version); build the image again")
        }
        channel.write(GuestMessage.encode(.start(jitConfig: jitConfig, entrypoint: entrypoint)))
        while let line = channel.readLine() {
            switch GuestMessage.decodeFromGuest(line) {
            case let .output(data): output(data)
            case let .exited(code): return code
            case let .failed(reason): throw HomerunError.host("the VM could not start the runner: \(reason)")
            case .hello, nil: continue
            }
        }
        throw HomerunError.host("the VM's guest agent went away before the runner finished")
    }

    /// Asks the runner to stop; ``run(jitConfig:entrypoint:output:)`` then returns its exit code.
    public func requestStop() { channel.write(GuestMessage.encode(.stop)) }
}
