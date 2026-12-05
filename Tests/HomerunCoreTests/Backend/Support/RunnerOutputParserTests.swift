import Testing
@testable import HomerunCore

@Suite struct RunnerOutputParserTests {
    @Test func reportsListeningRunningAndFinishedAcrossChunkBoundaries() {
        var parser = RunnerOutputParser()
        var events: [MachineEvent] = []
        for chunk in ["√ Connected to GitHub\n\n2026-12-03 20:14:05Z: Listen", "ing for Jobs\n2026-12-03 20:14:09Z: Running job: bu",
                      "ild\r\n2026-12-03 20:14:21Z: Job build completed with result: Succeeded\n"] {
            events += parser.feed(chunk)
        }
        #expect(events == [.listening, .jobStarted("build"), .jobFinished("Succeeded")])
    }

    @Test func ignoresUnrelatedLines() {
        var parser = RunnerOutputParser()
        #expect(parser.feed("Runner reconnected.\nCurrent runner version: '2.330.0'\n").isEmpty)
    }
}
