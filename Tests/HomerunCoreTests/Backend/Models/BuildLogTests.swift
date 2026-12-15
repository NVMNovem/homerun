import Foundation
import Testing
@testable import HomerunCore

@Suite struct BuildLogTests {
    @Test func stepsAdvanceAsLinesArriveInAnyChunks() {
        var log = BuildLog(expected: ["apt packages", "Swift 6.3", "clean up"])
        log.feed("== 10:00:00 apt pack")
        #expect(log.steps.map(\.state) == [.pending, .pending, .pending])
        log.feed("ages\nGet:1 http://ports.ubuntu.com\n== 10:01:00 Swift 6.3\n")
        #expect(log.steps.map(\.state) == [.done, .running, .pending])
        log.feed("== 10:02:00 clean up\n== 10:02:05 done\n")
        #expect(log.steps.map(\.state) == [.done, .done, .done])
    }

    @Test func aFailureMarksTheRunningStep() {
        var log = BuildLog(expected: ["apt packages", "Swift 6.3", "clean up"])
        log.feed("== 10:00:00 apt packages\n== 10:01:00 Swift 6.3\ngpg: BAD signature\n")
        log.finish(success: false)
        #expect(log.steps.map(\.state) == [.done, .failed, .pending])
    }

    @Test func aFailureBeforeAnyStepMarksTheFirst() {
        var log = BuildLog(expected: ["apt packages"])
        log.finish(success: false)
        #expect(log.steps.map(\.state) == [.failed])
    }

    @Test func unexpectedStepsAreAddedAndOtherLinesIgnored() {
        var log = BuildLog(expected: [])
        log.feed("== not a step\n== 10:00:00 surprise\n")
        #expect(log.steps == [BuildStep("surprise", .running)])
    }
}
