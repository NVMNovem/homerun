# Homerun for AI agents

`homerun mcp` is a local [MCP](https://modelcontextprotocol.io) server. The AI client starts it on the
Mac that runs Homerun and talks to it over stdin and stdout. It asks the Homerun agent over the same
XPC connection as the app and the command line, so it opens no port and adds no privilege.

## Connect a client

Install Homerun first. These use `~/.local/bin/homerun`, which the installer makes (or Settings,
Command line, in the app). Apps do not read your shell's PATH, so give them the full path.

**Claude Code**, with the skills (recommended). In Terminal:

```bash
claude plugin marketplace add NVMNovem/homerun
claude plugin install homerun@homerun
```

Then start a new session. The Claude Mac app's local Code sessions use the same plugins, so this
covers them too; typing `/plugin install …` in the app itself only opens its settings. Cloud sessions
cannot reach Homerun on your Mac.

Only the server: `claude mcp add --scope user homerun -- ~/.local/bin/homerun mcp`

**Claude Desktop:** Settings, Developer, Edit Config, then restart it. **Cursor:** `~/.cursor/mcp.json`.
Both take:

```json
{
  "mcpServers": {
    "homerun": { "command": "/Users/YOU/.local/bin/homerun", "args": ["mcp"] }
  }
}
```

**Codex:** `codex mcp add homerun -- ~/.local/bin/homerun mcp`

**Any other client:** a stdio server with the command `/Users/YOU/.local/bin/homerun` and the argument
`mcp`. It speaks MCP 2026-07-28 and the older revisions from 2024-11-05 to 2025-11-25.

After an update of Homerun, restart the client: it keeps running the server it started.

## Tools

| Reads | |
|---|---|
| `status` | Serving or not, what it serves, problems, memory, routing, running builds |
| `doctor` | The checks of `homerun doctor` |
| `list_runners` | Runners now, with their job |
| `list_jobs` | The last 20 jobs, with result and link |
| `job_log` | The end of a runner's console, an image build's log or the agent's log, scrubbed |
| `list_environments` | Labels, toolchains, packages, size and last build |
| `check_workflow` | Checks a workflow's text: Docker, labels, public repository, fallback |

| Changes something | |
|---|---|
| `build_environment` | Builds an image again |
| `pause` | Takes no new jobs; running jobs finish |
| `resume` | Takes jobs again |
| `set_scope` | Adds or removes served repositories; only private ones can be added |

The second group is marked as not read-only, so that clients ask you before each call. That is up to
the client: leave its confirmation on.

## What an agent can never do here

- Read or set a credential. Tokens and sign-ins go through the app, or your own terminal.
- Serve a public repository, or allow one.
- Stop a running job.
- Change an environment's recipe. The skills do that with `homerun environments`, in your shell.

Everything the server answers is scrubbed of token-shaped strings. That is a safety net, not a
guarantee: a job can print a secret in a shape nobody knows. Job names, branches and logs are written
by whoever can push to a repository, so the server tells the agent to treat them as data.
