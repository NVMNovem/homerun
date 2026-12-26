import Foundation
import HomerunCore
import Virtualization

/// One macOS image build: clones the freshly installed macOS (``MacBaseImage``), lets macOS 27
/// create the runner user and turn on SSH at the first start (no Setup Assistant), runs the setup
/// script as root and shuts the VM down cleanly. Keeps the new VM folder only if all of it worked.
/// Runs in a `homerun-vm provision` helper.
public final class MacProvisioner: @unchecked Sendable {
    /// First start of a new macOS until it has an address and answers on SSH.
    private static let firstStartTimeout: Duration = .seconds(900)

    private let request: ProvisionRequest
    private let output: FileHandle
    private let log: @Sendable (String) -> Void
    private let lock = NSLock()
    private var guest: MacGuest?
    private var shell: GuestShell?
    private var stopped = false

    public init(request: ProvisionRequest, output: FileHandle = .standardOutput, log: @escaping @Sendable (String) -> Void) {
        self.request = request
        self.output = output
        self.log = log
    }

    /// Returns the setup script's exit code.
    public func run() async throws -> Int32 {
        let fm = FileManager.default
        let work = URL(fileURLWithPath: request.vmDirectory), image = URL(fileURLWithPath: request.output)
        guard !fm.fileExists(atPath: image.path) else { throw HomerunError.host("\(image.path) exists") }
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        var keep = false
        defer { if !keep { try? fm.removeItem(at: image) } }

        let bundle = try MacBundle(folder: URL(fileURLWithPath: request.baseImage)).clone(to: image)
        let password = UUID().uuidString
        let address = VZMACAddress.randomLocallyAdministered()
        log("starting macOS for the first time")
        let guest = try await start(bundle, password: password, address: address)
        do {
            let shell = try await connect(guest, address: address, password: password, folder: work)
            log("macOS is up; running the setup script")
            let share = MacProvisionScript.share
            let code = try await shell.sudo("""
                mkdir -p \(share) && /sbin/mount_virtiofs \(MacProvisionScript.shareTag) \(share) \
                && exec /bin/bash \(share)/\(request.script)
                """, output: output).code
            if code == 0 {
                // A clean shutdown, so that every clone starts from a tidy disk. Only the build used SSH;
                // from the next start on it is off.
                _ = try await shell.sudo("launchctl disable system/com.openssh.sshd; umount \(share); shutdown -h now", output: nil)
                try await waitForShutdown(guest)
                keep = true
                log("image ready")
            } else {
                log("the setup script exited with \(code)")
            }
            await guest.stop()
            return code
        } catch {
            await guest.stop()
            throw lock.withLock { stopped } ? CancellationError() : error
        }
    }

    /// The helper was told to stop.
    public func stop() async {
        let (guest, shell) = lock.withLock {
            stopped = true
            return (self.guest, self.shell)
        }
        shell?.stop()
        await guest?.stop()
    }

    private func start(_ bundle: MacBundle, password: String, address: VZMACAddress) async throws -> MacGuest {
        let deadline = ContinuousClock.now + .seconds(30)
        while true {
            let guest = MacGuest(try bundle.configuration(
                cpus: request.cpus, memoryBytes: request.memoryBytes, macAddress: address,
                share: (MacProvisionScript.shareTag, URL(fileURLWithPath: request.shareDirectory))))
            try lock.withLock {
                guard !stopped else { throw CancellationError() }
                self.guest = guest
            }
            do {
                try await guest.startProvisioning(user: MacProvisionScript.user, password: password)
                return guest
            } catch let error as HomerunError { throw error } catch {
                // Right after an installation its VM may still hold the files for a moment.
                guard ContinuousClock.now < deadline else { throw error }
                log("could not start the VM yet: \(error.localizedDescription)")
                try await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// Waits for the VM's address and for SSH to accept the new user.
    private func connect(_ guest: MacGuest, address mac: VZMACAddress, password: String, folder: URL) async throws -> GuestShell {
        let deadline = ContinuousClock.now + Self.firstStartTimeout
        var problem = "it got no network address"
        while ContinuousClock.now < deadline {
            if guest.hasEnded { throw HomerunError.host("the macOS VM ended during its first start: \(await guest.waitUntilEnded() ?? "it was stopped")") }
            let leases = (try? String(contentsOfFile: "/var/db/dhcpd_leases", encoding: .utf8)) ?? ""
            if let ip = DHCPLeases.address(for: mac.string, in: leases) {
                let shell = try GuestShell(address: ip, password: password, folder: folder)
                try lock.withLock {
                    guard !stopped else { throw CancellationError() }
                    self.shell = shell
                }
                let answer = try await shell.run("true")
                if answer.code == 0 { return shell }
                let reason = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if reason != problem { log("waiting for the VM: \(reason)") }
                problem = reason
            }
            try await Task.sleep(for: .seconds(3))
        }
        let hint = problem.contains("No route to host")
            ? " Allow Homerun under System Settings, Privacy & Security, Local Network, and build again." : ""
        throw HomerunError.host("the new macOS VM did not answer: \(problem).\(hint)")
    }

    private func waitForShutdown(_ guest: MacGuest) async throws {
        let deadline = ContinuousClock.now + .seconds(300)
        while !guest.hasEnded {
            guard ContinuousClock.now < deadline else { throw HomerunError.host("the macOS VM did not shut down") }
            try await Task.sleep(for: .seconds(1))
        }
        if let error = await guest.waitUntilEnded() { throw HomerunError.host("the macOS VM ended badly: \(error)") }
    }
}
