// swift-tools-version: 6.2
import PackageDescription

// HomerunCore and HomerunCLI build and test on Linux (CI on GitHub-hosted Ubuntu). Everything
// that needs Virtualization.framework, the Keychain, XPC or launchd is macOS-only, so those targets
// only exist when the manifest is evaluated on a Mac.

var products: [Product] = [
    .library(name: "HomerunCore", targets: ["HomerunCore"]),
]
var dependencies: [Package.Dependency] = [
    .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
]
var targets: [Target] = [
    // Pool and scheduling policy, GitHub client, labels, safety gates, budget, models. Foundation only.
    .target(name: "HomerunCore"),
    // The `homerun` command line tool's commands, over an `AgentConnection` seam so they test on Linux.
    .target(name: "HomerunCLI", dependencies: [
        "HomerunCore",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
    ]),
    .testTarget(name: "HomerunCoreTests", dependencies: ["HomerunCore"]),
    .testTarget(name: "HomerunCLITests", dependencies: ["HomerunCLI"]),
]

#if os(macOS)
dependencies += [
    // Pinned exactly: Containerization's API is only source-stable within a minor version.
    .package(url: "https://github.com/apple/containerization.git", exact: "0.33.3"),
]
targets += [
    // Keychain, agent lock, XPC protocol, SMAppService, the Containerization VM runner.
    .target(name: "HomerunMac", dependencies: [
        "HomerunCore",
        .product(name: "Containerization", package: "containerization"),
        .product(name: "ContainerizationOCI", package: "containerization"),
        .product(name: "ContainerizationOS", package: "containerization"),
        .product(name: "ContainerizationExtras", package: "containerization"),
        .product(name: "ContainerizationEXT4", package: "containerization"),
    ]),
    // The per-user launchd agent: the only process that registers runners or starts VMs.
    .executableTarget(name: "homerund", dependencies: ["HomerunCore", "HomerunMac"]),
    // One process per VM, so a crashing VM takes down only its own job.
    .executableTarget(name: "homerun-vm", dependencies: [
        "HomerunCore", "HomerunMac",
        .product(name: "ContainerizationOS", package: "containerization"),
    ]),
    // Runs inside macOS VMs: takes one job over vsock and runs the runner. Copied into the image.
    .executableTarget(name: "homerun-guest", dependencies: ["HomerunCore"]),
    // The command line tool. Talks to homerund over XPC.
    .executableTarget(name: "homerun", dependencies: [
        "HomerunCLI", "HomerunMac",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
    ]),
    // Homerun.app's window and menu bar extra (SwiftUI). Asks homerund over XPC like the CLI.
    .executableTarget(name: "HomerunApp", dependencies: ["HomerunCore", "HomerunMac"]),
    .testTarget(name: "HomerunMacTests", dependencies: ["HomerunMac"]),
]
#endif

let package = Package(
    name: "homerun",
    platforms: [.macOS("26.0")],
    products: products,
    dependencies: dependencies,
    targets: targets
)
