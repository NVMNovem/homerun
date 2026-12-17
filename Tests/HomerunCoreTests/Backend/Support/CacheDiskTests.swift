import Foundation
import Testing
@testable import HomerunCore

/// The cache disk's life in `homerun-vm`, with a plain file as the "ext4" and a copy as the clone.
@Suite struct CacheDiskTests {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-cache-\(UUID())")

    func request(_ vm: String = "vm-1", limit: UInt64 = 40 * .gibibyte, create: Bool = true) -> CacheRequest {
        CacheRequest(disk: dir.appendingPathComponent("default.ext4").path,
                     clone: dir.appendingPathComponent("clones/\(vm).ext4").path,
                     limitBytes: limit, updates: .allJobs, createDirectory: create)
    }

    func disk(_ request: CacheRequest) -> CacheDisk {
        CacheDisk(request: request,
                  format: { path, bytes in try Data("empty \(bytes)".utf8).write(to: URL(fileURLWithPath: path)) },
                  clone: { source, destination in try FileManager.default.copyItem(atPath: source, toPath: destination) })
    }

    func read(_ path: String) -> String? { (try? String(contentsOfFile: path, encoding: .utf8)) }

    @Test func theFirstJobMakesTheDiskAndANormalEndPromotesItsClone() throws {
        let job = disk(request())
        let generation = try job.checkOut()
        #expect(read(job.request.disk) == "empty \(40 * UInt64.gibibyte)")
        #expect(read(job.request.clone) == read(job.request.disk))
        // The job changes its clone; promoting makes it the cache and removes the clone.
        try Data("built".utf8).write(to: URL(fileURLWithPath: job.request.clone))
        #expect(job.promote(from: generation))
        #expect(read(job.request.disk) == "built")
        #expect(!FileManager.default.fileExists(atPath: job.request.clone))

        // The next job starts from it, in the same generation.
        let next = disk(request("vm-2"))
        #expect(try next.checkOut() == generation)
        #expect(read(next.request.clone) == "built")
    }

    @Test func aDiscardedCloneLeavesTheCacheAsItWas() throws {
        let job = disk(request())
        _ = try job.checkOut()
        try Data("half written".utf8).write(to: URL(fileURLWithPath: job.request.clone))
        job.discard()
        #expect(read(job.request.disk)?.hasPrefix("empty") == true)
        #expect(!FileManager.default.fileExists(atPath: job.request.clone))
    }

    @Test func aClearedCacheIsNotBroughtBackByAJobThatStartedBefore() throws {
        let job = disk(request())
        let generation = try job.checkOut()
        try CacheStore(defaultDirectory: dir).clear("default", configured: nil)
        #expect(!FileManager.default.fileExists(atPath: job.request.disk))
        #expect(!job.promote(from: generation))
        #expect(!FileManager.default.fileExists(atPath: job.request.disk))
        #expect(!FileManager.default.fileExists(atPath: job.request.clone))
        // The next job makes a new one, of a new generation.
        #expect(try disk(request("vm-2")).checkOut() != generation)
    }

    @Test func anotherLimitMakesANewDisk() throws {
        let first = disk(request())
        let generation = try first.checkOut()
        try Data("built".utf8).write(to: URL(fileURLWithPath: first.request.clone))
        first.promote(from: generation)

        let bigger = disk(request("vm-2", limit: 80 * .gibibyte))
        let newer = try bigger.checkOut()
        #expect(newer != generation)
        #expect(newer.limitBytes == 80 * .gibibyte)
        #expect(read(bigger.request.disk) == "empty \(80 * UInt64.gibibyte)")
    }

    @Test func twoJobsOfOneGenerationTheLastOneWins() throws {
        let a = disk(request("vm-a")), b = disk(request("vm-b"))
        let ga = try a.checkOut(), gb = try b.checkOut()
        try Data("a".utf8).write(to: URL(fileURLWithPath: a.request.clone))
        try Data("b".utf8).write(to: URL(fileURLWithPath: b.request.clone))
        #expect(a.promote(from: ga))
        #expect(b.promote(from: gb))
        #expect(read(a.request.disk) == "b")
    }

    @Test func aChosenFolderThatIsNotThereMeansNoCache() throws {
        let job = disk(request(create: false))
        #expect(throws: HomerunError.self) { try job.checkOut() }
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func aFailingCloneLeavesNoClone() throws {
        let job = CacheDisk(request: request(),
                            format: { path, _ in try Data().write(to: URL(fileURLWithPath: path)) },
                            clone: { _, _ in throw HomerunError.host("not APFS") })
        #expect(throws: HomerunError.self) { try job.checkOut() }
        #expect(!FileManager.default.fileExists(atPath: job.request.clone))
    }
}

@Suite struct CacheVerdictScannerTests {
    @Test func findsTheLineAcrossChunks() {
        var scanner = CacheVerdictScanner(nonce: "n-1")
        scanner.feed(Data("2026-12-17 10:00:09Z: Job build completed with result: Succeeded\nhomerun-ca".utf8))
        #expect(!scanner.keep)
        scanner.feed(Data("che n-1 keep\r\n".utf8))
        #expect(scanner.keep)
    }

    @Test func anotherNonceOrAPartialLineIsNotEnough() {
        var scanner = CacheVerdictScanner(nonce: "n-1")
        scanner.feed(Data("homerun-cache n-2 keep\nsay homerun-cache n-1 keep\nhomerun-cache n-1 keep".utf8))
        #expect(!scanner.keep)
    }
}
