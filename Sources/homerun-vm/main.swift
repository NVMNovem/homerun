// homerun-vm: runs one job's VM (Linux or macOS), then exits. Started by homerund, one process per VM, so a
// crashing VM takes down only its own job.
//
// `homerun-vm provision`: builds one environment image instead. stdin: a ProvisionRequest as JSON.
// stdout: the setup script's output. SIGTERM stops the build VM; the unfinished image is deleted.
// `homerun-vm macos-latest` prints the newest macOS Apple offers for VMs as JSON, `homerun-vm
// macos-install` installs one from a MacInstallRequest on stdin.
//
// stdin, line 1: HelperRequest as JSON. Line 2: the JIT config. Then stdin stays open; when it
// closes (homerund died), the VM is stopped. SIGTERM: the runner gets SIGTERM; a second SIGTERM,
// or 20 s without an exit, stops the VM. stdout: the runner's console output. stderr: our own log.

import ContainerizationOS
import Darwin
import Foundation
import HomerunCore
import HomerunMac

func note(_ s: String) { FileHandle.standardError.write(Data("[homerun-vm] \(s)\n".utf8)) }

let verb = CommandLine.arguments.dropFirst().first

/// Reads the one-line JSON request of a build verb.
func readRequest<Request: Decodable>(_ type: Request.Type) -> Request {
    guard let line = readLine(strippingNewline: true), let request = try? JSONDecoder().decode(type, from: Data(line.utf8)) else {
        note("no valid request on stdin")
        exit(65)
    }
    return request
}

/// Calls `stop` at every SIGTERM or SIGINT.
func onStopSignal(_ stop: @escaping @Sendable () async -> Void) {
    let stops = AsyncSignalHandler.create(notify: [SIGINT, SIGTERM])
    Task.detached {
        for await _ in stops.signals {
            note("stopping the build")
            await stop()
        }
    }
}

do {
    switch verb {
    case "provision":
        let request = readRequest(ProvisionRequest.self)
        switch request.os {
        case .linux:
            let provisioner = LinuxProvisioner(request: request, log: note)
            onStopSignal { await provisioner.stop() }
            exit(try await provisioner.run())
        case .macOS:
            let provisioner = MacProvisioner(request: request, log: note)
            onStopSignal { await provisioner.stop() }
            exit(try await provisioner.run())
        }
    case "macos-latest":
        let latest = try JSONEncoder().encode(try await MacInstaller.latest())
        FileHandle.standardOutput.write(latest + Data("\n".utf8))
        exit(0)
    case "macos-install":
        let installer = MacInstaller(request: readRequest(MacInstallRequest.self))
        onStopSignal { installer.stop() }
        try await installer.run()
        exit(0)
    default: break
    }
} catch {
    note("\(error)")
    exit(70)
}

guard verb == "run" else {
    note("usage: homerun-vm run | provision | macos-latest | macos-install   (started by homerund; reads its request from stdin)")
    exit(64)
}
guard let requestLine = readLine(strippingNewline: true),
      let request = try? JSONDecoder().decode(HelperRequest.self, from: Data(requestLine.utf8)) else {
    note("no valid request on stdin")
    exit(65)
}
guard let jitLine = readLine(strippingNewline: true), !jitLine.isEmpty else {
    note("no JIT config on stdin")
    exit(65)
}
let jit = Redacted(jitLine)

let vm: any JobVirtualMachine = switch request.os {
case .linux: LinuxVirtualMachine(request: request, log: note)
case .macOS: MacVirtualMachine(request: request, log: note)
}

/// Stops on the first of: SIGTERM/SIGINT (twice escalates), stdin closing, or a hung shutdown.
let signals = AsyncSignalHandler.create(notify: [SIGINT, SIGTERM])
Task.detached {
    var count = 0
    for await _ in signals.signals {
        count += 1
        await vm.stop(force: count > 1)
        if count == 1 {
            Task.detached {
                try? await Task.sleep(for: .seconds(20))
                await vm.stop(force: true)
            }
        }
    }
}
Thread.detachNewThread {
    // Blocks until the agent closes our stdin, which it only does by dying.
    while FileHandle.standardInput.availableData.count > 0 {}
    note("agent went away, stopping")
    Task { await vm.stop(force: false); try? await Task.sleep(for: .seconds(10)); await vm.stop(force: true) }
}

do {
    let code = try await vm.run(jitConfig: jit)
    exit(code)
} catch {
    note("\(error)")
    exit(70)
}
