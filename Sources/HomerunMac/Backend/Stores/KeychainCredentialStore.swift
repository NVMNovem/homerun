import Foundation
import HomerunCore
import Security

/// Secrets as generic-password items in the login Keychain, readable after first unlock and on
/// this device only. Created by the agent itself through the Security API, so the agent reads
/// them without a prompt.
public struct KeychainCredentialStore: CredentialStore {
    public static let service = "com.novem.homerun"
    static let tokenAccount = "github-token"
    static let sessionAccount = "service-session"

    public init() {}

    public func token() throws -> Redacted<String>? { try read(Self.tokenAccount) }

    public func setToken(_ token: Redacted<String>?) throws {
        try delete(Self.tokenAccount)
        if let token { try add(Self.tokenAccount, token.value) }
    }

    public func serviceSession() throws -> Redacted<String>? { try read(Self.sessionAccount) }

    public func setServiceSession(_ session: Redacted<String>?) throws {
        try delete(Self.sessionAccount)
        if let session { try add(Self.sessionAccount, session.value) }
    }

    private func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: account]
    }

    private func read(_ account: String) throws -> Redacted<String>? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Self.error(status) }
        return Redacted(String(decoding: data, as: UTF8.self))
    }

    private func add(_ account: String, _ value: String) throws {
        var attributes = base(account)
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecAttrLabel as String] = "Homerun (\(account))"
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw Self.error(status) }
    }

    private func delete(_ account: String) throws {
        let status = SecItemDelete(base(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    private static func error(_ status: OSStatus) -> HomerunError {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        return HomerunError.host("Keychain: \(text)")
    }
}
