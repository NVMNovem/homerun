import Foundation

/// GitHub's device flow, proxied by a Homerun service: the service holds the App's client id and
/// trades GitHub's user token for its own session, so the Mac never sees a GitHub token. Only the
/// agent uses this; the device code and the session never leave it.
public struct ServiceDeviceFlow: Sendable {
    public struct Started: Sendable {
        public var signIn: ServiceSignIn
        public var deviceCode: Redacted<String>
        public var interval: Int
    }

    public enum Poll: Sendable, Equatable {
        case pending
        /// GitHub asks to poll less often, every `interval` seconds from now on.
        case slowDown(interval: Int)
        case complete(login: String, session: Redacted<String>)
    }

    private let baseURL: URL
    private let transport: any HTTPTransport

    public init(baseURL: URL, transport: any HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.transport = transport
    }

    public func start(now: Date = Date()) async throws -> Started {
        struct Reply: Decodable {
            let device_code: String, user_code: String, verification_uri: String
            let expires_in: Int, interval: Int
        }
        let response = try await send("POST", "/v1/device/start")
        try check(response, expect: [200])
        guard let reply = try? JSONDecoder().decode(Reply.self, from: response.body),
              let uri = URL(string: reply.verification_uri) else {
            throw HomerunError.malformedResponse("device/start")
        }
        let signIn = ServiceSignIn(service: baseURL, userCode: reply.user_code, verificationURI: uri,
                                   expiresAt: now.addingTimeInterval(TimeInterval(reply.expires_in)))
        return Started(signIn: signIn, deviceCode: Redacted(reply.device_code), interval: max(reply.interval, 1))
    }

    public func poll(deviceCode: Redacted<String>, machine: String) async throws -> Poll {
        struct Body: Encodable { let device_code: String; let machine: String }
        struct Reply: Decodable { let status: String; let interval: Int?; let login: String?; let session: String? }
        let response = try await send("POST", "/v1/device/poll", body: Body(device_code: deviceCode.value, machine: machine))
        switch response.status {
        case 403: throw HomerunError.refused("The sign-in was cancelled on GitHub.")
        case 410: throw HomerunError.refused("The sign-in code expired. Run `homerun sign-in` again.")
        default: try check(response, expect: [200, 201])
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: response.body) else {
            throw HomerunError.malformedResponse("device/poll")
        }
        switch reply.status {
        case "pending": return .pending
        case "slow_down": return .slowDown(interval: max(reply.interval ?? 10, 1))
        case "complete":
            guard let login = reply.login, let session = reply.session else { throw HomerunError.malformedResponse("device/poll") }
            return .complete(login: login, session: Redacted(session))
        default: throw HomerunError.malformedResponse("device/poll status \(reply.status)")
        }
    }

    /// Ends the session on the service. A session the service no longer knows is fine.
    public func signOut(session: Redacted<String>) async throws {
        let response = try await send("DELETE", "/v1/session", session: session)
        try check(response, expect: [204, 401])
    }

    private func check(_ response: HTTPResponse, expect: Set<Int>) throws {
        guard !expect.contains(response.status) else { return }
        if response.status == 503 { throw HomerunError.refused("The Homerun service at \(baseURL.host ?? "?") has no GitHub App yet.") }
        throw HomerunError.unexpectedStatus(response.status, GitHubClient.excerpt(response.body))
    }

    private func send(_ method: String, _ path: String, body: (any Encodable)? = nil,
                      session: Redacted<String>? = nil) async throws -> HTTPResponse {
        guard let url = URL(string: baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else {
            throw HomerunError.malformedResponse(path)
        }
        var headers = ["Accept": "application/json", "User-Agent": GitHubClient.userAgent]
        if let session { headers["Authorization"] = "Bearer \(session.value)" }
        var data: Data?
        if let body {
            data = try JSONEncoder().encode(body)
            headers["Content-Type"] = "application/json"
        }
        return try await transport.send(HTTPRequest(method: method, url: url, headers: headers, body: data))
    }
}
