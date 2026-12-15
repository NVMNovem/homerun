import Foundation
import Testing
@testable import HomerunCore

@Suite struct BuildInfoTests {
    @Test func readsWhatTheBundleScriptWrites() {
        let info = BuildInfo(info: ["CFBundleShortVersionString": "0.0.3", "CFBundleVersion": "24",
                                    "HomerunCommit": "aa29a50", "HomerunBuiltAt": "2026-12-15 15:40 UTC"])
        #expect(info.description == "Homerun 0.0.3 (build 24, aa29a50, 2026-12-15 15:40 UTC)")
    }

    @Test func aLocalBuildDoesNotRepeatItsCommit() {
        let info = BuildInfo(info: ["CFBundleShortVersionString": "aa29a50", "CFBundleVersion": "0",
                                    "HomerunCommit": "aa29a50"])
        #expect(info.description == "Homerun aa29a50 (build 0)")
    }

    @Test func aBuildFromSourceSaysSo() {
        #expect(BuildInfo(info: nil).description == "Homerun development (build 0)")
    }
}
