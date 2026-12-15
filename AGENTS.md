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
- **Every registration** goes through `LabelPolicy` (self-hosted, OS, arch, homerun).
- **Only homerund** registers runners or starts VMs; the CLI and app ask it over XPC.
- **Cleanup runs detached** from the cancelled task, or its network calls fail and runners leak.
- **HomerunCore and HomerunCLI stay Foundation-only** (plus ArgumentParser), so their tests run on Linux.
- **Runners run only in Apple's Containerization** (Linux VMs) or Virtualization.framework (macOS
  VMs). Never Docker, Podman, Colima or any other container runtime for runners or jobs; job
  `container:` and `services:` stay unsupported. (homerun-service's Dockerfile only hosts the
  service and is a separate matter.)
- **No `Manager` suffix** on core types. No crash upload.
- Containerization is pinned exactly (its API is only stable within a minor version).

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
