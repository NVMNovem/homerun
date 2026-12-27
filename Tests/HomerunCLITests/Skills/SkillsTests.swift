import Foundation
import HomerunCore
import Testing
@testable import HomerunCLI

/// The skills in `skills/` ship with the command line they describe, so they must agree with it.
@Suite struct SkillsTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let names = ["environments", "service", "setup", "token", "troubleshoot", "workflows"].map { "homerun-\($0)" }

    static func text(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent("skills/\(name)/SKILL.md"), encoding: .utf8)
    }

    @Test func thereAreSix() throws {
        let folders = try FileManager.default.contentsOfDirectory(atPath: Self.root.appendingPathComponent("skills").path)
        #expect(folders.filter { !$0.hasPrefix(".") }.sorted() == Self.names)
    }

    @Test(arguments: names) func theFrontmatterFollowsTheSpecification(_ name: String) throws {
        let parts = try Self.text(name).components(separatedBy: "---\n")
        try #require(parts.count >= 3 && parts[0].isEmpty)
        let fields = Dictionary(uniqueKeysWithValues: parts[1].split(separator: "\n").compactMap { line -> (String, String)? in
            line.range(of: ": ").map { (String(line[..<$0.lowerBound]), String(line[$0.upperBound...])) }
        })
        #expect(fields["name"] == name)
        let description = try #require(fields["description"])
        #expect((1...1024).contains(description.count) && description.contains("Use when") && !description.contains(": "))
        #expect(try Self.text(name).split(separator: "\n").count < 500)
    }

    /// Every `homerun …` command line, in a code block or inline, parses.
    @Test(arguments: names) func everyCommandExists(_ name: String) throws {
        let text = try Self.text(name)
        let blocks = text.components(separatedBy: "```").enumerated().filter { $0.offset % 2 == 1 }.flatMap { $0.element.components(separatedBy: "\n") }
        let inline = text.components(separatedBy: "\n").flatMap { $0.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element) }
        let commands = (blocks + inline).filter { $0.hasPrefix("homerun ") }
            .map { $0.components(separatedBy: " #")[0].split(separator: " ").dropFirst().map(String.init) }
        #expect(!commands.isEmpty)
        for command in commands where command != ["--version"] {
            // Placeholders where a number belongs.
            let arguments = command.map { $0 == "ID" ? "3" : $0 }
            do { _ = try HomerunCommand.parseAsRoot(arguments) } catch {
                // `homerun setup` alone names the command; run like that it asks for its options.
                if arguments != ["setup"] { Issue.record("homerun \(command.joined(separator: " ")): \(HomerunCommand.message(for: error))") }
            }
        }
    }

    @Test func theDocumentationListsEveryTool() throws {
        let docs = try String(contentsOf: Self.root.appendingPathComponent("Docs/MCP.md"), encoding: .utf8)
        for tool in MCPTool.allCases { #expect(docs.contains("| `\(tool.rawValue)` |"), "\(tool.rawValue)") }
    }
}
