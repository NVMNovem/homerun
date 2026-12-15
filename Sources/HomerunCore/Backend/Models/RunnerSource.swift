import Foundation

/// Where runner configs come from. Both are full products: the token path is not a fallback.
public enum RunnerSource: Sendable, Equatable, Codable {
    /// A fine-grained token in this Mac's Keychain. No server.
    case token
    /// A Homerun service (Novem's shared one or the owner's own), with a device-flow session in
    /// the Keychain.
    case service(URL)

    /// Picks the source from what is configured. A configured service wins: it adds pushed job
    /// events and a watchdog. Throws ``HomerunError/noCredentials`` when neither is usable.
    public static func select(serviceURL: URL?, hasServiceSession: Bool, hasToken: Bool) throws -> RunnerSource {
        if let serviceURL, hasServiceSession { return .service(serviceURL) }
        if hasToken { return .token }
        if serviceURL != nil {
            throw HomerunError.refused("A Homerun service is set up but this Mac is not signed in to it. Run `homerun sign-in`.")
        }
        throw HomerunError.noCredentials
    }
}
