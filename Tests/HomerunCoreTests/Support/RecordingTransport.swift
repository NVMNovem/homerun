import Foundation
@testable import HomerunCore

/// Answers each request from `respond` and records it.
final class RecordingTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [HTTPRequest] = []
    private let respond: @Sendable (HTTPRequest) -> HTTPResponse

    init(_ respond: @escaping @Sendable (HTTPRequest) -> HTTPResponse) { self.respond = respond }

    var requests: [HTTPRequest] { lock.withLock { recorded } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock { recorded.append(request) }
        return respond(request)
    }
}

func json(_ status: Int, _ body: String, headers: [String: String] = [:]) -> HTTPResponse {
    HTTPResponse(status: status, headers: headers, body: Data(body.utf8))
}

extension HTTPRequest {
    var path: String { url.path + (url.query.map { "?\($0)" } ?? "") }
    var bodyText: String { String(decoding: body ?? Data(), as: UTF8.self) }
    var bodyJSON: [String: Any] { (try? JSONSerialization.jsonObject(with: body ?? Data())) as? [String: Any] ?? [:] }
}
