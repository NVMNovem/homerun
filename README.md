# Homerun

[![CI](https://github.com/NVMNovem/homerun/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/NVMNovem/homerun/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138.svg?logo=swift&logoColor=white)
![macOS 26 on Apple silicon](https://img.shields.io/badge/macOS-26%20%C2%B7%20Apple%20silicon-000000.svg?logo=apple)

Self-hosted GitHub Actions runners on your Apple silicon Mac. Every job gets a fresh Linux VM
(Apple's [Containerization](https://github.com/apple/containerization) package, in process) or macOS VM
(Virtualization.framework), which is thrown away after the job. No Docker. GitHub access comes from the Homerun GitHub App through
Novem's shared Homerun service (`homerun sign-in`), your own
[self-hosted service](https://github.com/NVMNovem/homerun-service), or a fine-grained token on the Mac.

**Status: Phase 2 in progress (the Mac app).** Not released.
Requires an Apple silicon Mac on macOS 26; macOS jobs need macOS 27.

## How it works

- **Homerun.app** has a window (Overview, Jobs, Environments, GitHub, Settings) and a menu bar
  extra. Its Dock icon shows only while the window is open. The first run sets everything up
  without Terminal. Closing the window or quitting the app leaves the agent serving.
- **homerund**, a per-user launch agent, is the only process that registers runners or starts VMs.
  The app and the CLI talk to it over XPC.
- **homerun-vm** runs one job's VM per process, so a crashing VM only takes down its own job. The
  JIT runner config reaches it over stdin and the VM's process environment: never a command line,
  never a file.
- **Organisations** keep one warm runner per environment in a runner group limited to private
  repositories. **Personal accounts** pick repositories; Homerun polls them for queued jobs (about
  every 20 s) and starts a runner per matching job.
- A **memory budget** (installed memory minus the larger of 6 GB and 25 %) decides how many jobs run
  at once. A 16 GB Mac runs one 8 GB job at a time.
- **Power and heat.** The agent keeps the Mac from idle-sleeping while it serves. On battery, before
  sleep (a closed lid) and when macOS reports serious heat it pauses: idle runners are removed,
  running jobs finish, and the routing variable and heartbeat say the Mac is away. It takes jobs
  again on its own when that passes. To take jobs on battery too, down to 20 % charge, turn that on in
  Settings, Power, or with `homerun battery on`.
- **Public repositories are refused** by default, and a runner group that allows them stops serving.

- **X64 (amd64) environments** are opt-in: add one in Environments with architecture X64. Its
  image holds the x64 runner and x86-64 toolchains, and its VMs run them through Rosetta, about 3 to
  4 times slower. Its runners carry `X64` and `homerun-x64` instead of `ARM64` and `homerun`;
  it is never the default.
- **macOS environments** are opt-in: add one in Environments, or with `homerun environments add-macos`.
  Every job runs in a clone of its image, at most two at once per Mac (macOS allows no more). The first
  build downloads macOS from Apple (about 25 GB) and installs it by itself; add Xcode by choosing the
  `.xip` you downloaded from Apple, plus simulators, Homebrew packages and your own script. Building
  needs macOS 27, 85 GB of free disk (110 GB with Xcode), and once your permission to use the local
  network, which is how Homerun reaches the new VM. There is no build cache on macOS yet.
- **No Docker in jobs.** `container:`, `services:` and Docker actions fail at once with a message
  that says why (the VM's `docker` is a stub). Put the tools a job needs in an environment's packages
  or script instead, and start a database from a step (`sudo service postgresql start`).
  `homerun check-workflow .github/workflows/*.yml` finds such jobs before you push, and labels no
  runner of this Mac has. Container
  runtimes (`docker.io`, `podman`, …) are refused as packages.

Linux runners carry `self-hosted, Linux, ARM64, homerun, homerun-<environment>`. macOS runners carry
`homerun-macos` and X64 runners `homerun-x64` instead of `homerun`, so a job that asks for
`[self-hosted, homerun]` always gets ARM64 Linux:

```yaml
jobs:
  build:
    runs-on: [self-hosted, homerun]
```

### When the Mac is away

A job that asks for Homerun waits while the Mac sleeps or is off. Two ways to send it to a
GitHub-hosted runner instead (the GitHub screen shows both snippets, and so does `homerun route`):

- **The heartbeat** (`homerun setup --heartbeat`). While it serves, the agent writes
  `HOMERUN_HEARTBEAT` every minute (`{"at":…,"os":["linux"],"v":1}`), and writes a stopped one when
  it stops. The [`NVMNovem/homerun-route`](https://github.com/NVMNovem/homerun-route) action reads
  it in a small job on GitHub-hosted (about one billed minute per run) and answers Homerun's labels
  while the heartbeat is under three minutes old, else `ubuntu-24.04` (`macos-15` for macOS jobs).
  It needs nothing but the token, so it is the fallback for the token path.

  ```yaml
  jobs:
    route:
      runs-on: ubuntu-latest
      outputs:
        runs-on: ${{ steps.route.outputs.runs-on }}
      steps:
        - id: route
          uses: NVMNovem/homerun-route@1
          with:
            heartbeat: ${{ vars.HOMERUN_HEARTBEAT }}
    build:
      needs: route
      runs-on: ${{ fromJSON(needs.route.outputs.runs-on) }}
  ```

- **The routing variable** (`homerun setup --routing-variable`): `runs-on: ${{ vars.HOMERUN_RUNNER
  || 'ubuntu-24.04' }}`. No extra job. The agent sets it once a runner listens and resets it when
  it stops; with the Homerun service, its watchdog also resets it when the Mac goes silent with jobs
  waiting. With only a token nothing resets it after a crash or a lost network, so use the
  heartbeat there.

### Build cache

Each Linux environment has a build cache: one sparse ext4 disk on the Mac (40 GB limit by default).
Every job gets its own APFS clone of it as the runner's work folder
(`/home/runner/actions-runner/_work`, also in `$HOMERUN_CACHE`), so the checkout, `_actions`,
dependencies and `.build` are still there from the last job. When the job ends normally its clone
becomes the new cache; after a crash, a timeout or a stop it is thrown away. Folders of
repositories unused for 14 days are removed, and the oldest go while the disk is over 80 % full.

`actions/checkout` deletes ignored files, so keep `.build` next to the checkout:

```yaml
- run: swift build --scratch-path ../.build
- run: swift test --scratch-path ../.build
```

In Environments you see each cache's size, clear it, change its limit, and choose whether every
job updates it or only pushes to the default branch (others still read it). A rebuilt image starts
with an empty cache. In Settings you can move the caches to a folder on another APFS volume, such
as an external disk; while that volume is not connected, jobs run without a cache.

The "only pushes to the default branch" choice is decided inside the VM by a job-completed hook. A
job runs with `sudo`, so a job that sets out to can still fake that decision: it keeps ordinary pull
requests from changing the cache, it is not a security boundary.

## Try it

```sh
curl -fsSL https://homerun.novem.international/install | bash
homerun sign-in          # Novem's shared service; install the Homerun App on your org or repos first
homerun setup --org YourOrg --runner-group 3      # builds the default image in the background
homerun status
```

The installer puts Homerun.app in `~/Applications` and a `homerun` command in `~/.local/bin`, then
opens the app, which walks you through the rest; run it again to update. The CLI lines above are for
a headless Mac. Every push to `main` that passes CI is released as the next version (0.0.1, 0.0.2,
…; raise `VERSION` to start a new minor), as a pre-release until 1.0.0, ad-hoc signed and not
notarized yet. `homerun --version` and Settings, About show which version, build and commit you have.
`homerun token set` (a fine-grained token, read without echo) works instead of `sign-in`.

Homerun downloads the Linux kernel (Kata Containers' guest kernel, checksummed) and builds each
environment's image on the Mac: stock Ubuntu 24.04, the GitHub runner and the Swift toolchains you
pick, plus your own packages and script, in a build VM. New jobs switch to a new image when it is
ready; running jobs finish on the old one. On a headless Mac, `homerun environments add`, `change` and
`build` do what the app's Environments screen does. Once a day the agent checks for a newer GitHub runner and rebuilds the
environments that follow the latest one; Environments says when a newer Swift patch release is out.
Images nothing uses any more are deleted. Jobs do not start while less than 10 GB of disk is free
(Linux builds need 25 GB); the app says why. To build from source instead:
`Scripts/make-bundle.sh`, then use `.build/Homerun.app/Contents/MacOS/homerun`.

## Set it up with an AI agent

Homerun ships skills that teach an agent to install it, connect GitHub, move workflows and find out
why a job waits, and an MCP server (`homerun mcp`) to read and steer the Homerun on this Mac. In
Claude Code, in Terminal:

```bash
claude plugin marketplace add NVMNovem/homerun
claude plugin install homerun@homerun
```

Other clients, the list of tools and what they can never do are in [Docs/MCP.md](Docs/MCP.md). The
skills are in [`skills/`](skills) and work in any agent that reads `SKILL.md`. No skill or tool asks
for or sees a credential, and workflow changes always arrive as a pull request.

## Layout

| Module | Builds on | What |
|---|---|---|
| `HomerunCore` | macOS, Linux | Pool and scheduling, GitHub client (token and service), labels, safety gates, memory budget, agent logic, helper process host, the app's status summary and first-run steps |
| `HomerunCLI` | macOS, Linux | `homerun` commands over an `AgentConnection` seam |
| `HomerunMac` | macOS | Containerization and macOS VMs, Keychain, XPC, SMAppService, system facts |
| `HomerunApp` | macOS | The app: window, menu bar extra and first run (SwiftUI) |
| `homerund`, `homerun-vm`, `homerun` | macOS | The agent, the VM helper, the CLI |
| `homerun-guest` | macOS | Runs inside macOS VMs: takes the job from `homerun-vm` over vsock |

```sh
swift test   # on Linux: HomerunCore and HomerunCLI; on a Mac: everything
```

## Licence

Apache-2.0. See [LICENSE](LICENSE).
