# Homerun service API (provisional)

What the Mac's `HomerunServiceClient` calls on an owner's self-hosted Homerun service
(NVMNovem/homerun-service, milestone M1.7). Provisional until that milestone; the client's tests pin
the Mac's side. Every request carries `Authorization: Bearer <session>` from GitHub's device flow.
The service checks that the signed-in user administers the org or repository, and never returns an
installation token.

A target is `{"owner": "NVMNovem"}` (organisation) or `{"owner": "vdk", "repository": "app"}`;
in a query: `owner=…&repository=…`.

| Call | Request | Answer |
|---|---|---|
| Mint a runner | `POST /v1/runners/jitconfig` `{target, name, labels, runner_group_id}` | 201 `{runner_id, encoded_jit_config}` |
| One runner | `GET /v1/runners/{id}?target` | 200 `{id, name, status, busy}`, 404 when gone |
| List runners | `GET /v1/runners?target` | 200 `{runners: [{id, name, status, busy}]}` |
| Remove a runner | `DELETE /v1/runners/{id}?target` | 204, or 404 when gone |
| Set a variable | `PUT /v1/variables/{name}` `{target, value}` | 204 |
| Repository facts | `GET /v1/repositories/{owner}/{repo}` | 200 `{full_name, visibility, fork_pull_request_workflows}` |
| Runner group | `GET /v1/orgs/{org}/runner-groups/{id}` | 200 `{id, name, allows_public_repositories}` |
| Queued jobs | `GET /v1/queued-jobs?target` | 200 `{jobs: [{id, run_id, labels}]}` (replaced by pushed events over WebSocket in M1.7) |

401: the session is invalid (sign in again). 403: the user is not an admin of the target.
