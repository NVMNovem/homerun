import Foundation

/// Where the agent keeps secrets: the Keychain on the Mac, memory in tests. Only the agent holds
/// one; the app and CLI pass a new secret once and keep no copy.
public protocol CredentialStore: Sendable {
    func token() throws -> Redacted<String>?
    func setToken(_ token: Redacted<String>?) throws
    func serviceSession() throws -> Redacted<String>?
    func setServiceSession(_ session: Redacted<String>?) throws
}
