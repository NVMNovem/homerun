import Foundation
import Testing
@testable import HomerunCore

@Suite struct HeartbeatTests {
    @Test func encodesCompactSortedJSON() {
        let heartbeat = Heartbeat(at: Date(timeIntervalSince1970: 1_766_005_200), os: [.macOS, .linux, .linux])
        #expect(heartbeat.encoded == #"{"at":1766005200,"os":["linux","macos"],"v":1}"#)
    }

    @Test func parsesWhatItWrites() {
        let heartbeat = Heartbeat(at: Date(timeIntervalSince1970: 1_766_005_200), os: [.linux])
        #expect(Heartbeat.parse(heartbeat.encoded) == heartbeat)
        #expect(Heartbeat.parse(Heartbeat.stopped(at: Date()).encoded)?.os == [])
    }

    @Test func refusesWhatItDoesNotUnderstand() {
        #expect(Heartbeat.parse(nil) == nil)
        #expect(Heartbeat.parse("") == nil)
        #expect(Heartbeat.parse("homerun") == nil)
        #expect(Heartbeat.parse(#"{"at":"soon","os":[],"v":1}"#) == nil)
        #expect(Heartbeat.parse(#"{"at":1,"os":["linux"],"v":2}"#) == nil)
        #expect(Heartbeat.parse(#"{"at":1,"os":["linux"]}"#) == nil)
    }
}
