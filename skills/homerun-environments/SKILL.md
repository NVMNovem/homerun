---
name: homerun-environments
description: Creates and changes Homerun environments, the images GitHub Actions jobs run in on the Mac, with Swift versions, packages, setup scripts, VM size, X64 or macOS with Xcode. Use when a job on Homerun misses a tool or toolchain, needs another VM size, or needs macOS or Intel Linux.
license: Apache-2.0
compatibility: Needs a shell on the Mac that runs Homerun.
---

# Homerun environments

An environment is a recipe Homerun builds an image from, on the Mac itself. Every job starts in a fresh
VM from that image. There is one default, and extra ones that jobs pick by label (`homerun-NAME`).

`homerun environments` shows them all: label, recipe, size, last build.

## Change or add?

A tool most jobs need goes into the default environment. Add another only when jobs need something
that conflicts or a different size: each takes several GB, and in an organisation keeps its own idle
runner in memory.

```sh
homerun environments change default --swift 6.2.4 --swift 6.3 --package postgresql
homerun environments add server --swift 6.2.4 --package libpq-dev --memory-gb 6
homerun environments add intel --x64
```

- With `change`, what you give **replaces** what was there: name every toolchain and package to keep.
  Look at the current recipe first. What you leave out stays.
- `--default-swift` picks the toolchain on PATH, otherwise the newest. Swift 6.0 or later.
- `--script FILE` runs your own steps as root while the image is built, for tools apt does not have.
  Show the person the script first. **Never put a secret in it:** it stays in the image, and every job
  can read it.
- Docker, Podman and other container runtimes are refused. Install the tool itself.
- `--cpus` and `--memory-gb` set the VM's size. A 16 GB Mac has 10 GB for jobs, so an 8 GB VM means one
  job at a time.
- `--x64` runs Intel Linux through Rosetta, about 3 to 4 times slower. Only for what cannot run on ARM64.
  Jobs use `[self-hosted, homerun-x64]`; `[self-hosted, homerun]` never lands on it.

To remove an environment, the person uses the app.

## macOS

Needs macOS 27 on the Mac and 85 GB of free disk (110 GB with Xcode). The first build downloads macOS
(about 25 GB). Agree on this with the person before you start. For Xcode, the person downloads the
`.xip` from <https://developer.apple.com/download/all/>, which needs their Apple account.

```sh
homerun environments add-macos --xcode ~/Downloads/Xcode_26.2.xip --simulator iOS --brew swiftlint
```

Jobs use `[self-hosted, homerun-macos]`. A Mac runs at most two macOS VMs, builds included. When macOS
asks whether Homerun may find devices on the local network, the person allows it.

## Wait for the build

Builds run in the background and wait for running jobs to leave room; meanwhile jobs use the old image.
Look every minute or so, not in a tight loop:

```sh
homerun environments           # "build: building", then "succeeded" or "failed, why"
homerun logs build-NAME -n 60
```

A failed build changes nothing for jobs: fix the recipe and `change` it, or run
`homerun environments build NAME` to try the same recipe again after a network error. A new image
starts with an empty build cache, so the first job after it is slower.
