import Foundation
import Testing
@testable import HomerunCore

@Suite struct SwiftReleaseTests {
    @Test func onlySwift6WithAnUbuntu2404ArmBuildNewestFirst() throws {
        let json = """
            [
              {"name": "5.10", "date": "2024-03-05", "platforms": [{"name": "Ubuntu 24.04", "archs": ["x86_64", "aarch64"]}]},
              {"name": "6.0", "platforms": [{"name": "Ubuntu 22.04", "archs": ["aarch64"]}]},
              {"name": "6.2.4", "date": "2026-02-01", "platforms": [{"name": "Ubuntu 24.04", "archs": ["x86_64", "aarch64"]}]},
              {"name": "6.10", "platforms": [{"name": "Ubuntu 24.04", "archs": ["aarch64"]}, {"name": "Windows 10", "platform": "Windows"}]},
              {"name": "6.3", "platforms": [{"name": "Ubuntu 24.04", "archs": ["x86_64"]}]}
            ]
            """
        #expect(try SwiftRelease.parse(Data(json.utf8)).map(\.version) == ["6.10", "6.2.4"])
    }
}
