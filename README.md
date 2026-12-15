# Homerun

[![CI](https://github.com/NVMNovem/homerun/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/NVMNovem/homerun/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138.svg?logo=swift&logoColor=white)
![macOS 26 on Apple silicon](https://img.shields.io/badge/macOS-26%20%C2%B7%20Apple%20silicon-000000.svg?logo=apple)

Self-hosted GitHub Actions runners on your Apple silicon Mac. Every job gets a fresh Linux VM
(Apple's [Containerization](https://github.com/apple/containerization) package, in process), which is
thrown away after the job. No Docker. GitHub access comes from the Homerun GitHub App through
Novem's shared Homerun service (`homerun sign-in`), your own
[self-hosted service](https://github.com/NVMNovem/homerun-service), or a fine-grained token on the Mac.

**Status: Phase 1 (core, agent and CLI; Linux jobs).** No app yet; that is Phase 2. Not released.
Requires an Apple silicon Mac on macOS 26.

## How it works

- **homerund**, a per-user launch agent, is the only process that registers runners or starts VMs.
  The CLI (and later the app) talks to it over XPC.
- **homerun-vm** runs one job's VM per process, so a crashing VM only takes down its own job. The
  JIT runner config reaches it over stdin and the VM's process environment: never a command line,
  never a file.
- **Organisations** keep one warm runner per environment in a runner group limited to private
  repositories. **Personal accounts** pick repositories; Homerun polls them for queued jobs (about
  every 20 s) and starts a runner per matching job.
- A **memory budget** (installed memory minus the larger of 6 GB and 25 %) decides how many jobs run
  at once. A 16 GB Mac runs one 8 GB job at a time.
- **Public repositories are refused** by default, and a runner group that allows them stops serving.

Runners carry `self-hosted, Linux, ARM64, homerun, homerun-<environment>`:

```yaml
jobs:
  build:
    runs-on: [self-hosted, homerun]
```

## Try it (Phase 1)

```sh
Scripts/make-bundle.sh
alias homerun=.build/Homerun.app/Contents/MacOS/homerun
homerun setup --repo you/private-repo --image ~/path/to/golden.ext4
homerun sign-in          # Novem's shared service; install the Homerun App on the repo first
# or: homerun token set  # a fine-grained token instead (read without echo, kept in the Keychain)
homerun start
homerun status
```

The kernel and the runner image are not built by Homerun yet; see
[Docs/ManualTests/README.md](Docs/ManualTests/README.md).

## Layout

| Module | Builds on | What |
|---|---|---|
| `HomerunCore` | macOS, Linux | Pool and scheduling, GitHub client (token and service), labels, safety gates, memory budget, agent logic, helper process host |
| `HomerunCLI` | macOS, Linux | `homerun` commands over an `AgentConnection` seam |
| `HomerunMac` | macOS | Containerization VM, Keychain, XPC, SMAppService, system facts |
| `homerund`, `homerun-vm`, `homerun` | macOS | The agent, the VM helper, the CLI |

```sh
swift test   # on Linux: HomerunCore and HomerunCLI; on a Mac: everything
```

## Licence

Apache-2.0. See [LICENSE](LICENSE).
