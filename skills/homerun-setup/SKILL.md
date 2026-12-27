---
name: homerun-setup
description: Installs and sets up Homerun, which runs GitHub Actions jobs on an Apple silicon Mac in fresh VMs. Use when someone wants to install Homerun, turn a Mac into a self-hosted GitHub Actions runner, or choose which organisation or repositories a Homerun Mac serves.
license: Apache-2.0
compatibility: Needs a shell on the Mac itself (Apple silicon, macOS 26 or later) and internet access.
---

# Set up Homerun

You run the steps; the person approves the install, the login item and everything on GitHub. Two
rules hold throughout:

- **Never ask for a token, and never let one into the chat, a file or a command line.** The person
  types it into the Homerun app or into `homerun token set` in their own Terminal.
- **Private repositories only.** Do not look for a way around a refusal of a public repository: a
  pull request from anyone would run code on this Mac.

## 1. Check the Mac

```sh
uname -m; sw_vers -productVersion; sysctl -n hw.memsize; df -h ~
```

It needs `arm64`, macOS 26 or later, 16 GB of memory (one job at a time; more memory, more jobs) and
25 GB of free disk. macOS jobs need more: see the `homerun-environments` skill. Not met: say what is
missing and stop.

`command -v homerun || ls ~/.local/bin/homerun` shows whether it is installed already. If it is, run
`homerun doctor` and `homerun environments` and continue where it stopped.

## 2. Install

Tell the person this downloads Homerun to `~/Applications`, adds a `homerun` command in
`~/.local/bin`, and opens the app. Once they agree:

```sh
curl -fsSL https://homerun.novem.international/install | bash
```

An update runs the same command. It restarts the agent, which stops running jobs, so first check that
`homerun status` shows no busy runner. When `homerun` is not on the PATH, use `~/.local/bin/homerun`.

## 3. Choose app or command line

The app's first run does everything below without Terminal, and is the easier way for a Mac with a
screen. Offer it first, and carry on here for a headless Mac or a person who wants you to do it.

## 4. Choose GitHub access

- **Homerun service** (the default): the person signs in with GitHub, no token to keep. Jobs start at
  once, and a watchdog can send waiting jobs elsewhere when the Mac disappears. Follow the
  `homerun-service` skill.
- **Fine-grained token**: nothing between the Mac and GitHub, but the token expires and repositories
  are polled about every 20 seconds. Follow the `homerun-token` skill.

## 5. Choose what to serve

**`homerun setup` replaces everything that was set up, extra environments included.** Run it only when
`homerun environments` says nothing is set up yet. Later changes go through the app, or the MCP tool
`set_scope` for repositories.

An organisation, through a runner group that does *not* allow public repositories:

```sh
gh api orgs/ORG/actions/runner-groups --jq '.runner_groups[] | [.id, .name, .allows_public_repositories] | @tsv'
homerun setup --org ORG --runner-group ID
```

Picked repositories, for a personal account:

```sh
homerun setup --repo OWNER/ONE --repo OWNER/TWO
```

Options: `--swift 6.2.4` (repeat for more), `--routing-variable` or `--heartbeat` for a fallback while
the Mac is away (see the `homerun-workflows` skill). It registers a background agent; if macOS
asks, the person allows Homerun in System Settings, General, Login Items.

Then `homerun sign-in` or the token from step 4 if that is not done yet.

## 6. Wait for the image and prove it

Homerun downloads a Linux kernel and builds the default image, about ten minutes the first time.
`homerun environments` shows the build, `homerun logs build-default` its log. Then:

```sh
homerun start
homerun doctor    # every line ok, or a warning you can explain
homerun status
```

Finish with a real job: open a pull request with a small workflow that has
`runs-on: [self-hosted, homerun]` and runs `uname -a`, and watch it with `homerun status`. Say that
Homerun works only once that job is green. Next is usually the `homerun-workflows` skill.
