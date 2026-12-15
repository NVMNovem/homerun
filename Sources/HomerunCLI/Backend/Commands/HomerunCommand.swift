import ArgumentParser
import Foundation
import HomerunCore

/// `homerun`: the command line tool for Homerun. Everything goes through the agent; environments
/// are read-only here because images are managed in the app.
public struct HomerunCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "homerun",
        abstract: "Self-hosted GitHub Actions runners on this Mac, one fresh VM per job.",
        subcommands: [Setup.self, SignIn.self, SignOut.self, Token.self, Status.self, Start.self, Stop.self, Doctor.self, Logs.self,
                      Environments.self])

    public init() {}
}

func describe(_ bytes: UInt64) -> String {
    let gb = Double(bytes) / Double(UInt64.gibibyte)
    return gb == gb.rounded() ? "\(Int(gb)) GB" : String(format: "%.1f GB", gb)
}

/// Prints a failure the way a person reads it (no Swift error dump) and exits non-zero.
func fail(_ text: String) -> ExitCode {
    CLIEnvironment.current.output.error("homerun: \(text)")
    return ExitCode.failure
}
