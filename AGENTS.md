# AGENTS.md — homerun

Homerun: self-hosted GitHub Actions runners on Apple silicon Macs, one fresh VM per job. Open source
(Apache-2.0), published by Novem. Follow the `novem-architecture` skill (NVMNovem/skills): Backend/
and Frontend/ per module, plural role folders, files named after their primary type, tests mirroring
the source tree as `<Module>Tests`.

## Rules that are load-bearing

- **Credentials never leak.** The token, service session and JIT config are `Redacted`; never log,
  print, commit them or put them on a command line or in a file. The JIT config reaches `homerun-vm`
  over stdin only.
- **One job per VM**, never reused. Never touch a busy runner; if busy state cannot be read, assume busy.
- **Private repositories only** unless the person overrides one with a typed confirmation. Runner
  groups that allow public repositories are refused.
- **Every registration** goes through `LabelPolicy` (self-hosted, OS, arch, and homerun; macOS runners carry
  homerun-macos and X64 runners homerun-x64 instead of homerun, or GitHub would give them jobs meant
  for ARM64 Linux).
- **At most two macOS VMs** at once, idle runners and image builds included (`MacVirtualMachineLimit`).
- **Only homerund** registers runners or starts VMs; the CLI and app ask it over XPC.
- **Cleanup runs detached** from the cancelled task, or its network calls fail and runners leak.
- **HomerunCore and HomerunCLI stay Foundation-only** (plus ArgumentParser), so their tests run on Linux.
- **Runners run only in Apple's Containerization** (Linux VMs) or Virtualization.framework (macOS
  VMs). Never Docker, Podman, Colima or any other container runtime for runners or jobs; job
  `container:` and `services:` stay unsupported. (homerun-service's Dockerfile only hosts the
  service and is a separate matter.)
- **AI agents get no credentials.** `homerun mcp` (`MCPTool`) has no tool that reads or sets a
  credential, allows a public repository or weakens isolation, and everything it answers goes through
  `SecretScrubber`. The skills in `skills/` never ask for a token and change workflows only through a
  pull request. When a command changes, change the skills with it (`SkillsTests` parses their commands).
- **No `Manager` suffix** on core types. No crash upload.
- Containerization is pinned exactly (its API is only stable within a minor version).
- **Web pages are built with [swift-web-ui](https://github.com/NVMNovem/swift-web-ui).** Any
  website or web page for Homerun (landing, docs or setup pages, including those served by
  homerun-service at homerun.novem.international) is written as SwiftWebUI `View`s, rendered with
  `SwiftWebUIStatic` (or `SwiftWebUIRuntime` for pages that run in the browser). No hand-written
  HTML, other templating, or JavaScript/CSS frameworks; if SwiftWebUI lacks something, add it to
  swift-web-ui rather than working around it. The Mac app's UI stays SwiftUI.

## Branches and pull requests

### Branch naming
Name every branch you create `<type>/<short-description>`, in lowercase kebab-case, max ~50 characters.
Pick the type that best describes the main change:

| Type          | Use for                                                    |
|---------------|------------------------------------------------------------|
| `feat`        | A new feature or user-facing capability                    |
| `fix`         | A bug fix                                                  |
| `improvement` | Enhancing existing behaviour, performance or UX (not a bug) |
| `refactor`    | Code restructuring with no behaviour change                |
| `docs`        | Documentation only                                         |
| `tests`       | Adding or updating tests only                              |
| `chore`       | Build, CI, dependencies, config, tooling                   |

Examples: `feat/order-pickup-times`, `fix/basket-total-rounding`, `docs/api-setup`.

- If a change spans several types, use the type of the most significant change.
- If the session started on an automatically named branch (e.g. `claude/...`) and nothing has been pushed yet, rename it with `git branch -m <type>/<short-description>` before the first push.
- Never rename a branch that has already been pushed or has an open PR.

### Pull request titles
Use the same type as the branch, in conventional-commit style:
`<type>: <short summary in imperative mood>`, e.g. `fix: correct basket total rounding`.

## Versions and releases

- Every push to `main` that passes CI is released by the "Publish release" job as the next plain
  semver version: `0.0.1`, `0.0.2`, … Tags have no `v` prefix and no suffix (`-preview`, `-beta`).
- `VERSION` holds the **lowest** version the next release may get. `Scripts/next-version.sh` bumps
  the patch of the newest release, or takes `VERSION` when that is higher. To start a new minor or
  major (`0.1.0`, `1.0.0`), change `VERSION` in a PR; never edit it just to bump a patch.
- `0.x` releases are GitHub pre-releases; from `1.0.0` on a release is marked Latest. The installer
  takes the newest release either way.
- The bundle's Info.plist carries the version, CI's build number, the commit and the build date
  (`Scripts/make-bundle.sh`); `BuildInfo` shows them in `homerun --version` and Settings, About.
