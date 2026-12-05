import Foundation

public enum HomerunError: Error, Equatable, CustomStringConvertible {
    /// GitHub answered with a status we do not expect. The excerpt never contains the request.
    case unexpectedStatus(Int, String)
    /// GitHub answered 401: the token is wrong, revoked or expired.
    case badCredentials
    /// GitHub answered 403 and said which permission is missing.
    case missingPermission(String)
    case malformedResponse(String)
    /// A safety gate refused to register a runner; the text is for a person.
    case refused(String)
    /// The VM host could not start or stop a machine.
    case host(String)
    /// No way to mint runner configs is set up.
    case noCredentials
    case invalidConfiguration(String)

    public var description: String {
        switch self {
        case let .unexpectedStatus(code, body): "GitHub answered \(code): \(body)"
        case .badCredentials: "GitHub refused the token (401). It is wrong, revoked or expired."
        case let .missingPermission(p): "The token lacks a permission GitHub asks for: \(p)"
        case let .malformedResponse(what): "GitHub's answer could not be read (\(what))"
        case let .refused(reason): reason
        case let .host(reason): "The VM host failed: \(reason)"
        case .noCredentials: "No GitHub access is set up. Run `homerun setup` or add a token."
        case let .invalidConfiguration(reason): "Invalid configuration: \(reason)"
        }
    }
}
