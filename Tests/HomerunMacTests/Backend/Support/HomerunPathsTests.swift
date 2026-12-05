import Foundation
import Testing
@testable import HomerunMac

@Suite struct HomerunPathsTests {
    @Test func everythingLivesUnderApplicationSupport() {
        let paths = HomerunPaths.standard
        #expect(paths.root.path.hasSuffix("Library/Application Support/Homerun"))
        for url in [paths.configuration, paths.lock, paths.vms, paths.logs, paths.kernel, paths.initfs] {
            #expect(url.path.hasPrefix(paths.root.path))
        }
    }

    @Test func theMachineIdIsStableAndShort() {
        #expect(MachineIdentity.current == MachineIdentity.current)
        #expect(MachineIdentity.current.count == 6)
    }

    @Test func theAgentLogRotatesAndTails() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-log-\(UUID())")
        let log = AgentLog(directory: dir)
        for n in 1...5 { log.write("line \(n)") }
        let tail = try log.tail(runner: nil, lines: 2)
        #expect(tail.contains("line 5") && tail.contains("line 4") && !tail.contains("line 3"))
    }
}
