import Foundation
import HomerunCore

/// Runs commands in the build VM with macOS's own `ssh`. The password goes to `ssh` through its
/// environment (SSH_ASKPASS) and to `sudo` through stdin, never onto a command line or into a file.
final class GuestShell: @unchecked Sendable {
    private let address: String
    private let password: String
    private let askpass: URL
    private let lock = NSLock()
    private var running: Process?
    private var stopped = false

    /// - Parameter folder: gets the small script that hands `ssh` the password from its environment.
    init(address: String, password: String, folder: URL) throws {
        self.address = address
        self.password = password
        askpass = folder.appendingPathComponent("askpass.sh")
        let script = "#!/bin/sh\nprintf '%s\\n' \"$HOMERUN_BUILD_PASSWORD\"\n"
        guard FileManager.default.createFile(atPath: askpass.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700]) else {
            throw HomerunError.host("cannot write \(askpass.path)")
        }
    }

    /// Runs `command` as root. Its output goes to `output`, or is returned when that is nil.
    func sudo(_ command: String, output: FileHandle?) async throws -> (code: Int32, text: String) {
        let quoted = "'" + command.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return try await run("sudo -S -p '' /bin/bash -c \(quoted)", input: password + "\n", output: output)
    }

    func run(_ command: String, input: String = "", output: FileHandle? = nil) async throws -> (code: Int32, text: String) {
        let ssh = Process()
        ssh.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        ssh.arguments = [
            "-F", "/dev/null", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR",
            "-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=password,keyboard-interactive",
            "-o", "NumberOfPasswordPrompts=1", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=8", "-T", "\(MacProvisionScript.user)@\(address)", command,
        ]
        ssh.environment = [
            "PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "SSH_ASKPASS": askpass.path, "SSH_ASKPASS_REQUIRE": "force",
            "HOMERUN_BUILD_PASSWORD": password,
        ]
        let stdin = Pipe(), captured = Pipe()
        ssh.standardInput = stdin
        ssh.standardOutput = output ?? captured
        ssh.standardError = output ?? captured
        let exit = ExitBox()
        ssh.terminationHandler = { exit.set($0.terminationStatus) }
        try lock.withLock {
            guard !stopped else { throw CancellationError() }
            try ssh.run()
            running = ssh
        }
        try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? stdin.fileHandleForWriting.close()
        let code = await exit.wait()
        lock.withLock { running = nil }
        // Only short commands are captured, so their output fits the pipe.
        let text = output == nil ? String(decoding: captured.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : ""
        return (code, text)
    }

    func stop() {
        lock.withLock {
            stopped = true
            running?.terminate()
        }
    }
}
