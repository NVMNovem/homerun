import Foundation
import Testing
@testable import HomerunCore

@Suite struct AgentLockTests {
    @Test func aSecondAgentCannotTakeTheLockUntilTheFirstReleasesIt() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-\(UUID())/agent.lock").path
        var first: AgentLock? = try AgentLock(path: path)
        #expect(throws: HomerunError.self) { _ = try AgentLock(path: path) }
        _ = first
        first = nil
        _ = try AgentLock(path: path)
    }
}
