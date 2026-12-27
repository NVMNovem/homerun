---
name: homerun-service
description: Connects a Homerun Mac to GitHub through the Homerun service, Novem's shared one or a self-hosted one, with the Homerun GitHub App. Use when signing in with homerun sign-in, installing the Homerun GitHub App, or deploying your own homerun-service.
license: Apache-2.0
---

# Connect Homerun through the service

The service holds a GitHub App and gives a signed-in Mac one-job runner configurations, never a token.
Novem runs a shared one, which is the default. Host your own only when the person wants their own App
and server.

## The shared service

1. The person installs the App on the organisation or repositories the Mac will serve:
   <https://github.com/apps/homerun-runners/installations/new>. For an organisation this takes an
   owner; suggest "Only select repositories".
2. Run `homerun sign-in`. It prints a code and opens <https://github.com/login/device>; give the person
   the code and wait. The command ends once they approve, so run it in the background or with a long
   timeout. The code is good for about 15 minutes. It must come from this command: never have someone
   enter a code from anywhere else.
3. `homerun doctor` now says "signed in to homerun.novem.international as LOGIN". The person who
   signs in must administer the organisation or repositories.

Then continue with the `homerun-setup` skill, step 5.

## Your own service

Needs a host with a public HTTPS address and a small persistent volume. Follow the guide for the host
the person picks, in [NVMNovem/homerun-service](https://github.com/NVMNovem/homerun-service):
`Docs/Deploy-Railway.md`, `Docs/Deploy-Fly.md` or `Docs/Deploy-Docker.md`. In short:

1. Deploy it with `HOMERUN_PUBLIC_URL` (its HTTPS address) and a volume at `HOMERUN_DATA_DIR`
   (default `/data`).
2. The person opens `https://ADDRESS/setup?code=CODE`. The setup code is in the service's log at the
   start; it lets anyone who has it create the App, so point the person to the log instead of
   repeating the code in the chat.
3. The person names the App and clicks **Create GitHub App** on github.com. GitHub needs a person for
   this. The App's key and secrets go straight to the service; never ask to see them.
4. The person ticks **Enable Device Flow** in the App's settings, and installs the App.
5. On the Mac: `homerun sign-in --service https://ADDRESS`.

Read `Docs/Security.md` there before deploying, and `Docs/Upgrading.md` before an update.

## When it does not work

- Refused although signed in: sign in as someone who administers the organisation or repository.
- The organisation does not show up: the App is not installed there, or its request waits for an
  owner's approval.
- A runner group is refused: it allows public repositories. The person unticks that on GitHub.
