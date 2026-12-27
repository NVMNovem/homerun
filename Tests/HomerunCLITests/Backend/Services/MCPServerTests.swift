import Foundation
import HomerunCore
import Testing
@testable import HomerunCLI

@Suite struct MCPServerTests {
    let agent = FakeAgent()

    func server(patience: Duration = .seconds(5)) -> MCPServer {
        let env = CLIEnvironment(connection: agent, service: FakeService(), output: BufferOutput(),
                                 localFacts: { SystemFacts(agentReachable: false) })
        return MCPServer(tools: MCPToolbox(env, patience: patience), build: BuildInfo(version: "1.2.3", build: "4"))
    }

    func send(_ server: MCPServer, _ method: String, _ params: [String: JSONValue] = [:], version: String? = MCPServer.version) async throws -> JSONValue {
        var params = params
        if let version {
            params["_meta"] = ["io.modelcontextprotocol/protocolVersion": .string(version), "io.modelcontextprotocol/clientCapabilities": [:]]
        }
        let line = JSONValue.object(["jsonrpc": "2.0", "id": 7, "method": .string(method), "params": .object(params)]).text()
        let reply = try #require(await server.reply(to: line))
        #expect(!reply.contains("\n"))
        let message = try JSONDecoder().decode(JSONValue.self, from: Data(reply.utf8))
        #expect(message["id"] == 7 && message["jsonrpc"] == "2.0")
        return message
    }

    /// A tool's text, and whether it failed.
    func call(_ server: MCPServer, _ tool: MCPTool, _ arguments: [String: JSONValue] = [:]) async throws -> (text: String, failed: Bool) {
        let result = try #require(try await send(server, "tools/call", ["name": .string(tool.rawValue), "arguments": .object(arguments)])["result"])
        guard case let .array(content)? = result["content"] else { throw MCPToolbox.ToolError("no content") }
        return (try #require(content.first?["text"]?.string), result["isError"] == true)
    }

    func serve(_ repositories: [String] = ["vdk/app"], busy: Bool = false) async {
        await agent.setStored(PoolConfiguration(scope: .repositories(repositories), environments: [RunnerEnvironment(name: "default", rootfs: "/i")],
                                                publicRepositoryOverrides: ["vdk/open"]))
        let runner = RunnerSnapshot(name: "homerun-a-1", environment: "default", target: "vdk/app", state: .busy, memoryBytes: 8 * .gibibyte, startedAt: Date())
        await agent.setStatus(RunnerPoolStatus(serving: true, runners: busy ? [runner] : [], budgetBytes: 10 * .gibibyte))
    }

    // MARK: Protocol

    @Test func theStatelessRevisionNeedsNoHandshake() async throws {
        let server = server()
        let discovered = try #require(try await send(server, "server/discover")["result"])
        #expect(discovered["supportedVersions"] == ["2026-07-28"])
        #expect(discovered["resultType"] == "complete")
        #expect(discovered["ttlMs"] != nil && discovered["cacheScope"] == "public")
        #expect(discovered["_meta"]?["io.modelcontextprotocol/serverInfo"]?["version"] == "1.2.3")
        let list = try #require(try await send(server, "tools/list")["result"])
        #expect(list["resultType"] == "complete" && list["tools"] != nil)
        #expect(try await send(server, "ping")["error"]?["code"] == -32601)
        let refused = try #require(try await send(server, "tools/list", version: "1900-01-01")["error"])
        #expect(refused["code"] == -32022)
        #expect(refused["data"] == ["supported": ["2026-07-28"], "requested": "1900-01-01"])
    }

    @Test func olderClientsOpenWithInitialize() async throws {
        let server = server()
        // What a client that speaks both sends first gets an error it falls back on.
        #expect(try await send(server, "server/discover", version: nil)["error"] != nil)
        #expect(try await send(server, "tools/list", version: nil)["error"] != nil)
        let opened = try await send(server, "initialize", ["protocolVersion": "2025-06-18"], version: nil)
        #expect(opened["result"]?["protocolVersion"] == "2025-06-18")
        #expect(opened["result"]?["serverInfo"]?["name"] == "homerun")
        #expect(await server.reply(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(try await send(server, "ping", version: nil)["result"] == [:])
        let list = try #require(try await send(server, "tools/list", version: nil)["result"])
        #expect(list["tools"] != nil && list["ttlMs"] == nil && list["resultType"] == nil)
        let unknown = try await send(self.server(), "initialize", ["protocolVersion": "2030-01-01"], version: nil)
        #expect(unknown["result"]?["protocolVersion"] == "2025-11-25")
    }

    @Test func badMessagesGetAnErrorAndDoNotStopTheServer() async throws {
        let server = server()
        #expect(await server.reply(to: "{nope")?.contains("-32700") == true)
        #expect(await server.reply(to: "[]")?.contains("-32600") == true)
        #expect(await server.reply(to: "  ") == nil)
        #expect(await server.reply(to: #"{"jsonrpc":"2.0","id":1,"result":{}}"#) == nil)
        #expect(try await send(server, "tools/call", ["name": "set_token"])["error"]?["code"] == -32602)
        #expect(try await call(server, .status, ["x": 1]).failed)
    }

    // MARK: The tools

    @Test func noToolTouchesACredentialAndChangesAreMarked() {
        for tool in MCPTool.allCases {
            for word in ["token", "secret", "credential", "sign", "public", "key"] {
                #expect(!tool.rawValue.contains(word))
                #expect(!tool.arguments.contains { $0.contains(word) })
            }
            #expect(tool.definition["annotations"]?["readOnlyHint"] == .bool(!tool.changesSomething))
        }
        #expect(MCPTool.allCases.filter(\.changesSomething) == [.buildEnvironment, .pause, .resume, .setScope])
    }

    @Test func statusAndDoctorSayWhatIsWrong() async throws {
        let server = server()
        #expect(try await call(server, .status).text.contains("Nothing is set up yet"))
        await serve(busy: true)
        let status = try await call(server, .status)
        #expect(status.text.contains("repositories vdk/app") && !status.failed)
        #expect(try await call(server, .listRunners).text.contains("homerun-a-1"))
        #expect(try await call(server, .listEnvironments).text.contains("homerun-default"))
        await agent.setReachable(false)
        let unreachable = try await call(server, .status)
        #expect(unreachable.failed && unreachable.text.contains("doctor"))
        let doctor = try await call(server, .doctor)
        #expect(!doctor.failed && doctor.text.contains("homerund is not running"))
    }

    @Test func logsAreScrubbedAndBounded() async throws {
        let server = server()
        #expect(try await call(server, .jobLog, ["runner": "homerun-a-1", "lines": 20]).text == "log homerun-a-1 20")
        #expect(try await call(server, .jobLog, ["lines": 5000]).failed)
        let token = "ghp_" + String(repeating: "x9Y8", count: 9)
        await agent.setLogText("cloning with \(token)")
        #expect(try await call(server, .jobLog).text == "cloning with <redacted>")
        await agent.setStatus(RunnerPoolStatus(problem: "GitHub refused \(token)"))
        #expect(!(try await call(server, .status)).text.contains(token))
    }

    @Test func checkWorkflowUsesThisMacsSetUp() async throws {
        let server = server()
        let yaml: JSONValue = "jobs:\n  test:\n    runs-on: [self-hosted, homerun-gpu]\n    services:\n      db: {}\n"
        #expect(try await call(server, .checkWorkflow, ["content": yaml]).text.contains("notChecked"))
        await serve()
        await agent.setRepositoryChoices([RepositoryChoice(fullName: "vdk/site", isPrivate: false)])
        let text = try await call(server, .checkWorkflow, ["content": yaml, "repository": "vdk/site"]).text
        for part in ["services:", "homerun-gpu", "no fallback", "repository is public"] { #expect(text.contains(part), "\(part)") }
        #expect(try await call(server, .checkWorkflow).failed)
    }

    @Test func pauseNeverStopsRunningJobsAndDoesNotKeepTheClientWaiting() async throws {
        await serve(busy: true)
        await agent.setStopDelay(.milliseconds(400))
        let server = server(patience: .milliseconds(20))
        #expect(try await call(server, .pause).text.contains("1 running job(s) finish first"))
        #expect(await agent.stops == [true])
        #expect(try await call(server, .resume).failed)
        #expect(try await call(server, .pause).text.contains("Already stopping"))
        for _ in 1...100 where try await call(server, .resume).failed { try await Task.sleep(for: .milliseconds(50)) }
        #expect(await agent.started >= 1)
        #expect(await agent.stops == [true])
    }

    @Test func onlyRepositoriesGitHubCallsPrivateAreAdded() async throws {
        let server = server()
        await serve(["vdk/app", "vdk/open"])
        // No GitHub access, or not listed: refused, like a public one.
        #expect(try await call(server, .setScope, ["add": ["vdk/new"]]).failed)
        await agent.setRepositoryChoices([RepositoryChoice(fullName: "vdk/new", isPrivate: true), RepositoryChoice(fullName: "vdk/site", isPrivate: false)])
        #expect(try await call(server, .setScope, ["add": ["vdk/site"]]).failed)
        #expect(try await call(server, .setScope, ["add": ["vdk/other"]]).failed)
        #expect(await agent.stored?.scope == .repositories(["vdk/app", "vdk/open"]))

        #expect(try await call(server, .setScope, ["add": ["vdk/new"], "remove": ["VDK/open"]]).text.contains("vdk/app, vdk/new"))
        #expect(await agent.stored?.scope == .repositories(["vdk/app", "vdk/new"]))
        #expect(await agent.stored?.publicRepositoryOverrides == [])
        #expect(try await call(server, .setScope, ["remove": ["vdk/app", "vdk/new"]]).failed)
        #expect(try await call(server, .setScope).failed)

        await agent.setStored(PoolConfiguration(scope: .organization(name: "o", runnerGroupID: 3), environments: [RunnerEnvironment(name: "default", rootfs: "/i")]))
        #expect(try await call(server, .setScope, ["add": ["o/a"]]).text.contains("runner group"))
    }

    @Test func buildEnvironmentAsksTheAgent() async throws {
        let server = server()
        #expect(try await call(server, .buildEnvironment, ["environment": "default"]).text.contains("build-default"))
        #expect(await agent.builds == ["default"])
        #expect(try await call(server, .buildEnvironment).failed)
    }
}
