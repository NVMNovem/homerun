import ArgumentParser
import Foundation
import HomerunCore

/// `homerun battery [on|off]`: whether this Mac takes jobs while it runs on battery.
struct Battery: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Take jobs on battery, or only when plugged in (the default).",
        discussion: "Without on or off it shows the setting. Below \(ServingPolicy.minimumBatteryPercent)% charge Homerun pauses either way.")

    enum Setting: String, ExpressibleByArgument, CaseIterable { case on, off }

    @Argument(help: "on: take jobs on battery too. off: only when plugged in.") var setting: Setting?

    func run() async throws {
        let env = CLIEnvironment.current
        do {
            guard var configuration = try await env.connection.configuration() else {
                throw HomerunError.refused("Nothing is set up yet. Run `homerun setup`.")
            }
            if let setting {
                configuration.servesOnBattery = setting == .on ? true : nil
                try await env.connection.setConfiguration(configuration)
            }
            env.output.line(configuration.servesOnBattery == true
                ? "This Mac takes jobs on battery, down to \(ServingPolicy.minimumBatteryPercent)%."
                : "This Mac takes jobs only when it is plugged in.")
        } catch { throw fail("\(error)") }
    }
}
