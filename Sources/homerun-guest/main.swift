// homerun-guest: runs inside a macOS VM as a root launch daemon, installed in the image when it is
// built. At every boot it listens on vsock, takes one job from homerun-vm on the Mac, runs the
// runner as the runner user, reports how it ended and shuts the VM down. It is part of the image,
// so it stays small: what may change (the entrypoint) comes from the Mac with the job.

import Darwin
import Foundation
import HomerunCore

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)   // the Mac going away is an error to handle, not a reason to die

func note(_ s: String) { print("\(ISO8601DateFormatter().string(from: Date())) \(s)") }

func powerOff() -> Never {
    note("shutting down")
    let shutdown = Process()
    shutdown.executableURL = URL(fileURLWithPath: "/sbin/shutdown")
    shutdown.arguments = ["-h", "now"]
    try? shutdown.run()
    sleep(600)
    exit(0)
}

/// Waits for one connection from the Mac.
func acceptConnection() -> Int32? {
    let listener = socket(AF_VSOCK, SOCK_STREAM, 0)
    guard listener >= 0 else { note("vsock: \(String(cString: strerror(errno)))"); return nil }
    var address = sockaddr_vm()
    address.svm_len = UInt8(MemoryLayout<sockaddr_vm>.size)
    address.svm_family = sa_family_t(AF_VSOCK)
    address.svm_port = GuestMessage.port
    address.svm_cid = UInt32(bitPattern: -1)   // VMADDR_CID_ANY
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_vm>.size)) }
    }
    guard bound == 0, listen(listener, 1) == 0 else { note("vsock listen: \(String(cString: strerror(errno)))"); return nil }
    note("listening on vsock \(GuestMessage.port)")
    let connection = accept(listener, nil, nil)
    // The Mac is the only peer; no second connection.
    close(listener)
    guard connection >= 0 else { note("accept: \(String(cString: strerror(errno)))"); return nil }
    return connection
}

/// The runner user's id, once it is logged in on the console (automatic login), so the job has a
/// session for simulators and UI tests. After 60 seconds the job runs without one.
func sessionUser() throws -> uid_t {
    guard let entry = getpwnam(MacProvisionScript.user) else {
        throw HomerunError.host("the image has no \(MacProvisionScript.user) user")
    }
    let uid = entry.pointee.pw_uid
    for _ in 0..<120 {
        var info = stat()
        if stat("/dev/console", &info) == 0, info.st_uid == uid { return uid }
        usleep(500_000)
    }
    note("\(MacProvisionScript.user) is not logged in; running without a login session")
    return uid
}

guard let connection = acceptConnection() else { powerOff() }
note("connected")
GuestSession.run(descriptor: connection) { entrypoint in
    // `launchctl asuser` enters the user's login session, `sudo` drops root. JITCONFIG goes along in
    // the environment, never on a command line.
    GuestSession.Command(executable: "/bin/launchctl", arguments: [
        "asuser", "\(try sessionUser())", "/usr/bin/sudo", "-H", "-u", MacProvisionScript.user,
        "--preserve-env=JITCONFIG", "/bin/bash", "-c", entrypoint,
    ])
}
note("the runner is done")
// The Mac stops the VM as soon as it has read the exit code; this is for when it is gone.
sleep(10)
powerOff()
