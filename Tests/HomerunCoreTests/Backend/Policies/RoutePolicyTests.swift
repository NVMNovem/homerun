import Foundation
import Testing
@testable import HomerunCore

@Suite struct RoutePolicyTests {
    let now = Date(timeIntervalSince1970: 1_766_005_200)

    func beat(_ secondsAgo: Int, _ os: [RunnerOS] = [.linux]) -> String {
        Heartbeat(at: now.addingTimeInterval(TimeInterval(-secondsAgo)), os: os).encoded
    }

    @Test func aFreshHeartbeatRoutesToHomerun() {
        let route = RoutePolicy.route(heartbeat: beat(30), os: .linux, now: now)
        #expect(route.onHomerun && route.reason == .fresh)
        #expect(route.runsOn == #"["self-hosted","homerun","Linux"]"#)
    }

    @Test func staleMissingAndMalformedFallBack() {
        #expect(RoutePolicy.route(heartbeat: beat(181), os: .linux, now: now).reason == .stale)
        #expect(RoutePolicy.route(heartbeat: beat(180), os: .linux, now: now).reason == .fresh)
        #expect(RoutePolicy.route(heartbeat: nil, os: .linux, now: now).reason == .missing)
        #expect(RoutePolicy.route(heartbeat: "  ", os: .linux, now: now).reason == .missing)
        #expect(RoutePolicy.route(heartbeat: "homerun", os: .linux, now: now).reason == .malformed)
        // A heartbeat far in the future: a broken clock, not a Mac to trust.
        #expect(RoutePolicy.route(heartbeat: beat(-120), os: .linux, now: now).reason == .malformed)
        #expect(RoutePolicy.route(heartbeat: beat(-30), os: .linux, now: now).reason == .fresh)
        let route = RoutePolicy.route(heartbeat: nil, os: .linux, now: now)
        #expect(!route.onHomerun && route.runsOn == #""ubuntu-24.04""#)
    }

    @Test func aStoppedMacFallsBackAtOnce() {
        let route = RoutePolicy.route(heartbeat: Heartbeat.stopped(at: now).encoded, os: .linux, now: now)
        #expect(!route.onHomerun && route.reason == .stopped)
    }

    @Test func fallbackPerOperatingSystem() {
        #expect(RoutePolicy.route(heartbeat: nil, os: .macOS, now: now).runsOn == #""macos-15""#)
        let other = RoutePolicy.route(heartbeat: beat(10, [.linux]), os: .macOS, now: now)
        #expect(other.reason == .otherOS && other.runsOn == #""macos-15""#)
        let mac = RoutePolicy.route(heartbeat: beat(10, [.linux, .macOS]), os: .macOS, now: now)
        #expect(mac.onHomerun && mac.runsOn == #"["self-hosted","homerun-macos","macOS"]"#)
    }

    @Test func customLabelsAndFallback() {
        let home = RoutePolicy.route(heartbeat: beat(5), os: .linux, now: now, labels: ["self-hosted", "homerun-swift"])
        #expect(home.runsOn == #"["self-hosted","homerun-swift"]"#)
        let away = RoutePolicy.route(heartbeat: nil, os: .linux, now: now, fallback: "ubuntu-24.04-arm")
        #expect(away.runsOn == #""ubuntu-24.04-arm""#)
        let list = RoutePolicy.route(heartbeat: nil, os: .linux, now: now, fallback: #"["self-hosted","big"]"#)
        #expect(list.runsOn == #"["self-hosted","big"]"#)
        #expect(RoutePolicy.route(heartbeat: beat(100), os: .linux, now: now, maxAgeSeconds: 60).reason == .stale)
    }
}
