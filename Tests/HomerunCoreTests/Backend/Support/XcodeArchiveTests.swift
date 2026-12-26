import Foundation
import Testing
@testable import HomerunCore

@Suite struct XcodeArchiveTests {
    @Test func copiesOnceAndFindsUnusedOnes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("homerun-xcode-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("xcode"), source = dir.appendingPathComponent("Xcode_26.2.xip")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("xip".utf8).write(to: source)
        let copy = try XcodeArchive.adopt(source.path, into: folder)
        #expect(try String(contentsOfFile: copy, encoding: .utf8) == "xip")
        #expect(try XcodeArchive.adopt(copy, into: folder) == copy)
        #expect(FileManager.default.fileExists(atPath: copy))
        #expect(throws: (any Error).self) { try XcodeArchive.adopt("/x/Xcode.app", into: folder) }

        let environment = RunnerEnvironment(name: "macos", os: .macOS, rootfs: "", recipe: EnvironmentRecipe(macOS: MacRecipe(xcode: copy)))
        #expect(XcodeArchive.unused(in: folder, environments: [environment]).isEmpty)
        #expect(XcodeArchive.unused(in: folder, environments: []) == [copy])
    }
}
