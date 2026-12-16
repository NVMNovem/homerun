import Foundation

/// A WebSocket of text frames. A protocol so ``JobEventStream`` tests on Linux without a network;
/// homerund passes a URLSession one (HomerunMac).
public protocol EventSocket: Sendable {
    func send(_ text: String) async throws
    /// The next text frame. Throws once the socket is closed or broken.
    func receive() async throws -> String
    /// A WebSocket ping; returns when the pong arrives.
    func ping() async throws
    func close() async
}

public protocol EventSocketConnector: Sendable {
    /// Opens a socket. `headers` carry the session; never log them.
    func connect(url: URL, headers: [String: String]) async throws -> any EventSocket
}
