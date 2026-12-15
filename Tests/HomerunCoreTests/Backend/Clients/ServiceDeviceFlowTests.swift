import Foundation
import Testing
@testable import HomerunCore

@Suite struct ServiceDeviceFlowTests {
    let base = URL(string: "https://homerun.example.com")!

    @Test func startKeepsTheDeviceCodeOutOfWhatIsShown() async throws {
        let t = RecordingTransport { _ in
            json(200, #"{"device_code":"DEVICE","user_code":"WXYZ-0000","verification_uri":"https://github.com/login/device","expires_in":600,"interval":5}"#)
        }
        let now = Date(timeIntervalSince1970: 1000)
        let started = try await ServiceDeviceFlow(baseURL: base, transport: t).start(now: now)
        #expect(t.requests[0].method == "POST" && t.requests[0].url.absoluteString == "https://homerun.example.com/v1/device/start")
        #expect(t.requests[0].headers["Authorization"] == nil)
        #expect(started.signIn.userCode == "WXYZ-0000")
        #expect(started.signIn.expiresAt == now.addingTimeInterval(600))
        #expect(started.interval == 5)
        #expect(started.deviceCode.value == "DEVICE")
        #expect(!"\(started.deviceCode)".contains("DEVICE"))
    }

    @Test func pollReadsEveryAnswer() async throws {
        let answers: [(HTTPResponse, ServiceDeviceFlow.Poll?)] = [
            (json(200, #"{"status":"pending"}"#), .pending),
            (json(200, #"{"status":"slow_down","interval":10}"#), .slowDown(interval: 10)),
            (json(201, #"{"status":"complete","login":"vdk","session":"hrs_X"}"#), .complete(login: "vdk", session: Redacted("hrs_X"))),
            (json(403, #"{"reason":"cancelled"}"#), nil),
            (json(410, #"{"reason":"expired"}"#), nil),
            (json(503, #"{"reason":"no app"}"#), nil),
        ]
        for (response, expected) in answers {
            let flow = ServiceDeviceFlow(baseURL: base, transport: RecordingTransport { _ in response })
            if let expected {
                let poll = try await flow.poll(deviceCode: Redacted("D"), machine: "m")
                #expect(poll == expected)
            } else {
                await #expect(throws: HomerunError.self) { try await flow.poll(deviceCode: Redacted("D"), machine: "m") }
            }
        }
    }

    @Test func signOutToleratesAnUnknownSession() async throws {
        let t = RecordingTransport { _ in json(401, "") }
        try await ServiceDeviceFlow(baseURL: base, transport: t).signOut(session: Redacted("hrs_X"))
        #expect(t.requests[0].method == "DELETE" && t.requests[0].url.path == "/v1/session")
    }
}
