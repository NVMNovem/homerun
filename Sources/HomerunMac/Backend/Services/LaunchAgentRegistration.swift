import Foundation
import ServiceManagement

/// Registers homerund as a per-user launch agent from inside the app bundle
/// (Contents/Library/LaunchAgents/com.novem.homerun.agent.plist), with KeepAlive, so launchd
/// restarts it within seconds after a crash and starts it at login.
public struct LaunchAgentRegistration: Sendable {
    public init() {}

    private var service: SMAppService { SMAppService.agent(plistName: HomerunPaths.agentPlist) }

    public var isRegistered: Bool { service.status == .enabled }

    /// Registers the agent. macOS may ask the person to allow it under System Settings, General,
    /// Login Items; then this throws with that instruction.
    public func register() throws {
        switch service.status {
        case .enabled: return
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            throw RegistrationError.needsApproval
        default:
            do { try service.register() } catch {
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                    throw RegistrationError.needsApproval
                }
                throw RegistrationError.failed("\(error.localizedDescription). Run homerun from inside Homerun.app (Contents/MacOS/homerun).")
            }
        }
    }

    public func unregister() throws { try service.unregister() }

    public enum RegistrationError: Error, CustomStringConvertible {
        case needsApproval
        case failed(String)

        public var description: String {
            switch self {
            case .needsApproval:
                "Allow Homerun under System Settings, General, Login Items (opened for you), then run the command again."
            case let .failed(text): text
            }
        }
    }
}
