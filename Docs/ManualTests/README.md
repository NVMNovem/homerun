# Manual tests

One file per milestone, run on a 16 GB Apple silicon Mac on macOS 26, and recorded at the bottom of
the file with date, machine and result. Unit tests cover the logic on Linux; these cover what only a
real Mac and a real GitHub can show.

## Phase 1 set-up (once)

1. Build the bundle: `Scripts/make-bundle.sh` (ad-hoc) or with
   `HOMERUN_SIGN="Apple Development: …"` to get the XPC Team ID check.
2. Kernel and image: the agent downloads the kernel and builds the default image itself (the app's
   first run, or `homerun setup` without `--image`). To reuse the spikes' S8 image instead, pass
   `--image ~/Library/Application\ Support/s1/golden/runner-arm64.ext4`.
3. Use the CLI from inside the bundle so launchd finds the agent:
   `alias homerun=.build/Homerun.app/Contents/MacOS/homerun`.

Never paste a token on a command line: `homerun token set` reads it without echo.
