# Contributing to Homerun

Thanks for helping. Homerun is open source (Apache-2.0) and published by Novem.

## Before you start

- **Bugs and ideas:** open an issue first for anything bigger than a small fix, so we can agree on
  the approach before you spend time on it.
- **Security problems:** do not open a public issue. Report them privately through
  [GitHub's private vulnerability reporting](../../security/advisories/new).

## How changes land

`main` is protected. Every change goes through a pull request that:

1. passes CI (`HomerunCore and CLI on Linux` and `Full package on macOS`), and
2. is approved by a maintainer.

Force-pushes to `main` and deleting it are blocked. Keep pull requests small and about one thing,
and say in the description what changed and how you tested it.

## Building and testing

You need an Apple silicon Mac on macOS 26 with Xcode for the full package. `HomerunCore` and
`HomerunCLI` also build and test on Linux.

```sh
swift build
swift test             # on Linux: HomerunCore and HomerunCLI; on a Mac: everything
Scripts/make-bundle.sh # the ad-hoc signed app bundle, as CI builds it
```

Changes to the VM or agent that CI cannot exercise are covered by
[Docs/ManualTests](Docs/ManualTests/README.md); mention in your pull request which ones you ran.

## Rules the code depends on

These are checked in review, so please read them before you change anything near them.

- **Credentials never leak.** Tokens, service sessions and JIT runner configs are `Redacted`. Never
  log or print them, write them to a file, or put them on a command line. The JIT config reaches
  `homerun-vm` over stdin only.
- **One job per VM**, never reused. Never touch a busy runner; if busy state cannot be read, assume
  it is busy.
- **Private repositories only** unless the user overrides one with a typed confirmation. Runner
  groups that allow public repositories are refused.
- **Every runner registration** goes through `LabelPolicy`.
- **Only `homerund`** registers runners or starts VMs; the CLI and the app ask it over XPC.
- **`HomerunCore` and `HomerunCLI` stay Foundation-only** (plus ArgumentParser) so their tests run on
  Linux.
- No Docker, no telemetry, no crash upload.
- The service API in [Docs/ServiceAPI.md](Docs/ServiceAPI.md) mirrors
  [homerun-service](https://github.com/NVMNovem/homerun-service); change both together.

## Code style

- Code lives in `Backend/` and `Frontend/` per module, in plural role folders (`Models/`,
  `Services/`, …), one file per primary type, named after it.
- Tests mirror the source tree in `<Module>Tests`.
- No `Manager` suffix on types.

## Licence

By contributing you agree that your contribution is licensed under the
[Apache License 2.0](LICENSE), as section 5 of that licence describes. There is no CLA.
