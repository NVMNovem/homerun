# Homerun service API

The Mac talks to a Homerun service through `HomerunServiceClient` (runners) and `ServiceDeviceFlow`
(sign-in). The contract lives with the service: [`Docs/API.md` in
NVMNovem/homerun-service](https://github.com/NVMNovem/homerun-service/blob/main/Docs/API.md). Change
both repositories together.

By default the Mac uses Novem's shared service at `https://homerun.novem.international` with the
public Homerun GitHub App. `homerun sign-in --service <address>` points it at a self-hosted one.

What the Mac relies on:

- **Sign-in** is GitHub's device flow through the service (`/v1/device/start`, `/v1/device/poll`).
  The agent keeps the device code and the session; the CLI and the app only see the user code.
  `homerun sign-out` calls `DELETE /v1/session`.
- **Minting** sends `allow_public_repository: true` only for a repository the person allowed with a
  typed confirmation (`publicRepositoryOverrides`). The service refuses public repositories
  otherwise, even if the Mac's own gate were bypassed.
- A session must not cross the network in the clear: the address is https, or http on localhost.
- **Setup pickers** use `/v1/accounts`, `/v1/orgs/{org}/runner-groups` and
  `/v1/accounts/{owner}/repositories`. A service without them (older, or self-hosted and not
  updated) makes setup fall back to typing the organisation, group id or repositories.
