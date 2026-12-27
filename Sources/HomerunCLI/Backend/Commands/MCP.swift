import ArgumentParser
import Foundation
import HomerunCore

/// `homerun mcp`: a local MCP server for AI agents (M5.5). The client starts it and talks over
/// stdin and stdout, so it opens no port and can do no more than this command line.
struct MCP: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Serve this Mac's Homerun to an AI agent over MCP (stdio).",
        discussion: """
            An MCP client starts this itself, for example: claude mcp add homerun -- homerun mcp
            It has no tool that reads or sets a credential. See Docs/MCP.md.
            """)

    func run() async throws {
        let server = MCPServer(tools: MCPToolbox(CLIEnvironment.current))
        // stdout carries only messages, and is written at once: `print` would buffer on a pipe.
        while let line = readLine() {
            guard let reply = await server.reply(to: line) else { continue }
            try FileHandle.standardOutput.write(contentsOf: Data((reply + "\n").utf8))
        }
    }
}
