import Foundation

/// The Homerun service this Mac is signed in to, and as whom. Not a secret: the session itself is
/// in the Keychain.
public struct ServiceAccount: Sendable, Equatable, Codable {
    public var service: URL
    public var login: String

    public init(service: URL, login: String) {
        self.service = service
        self.login = login
    }

    /// Novem's shared service, the default for `homerun sign-in` and the app.
    public static let sharedService = URL(string: "https://homerun.novem.international")!

    /// https, or plain http for a service on this Mac only. A session must not cross the network
    /// in the clear.
    public static func validate(_ url: URL) throws {
        let host = url.host?.lowercased() ?? ""
        switch url.scheme?.lowercased() {
        case "https" where !host.isEmpty: return
        case "http" where host == "localhost" || host == "127.0.0.1" || host == "::1": return
        default: throw HomerunError.invalidConfiguration("\(url.absoluteString) is not an https address of a Homerun service")
        }
    }
}
