import Foundation
import Testing
@testable import HomerunCore

@Suite struct HomerunServiceClientTests {
    func client(_ t: RecordingTransport) -> HomerunServiceClient {
        HomerunServiceClient(baseURL: URL(string: "https://homerun.example.com/")!, session: { Redacted("SESSION") }, transport: t)
    }

    @Test func mintsThroughTheServiceWithTheSessionOnly() async throws {
        let t = RecordingTransport { _ in json(201, #"{"runner_id":9,"encoded_jit_config":"JIT"}"#) }
        let runner = try await client(t).registerJITRunner(at: .organization("o"), name: "n", labels: ["self-hosted"],
                                                           runnerGroupID: 4, allowPublicRepository: false)
        #expect(runner.id == 9 && runner.encodedConfiguration.value == "JIT")
        let r = try #require(t.requests.first)
        #expect(r.url.absoluteString == "https://homerun.example.com/v1/runners/jitconfig")
        #expect(r.headers["Authorization"] == "Bearer SESSION")
        #expect((r.bodyJSON["target"] as? [String: Any])?["owner"] as? String == "o")
        #expect(r.bodyJSON["runner_group_id"] as? Int == 4)
        #expect(r.bodyJSON["allow_public_repository"] == nil)
    }

    @Test func aPublicRepositoryOverrideIsSentOnlyWhenTheOwnerAllowedIt() async throws {
        let t = RecordingTransport { _ in json(201, #"{"runner_id":9,"encoded_jit_config":"JIT"}"#) }
        _ = try await client(t).registerJITRunner(at: .repository(owner: "vdk", name: "oss"), name: "n",
                                                  labels: ["self-hosted"], runnerGroupID: 1, allowPublicRepository: true)
        #expect(t.requests[0].bodyJSON["allow_public_repository"] as? Bool == true)
    }

    @Test func aBusyRunnerOrABusyServiceIsExplained() async {
        for (status, words) in [(409, "refused the change"), (503, "not set up")] {
            let t = RecordingTransport { _ in json(status, #"{"reason":"x"}"#) }
            do {
                try await client(t).remove(at: .organization("o"), runnerID: 1)
                Issue.record("expected an error for \(status)")
            } catch let HomerunError.refused(text) {
                #expect(text.contains(words))
            } catch { Issue.record("\(error)") }
        }
    }

    @Test func aNonAdminIsToldSo() async {
        let t = RecordingTransport { _ in json(403, #"{"reason":"not an admin of o"}"#) }
        do {
            _ = try await client(t).runners(at: .organization("o"))
            Issue.record("expected refusal")
        } catch let HomerunError.refused(text) {
            #expect(text.contains("not an admin"))
        } catch { Issue.record("\(error)") }
    }

    @Test func repositoryTargetsGoInTheQuery() async throws {
        let t = RecordingTransport { _ in json(204, "") }
        try await client(t).remove(at: .repository(owner: "o", name: "r"), runnerID: 5)
        #expect(t.requests[0].path == "/v1/runners/5?owner=o&repository=r")
    }
}
