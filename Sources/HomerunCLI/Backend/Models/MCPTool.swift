import Foundation

/// The tools `homerun mcp` offers. Deliberately missing: anything that reads or sets a credential,
/// allows a public repository, or weakens isolation. Those stay in the app, behind a person.
enum MCPTool: String, CaseIterable, Sendable {
    case status
    case doctor
    case listRunners = "list_runners"
    case listJobs = "list_jobs"
    case jobLog = "job_log"
    case listEnvironments = "list_environments"
    case checkWorkflow = "check_workflow"
    case buildEnvironment = "build_environment"
    case pause
    case resume
    case setScope = "set_scope"

    var changesSomething: Bool {
        switch self {
        case .status, .doctor, .listRunners, .listJobs, .jobLog, .listEnvironments, .checkWorkflow: false
        case .buildEnvironment, .pause, .resume, .setScope: true
        }
    }

    var title: String {
        switch self {
        case .status: "Homerun status"
        case .doctor: "Check this Mac"
        case .listRunners: "List runners"
        case .listJobs: "List recent jobs"
        case .jobLog: "Read a log"
        case .listEnvironments: "List environments"
        case .checkWorkflow: "Check a workflow file"
        case .buildEnvironment: "Rebuild an environment's image"
        case .pause: "Stop taking jobs"
        case .resume: "Take jobs again"
        case .setScope: "Add or remove served repositories"
        }
    }

    var description: String {
        switch self {
        case .status:
            "What Homerun does on this Mac now: whether it serves, what it serves, problems and warnings, busy runners, memory, routing and running image builds. Start here."
        case .doctor:
            "Checks this Mac, the agent, images and GitHub access, each ok, warning or failure with the fix. Also works when the agent is not running."
        case .listRunners:
            "The runners on this Mac now, each with its state (starting, waiting, busy, stopping), environment and running job."
        case .listJobs:
            "Jobs this Mac finished since it started serving, newest first, at most 20, with result, repository, workflow and the run's URL on GitHub."
        case .jobLog:
            "The last lines of a log, with token-shaped strings removed: a runner's console (`runner` from list_runners or list_jobs), an image build (`build-<environment>`), or the agent's own log when `runner` is left out. A runner's console shows the runner connecting and its result, not the output of each step; that is on GitHub, at the job's run URL."
        case .listEnvironments:
            "The environments jobs can run in: label, OS, architecture, size, what is installed (Swift versions, packages), the image and its last build."
        case .checkWorkflow:
            "Checks a GitHub Actions workflow for Homerun: container: or services: (not supported), labels no runner on this Mac has, a public repository, a missing fallback. Pass the file's text. Changes nothing."
        case .buildEnvironment:
            "Builds an environment's image again from its recipe, in the background (about ten minutes for Linux, much longer for macOS). Jobs keep using the old image until it is ready. Follow it with list_environments and job_log."
        case .pause:
            "Takes no new jobs; running jobs finish. Jobs that ask for Homerun wait or go to their fallback. Lasts until resume, or until the agent restarts (a reboot, say)."
        case .resume:
            "Starts taking jobs again, with what is set up."
        case .setScope:
            "Adds or removes repositories this Mac serves. Only for a Mac that serves picked repositories, not an organisation. Only private repositories can be added; Homerun checks that with GitHub. If it serves, it restarts after running jobs finish."
        }
    }

    var inputSchema: JSONValue {
        switch self {
        case .status, .doctor, .listRunners, .listJobs, .listEnvironments, .pause, .resume:
            Self.schema([:])
        case .jobLog:
            Self.schema([
                "runner": ["type": "string", "description": "A runner's name, or build-<environment>. Leave out for the agent's log."],
                "lines": ["type": "integer", "minimum": 1, "maximum": .int(Self.maximumLogLines), "description": "How many lines from the end. Default 100."],
            ])
        case .checkWorkflow:
            Self.schema([
                "content": ["type": "string", "description": "The workflow file's text (YAML)."],
                "repository": ["type": "string", "description": "OWNER/NAME, to check that it is private."],
            ], required: ["content"])
        case .buildEnvironment:
            Self.schema(["environment": ["type": "string", "description": "Its name, from list_environments."]], required: ["environment"])
        case .setScope:
            Self.schema([
                "add": ["type": "array", "items": ["type": "string"], "description": "Private repositories to serve too, as OWNER/NAME."],
                "remove": ["type": "array", "items": ["type": "string"], "description": "Repositories to stop serving, as OWNER/NAME."],
            ])
        }
    }

    static let maximumLogLines = 1000

    /// The names of the arguments the tool takes.
    var arguments: Set<String> {
        if case let .object(properties)? = inputSchema["properties"] { Set(properties.keys) } else { [] }
    }

    /// As `tools/list` shows it. Clients ask the person before a tool that is not read-only.
    var definition: JSONValue {
        [
            "name": .string(rawValue),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": [
                "title": .string(title),
                "readOnlyHint": .bool(!changesSomething),
                "destructiveHint": .bool(self == .pause || self == .setScope),
                "idempotentHint": .bool(self != .buildEnvironment),
                "openWorldHint": .bool(self == .setScope || self == .checkWorkflow),
            ],
        ]
    }

    private static func schema(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "object", "properties": .object(properties), "additionalProperties": false]
        if !required.isEmpty { schema["required"] = .array(required.map(JSONValue.string)) }
        return .object(schema)
    }
}
