import Foundation

/// The agent's XPC interface. Values travel as JSON (`Data`) of HomerunCore's Codable models;
/// errors as text for a person. The token is the only secret that crosses it, once, from the
/// app or CLI to the agent. A service sign-in sends only the user code back; the device code and
/// the session stay in the agent.
@objc public protocol AgentXPCProtocol {
    func status(reply: @escaping @Sendable (Data?, String?) -> Void)
    func start(reply: @escaping @Sendable (String?) -> Void)
    func stop(drain: Bool, reply: @escaping @Sendable (String?) -> Void)
    func configuration(reply: @escaping @Sendable (Data?, String?) -> Void)
    func setConfiguration(_ json: Data, reply: @escaping @Sendable (String?) -> Void)
    func setToken(_ token: String, reply: @escaping @Sendable (String?) -> Void)
    func startServiceSignIn(_ service: String, reply: @escaping @Sendable (Data?, String?) -> Void)
    func finishServiceSignIn(reply: @escaping @Sendable (String?, String?) -> Void)
    func signOutOfService(reply: @escaping @Sendable (String?) -> Void)
    func systemFacts(reply: @escaping @Sendable (Data?, String?) -> Void)
    func logs(runner: String?, lines: Int, reply: @escaping @Sendable (String?, String?) -> Void)
    func buildImage(_ environment: String, reply: @escaping @Sendable (String?) -> Void)
    func cancelImageBuild(_ environment: String, reply: @escaping @Sendable (String?) -> Void)
    func installKernel(reply: @escaping @Sendable (String?) -> Void)
    func clearCache(_ environment: String, reply: @escaping @Sendable (String?) -> Void)
    func accounts(reply: @escaping @Sendable (Data?, String?) -> Void)
    func runnerGroups(_ organization: String, reply: @escaping @Sendable (Data?, String?) -> Void)
    func repositories(_ owner: String, reply: @escaping @Sendable (Data?, String?) -> Void)
}

public enum AgentXPC {
    public static var interface: NSXPCInterface { NSXPCInterface(with: AgentXPCProtocol.self) }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// The code-signing requirement both sides check: the same Team ID as this process. Nil for
    /// an ad-hoc signed development build, which has no Team ID; then no check is possible.
    public static var sameTeamRequirement: String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any], let team = dict[kSecCodeInfoTeamIdentifier as String] as? String
        else { return nil }
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }
}
