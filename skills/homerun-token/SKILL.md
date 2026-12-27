---
name: homerun-token
description: Connects a Homerun Mac to GitHub with a fine-grained personal access token, with the right permissions and without the token ever reaching the chat. Use when setting up Homerun without the Homerun service, or when its token expired, was revoked or lacks a permission.
license: Apache-2.0
---

# Connect Homerun with a token

**You never see the token.** Do not ask for it, do not offer to paste it, and do not write a command
that has it as an argument, in a variable or in a file. If the person pastes it into the chat anyway,
tell them to revoke it on GitHub and make a new one.

## 1. Give the person a prefilled link

Fill in `target_name` with the account that owns the repositories.

An organisation, served through a runner group:

```text
https://github.com/settings/personal-access-tokens/new?name=Homerun&description=Homerun+runners+on+my+Mac&target_name=ORG&expires_in=90&organization_self_hosted_runners=write&organization_actions_variables=write
```

Picked repositories of a personal account:

```text
https://github.com/settings/personal-access-tokens/new?name=Homerun&description=Homerun+runners+on+my+Mac&target_name=LOGIN&expires_in=90&administration=write&actions=read&actions_variables=write
```

| Permission | Why |
|---|---|
| Self-hosted runners, write (organisation) | Register runners in the runner group |
| Administration, write (picked repositories) | Register runners on a repository |
| Actions, read (picked repositories) | See which jobs wait |
| Variables, write | The heartbeat or routing variable; leave it out when neither is used |

The person chooses **Only select repositories** with just the ones the Mac serves, checks the
permissions, and generates the token. An organisation may have to approve it first; until then GitHub
answers 403 or 404.

## 2. The person gives it to Homerun

Either in the app, under GitHub, or in their own Terminal, where it is not shown while they paste it:

```sh
homerun token set
```

It goes to the Keychain. Do not run this command yourself.

## 3. Check it

```sh
homerun start
homerun doctor
```

"GitHub access" must be ok. A missing permission is named in `homerun status`: the person adds it to the
same token on GitHub, and nothing changes on the Mac.

The token expires. Homerun warns ahead of time in `homerun status`; then the person makes a new one the
same way. A Mac on a token cannot be watched by the service, so for a fallback use the heartbeat, not
the routing variable: see the `homerun-workflows` skill.
