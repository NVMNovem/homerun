import Foundation
import HomerunCore
import Virtualization

/// A running macOS VM. Virtualization wants every call on the VM's own queue; this keeps them there
/// and gives them async form.
final class MacGuest: NSObject, VZVirtualMachineDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.novem.homerun.macos-vm")
    private let machine: VZVirtualMachine
    private let ended = ExitBox()
    private let lock = NSLock()
    private var stopError: String?

    init(_ configuration: VZVirtualMachineConfiguration) {
        machine = VZVirtualMachine(configuration: configuration, queue: queue)
        super.init()
        queue.sync { machine.delegate = self }
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { self.machine.start { continuation.resume(with: $0.mapError(Self.explain)) } }
        }
    }

    /// The first start after macOS was installed: macOS creates `user` (an administrator who is
    /// logged in automatically), turns on SSH and skips Setup Assistant. Needs macOS 27 on both sides.
    func startProvisioning(user: String, password: String) async throws {
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                queue.async {
                    do {
                        let provisioning = VZMacGuestProvisioningOptions()
                        provisioning.fullName = user
                        provisioning.username = user
                        provisioning.password = password
                        provisioning.logsInAutomatically = true
                        provisioning.enablesRemoteLogin = true
                        let options = VZMacOSVirtualMachineStartOptions()
                        try options.setGuestProvisioning(provisioning)
                        self.machine.start(options: options) { error in
                            if let error { continuation.resume(throwing: Self.explain(error)) } else { continuation.resume() }
                        }
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }
        #endif
        throw HomerunError.host(MacRecipe.hostProblem(macOSMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
            ?? "this Homerun was built without support for macOS images")
    }

    /// Shut down, stopped or crashed.
    var hasEnded: Bool { ended.value != nil }

    /// Suspends until the VM is off. Returns why it crashed, or nil when it shut down or was stopped.
    @discardableResult func waitUntilEnded() async -> String? {
        _ = await ended.wait()
        return lock.withLock { stopError }
    }

    /// Turns the VM off, as pulling the plug. Fine for a clone that is deleted next.
    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                guard self.machine.canStop else { return continuation.resume() }
                self.machine.stop { _ in continuation.resume() }
            }
        }
        ended.set(0)
    }

    func connect(port: UInt32) async throws -> GuestConnection {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<GuestConnection, any Error>) in
            queue.async {
                guard let device = self.machine.socketDevices.first as? VZVirtioSocketDevice, !self.hasEnded else {
                    return continuation.resume(throwing: HomerunError.host("the macOS VM is not running"))
                }
                device.connect(toPort: port) { continuation.resume(with: $0.map(GuestConnection.init)) }
            }
        }
    }

    /// Says what a person can do about the errors that are about this Mac, not the VM.
    static func explain(_ error: any Error) -> any Error {
        if let error = error as? VZError, error.code == .virtualMachineLimitExceeded {
            return HomerunError.host("macOS runs at most \(MacVirtualMachineLimit.maximum) macOS VMs at once, and other ones are running (another virtualization app?)")
        }
        return error
    }

    // MARK: VZVirtualMachineDelegate

    func guestDidStop(_ virtualMachine: VZVirtualMachine) { ended.set(0) }

    func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: any Error) {
        lock.withLock { stopError = "\(error)" }
        ended.set(1)
    }
}

/// An open vsock connection. Virtualization closes the descriptor when the object goes away.
final class GuestConnection: @unchecked Sendable {
    private let connection: VZVirtioSocketConnection
    init(_ connection: VZVirtioSocketConnection) { self.connection = connection }
    var descriptor: Int32 { connection.fileDescriptor }
    func close() { connection.close() }
}
