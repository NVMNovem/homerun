import Foundation

/// An account setup can offer: one the signed-in person administers (service path), or the
/// token's own user (token path).
public struct AccountChoice: Sendable, Equatable, Codable, Hashable {
    public var login: String
    public var isOrganization: Bool

    public init(login: String, isOrganization: Bool) {
        self.login = login
        self.isOrganization = isOrganization
    }
}

/// A repository setup can offer.
public struct RepositoryChoice: Sendable, Equatable, Codable, Hashable {
    public var fullName: String
    public var isPrivate: Bool

    public init(fullName: String, isPrivate: Bool) {
        self.fullName = fullName
        self.isPrivate = isPrivate
    }
}
