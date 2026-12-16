import AppKit
import Foundation

/// Quits this app and opens it again from its bundle on disk, for when Homerun was updated while
/// the window kept running the old version.
enum AppRelauncher {
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Waits until this process has quit, so `open` starts the new version instead of
        // bringing this one forward.
        process.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", path]
        try? process.run()
        NSApp.terminate(nil)
    }
}
