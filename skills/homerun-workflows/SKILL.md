---
name: homerun-workflows
description: Moves GitHub Actions workflows to Homerun runners through a pull request, with the right runs-on labels, a fallback to GitHub-hosted runners while the Mac is away, and answers for container and services jobs. Use when changing runs-on for Homerun, when a job waits for a runner, or to check a workflow file for Homerun.
license: Apache-2.0
---

# Move workflows to Homerun

Workflow changes always go through a pull request that the person reviews. Never push them to the
default branch.

## 1. Look first

- The repository must be private. Homerun refuses a public one; leave its workflows alone.
- Read every file in `.github/workflows`. List the jobs with their `runs-on`, OS, toolchain,
  `container:` and `services:`.
- Ask Homerun what it has: `homerun environments`, or the MCP tool `list_environments`. In an
  organisation, the repository must also be allowed in the runner group.

Leave on GitHub-hosted: release and deploy jobs that must run while the Mac is off, Windows jobs, and
jobs that need Docker (step 3). Moving one job of a workflow is fine.

## 2. Choose runs-on

| Job | `runs-on` |
|---|---|
| Linux, default environment | `[self-hosted, homerun]` |
| Linux, a certain environment | `[self-hosted, homerun-NAME]` |
| Intel Linux (an X64 environment) | `[self-hosted, X64, homerun-NAME]` |
| macOS | `[self-hosted, homerun-macos]` |

With only these labels a job waits while the Mac sleeps or is off, and GitHub fails it after 24 hours.
So prefer a fallback. `homerun route` prints both, filled in for this Mac (`--os macos` for macOS):

- **Routing variable**, with the Homerun service. No extra job:
  `runs-on: ${{ vars.HOMERUN_RUNNER || 'ubuntu-24.04' }}`. Always picks a Linux runner.
- **Heartbeat and route job**, with a token, or for macOS. A small job on GitHub-hosted (about one
  billed minute per run) uses `NVMNovem/homerun-route@1` and hands `runs-on` to the real jobs. Its
  `labels` input picks another environment, as a JSON list.

Both are off until someone turns them on in the app, under GitHub. A job must also pass on the
runner it falls back to, which has other tools: Homerun's Linux is ARM64, `ubuntu-24.04` is X64.

## 3. Fix what differs

- **`container:`, `services:` and Docker actions do not work**, and will not: Homerun's VMs have no
  Docker. Put the tools in an environment (`homerun-environments` skill) and start a database in a step,
  such as `sudo service postgresql start`; or keep the job on GitHub-hosted. Never install Docker or
  another container runtime.
- **Swift** is installed already. Drop setup steps such as `swift-actions/setup-swift`. For a
  toolchain other than the default: `- run: echo /opt/swift/6.3/usr/bin >> "$GITHUB_PATH"`.
- **ARM64:** downloads of `x86_64` or `amd64` tools need their `arm64` version.
- **Build cache:** `actions/checkout` removes ignored files, so keep build output next to the
  checkout: `swift build --scratch-path ../.build`. Then `actions/cache` for it can go. On a job that
  can fall back to GitHub-hosted, keep `actions/cache`.
- Homerun's Linux is Ubuntu 24.04 with few extras. Add missing packages to the environment, not with
  `apt-get` in every job.

## 4. Check, then open the pull request

```sh
homerun check-workflow --repo OWNER/NAME .github/workflows/*.yml
```

Or the MCP tool `check_workflow` with the file's text. Fix every `error` and explain every `warning`.
Off the Mac neither exists; then go through this page by hand.

In the pull request, say per job where it runs now and where it falls back to. After it runs, look at
`homerun status` and the run on GitHub, and tell the person which jobs really ran on the Mac.
