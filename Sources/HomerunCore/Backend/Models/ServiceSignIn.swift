import Foundation

/// What a person needs to approve this Mac on GitHub: a code to type at a URL. The device code
/// that goes with it stays inside the agent.
public struct ServiceSignIn: Sendable, Equatable, Codable {
    public var service: URL
    public var userCode: String
    public var verificationURI: URL
    public var expiresAt: Date

    public init(service: URL, userCode: String, verificationURI: URL, expiresAt: Date) {
        self.service = service
        self.userCode = userCode
        self.verificationURI = verificationURI
        self.expiresAt = expiresAt
    }
}
