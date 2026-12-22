# GitHub API Proxy

A lightweight HTTP proxy that exposes a subset of endpoints from the GitHub REST API. Runs locally and injects your PAT for authentication, so agents never hold the token.

## Quick start

1. Put a personal access token in `./secrets/github-personal-access-token.txt` (gitignored).
2. `./scripts/build-docker.sh && ./scripts/run-docker.sh` — the scripts read that file and export it as `GITHUB_PERSONAL_ACCESS_TOKEN`.

```bash
curl -s http://localhost:8086/user                            # 200
curl -s http://localhost:8086/repos/octocat/Hello-World/branches   # 404 — not whitelisted
```

Host face `http://localhost:8086`; a container dials `http://gh-proxy:8086` on the shared `pia-network` (`pia init` creates it; `run-docker.sh` only asserts it). The compose `container_name` **is** the address — renaming it breaks every caller that resolves the name. To rotate the token: rewrite the file, then `./scripts/stop-docker.sh && ./scripts/run-docker.sh`.

## Endpoints

| Method | Path | Description |
|--------|------|-------------|
| GET | `/repos/{owner}/{repo}/pulls` | List PRs |
| POST | `/repos/{owner}/{repo}/pulls` | Create PR |
| GET | `/repos/{owner}/{repo}/pulls/{number}` | Get PR |
| PATCH | `/repos/{owner}/{repo}/pulls/{number}` | Update PR |
| DELETE | `/repos/{owner}/{repo}/pulls/{number}` | ⚠️ No such GitHub endpoint — close a PR via `PATCH state: closed` |
| GET | `/repos/{owner}/{repo}/pulls/{number}/comments` | List review comments |
| POST | `/repos/{owner}/{repo}/pulls/{number}/comments` | Create review comment |
| GET | `/repos/{owner}/{repo}/pulls/comments/{id}` | Get review comment |
| PATCH | `/repos/{owner}/{repo}/pulls/comments/{id}` | Update review comment |
| POST | `/repos/{owner}/{repo}/pulls/{number}/comments/{id}/replies` | Reply to a review comment (POST only — there is no GET `/replies`) |
| GET | `/repos/{owner}/{repo}/pulls/comments` | List repository-wide review comments |
| GET | `/repos/{owner}/{repo}/pulls/comments/{id}/reactions` | List reactions for a review comment |
| POST | `/repos/{owner}/{repo}/pulls/comments/{id}/reactions` | Create a review comment reaction |
| DELETE | `/repos/{owner}/{repo}/pulls/comments/{id}/reactions/{reaction_id}` | Delete a review comment reaction |
| GET | `/repos/{owner}/{repo}/pulls/{number}/reviews` | List reviews |
| POST | `/repos/{owner}/{repo}/pulls/{number}/reviews` | Create review |
| GET | `/repos/{owner}/{repo}/pulls/{number}/reviews/{id}` | Get review |
| PUT | `/repos/{owner}/{repo}/pulls/{number}/reviews/{id}` | Update review |
| DELETE | `/repos/{owner}/{repo}/pulls/{number}/reviews/{id}` | Delete pending review |
| PUT | `/repos/{owner}/{repo}/pulls/{number}/reviews/{id}/dismissals` | Dismiss review |
| POST | `/repos/{owner}/{repo}/pulls/{number}/reviews/{id}/events` | Submit review |
| GET | `/repos/{owner}/{repo}/pulls/{number}/reviews/{id}/comments` | List comments for a review |
| PUT | `/repos/{owner}/{repo}/pulls/{number}/merge` | Merge PR |
| GET | `/repos/{owner}/{repo}/pulls/{number}/commits` | List PR commits |
| GET | `/repos/{owner}/{repo}/pulls/{number}/files` | List PR changed files |
| GET | `/repos/{owner}/{repo}/commits/{sha}/pulls` | List PRs with commit |
| PUT | `/repos/{owner}/{repo}/pulls/{number}/update-branch` | Update PR branch |
| GET | `/repos/{owner}/{repo}/pulls/{number}/requested-reviewers` | List requested reviewers |
| POST | `/repos/{owner}/{repo}/pulls/{number}/requested-reviewers` | Request reviewers |
| DELETE | `/repos/{owner}/{repo}/pulls/{number}/requested-reviewers` | Remove requested reviewers |
| GET | `/repos/{owner}/{repo}/issues` | List issues |
| POST | `/repos/{owner}/{repo}/issues` | Create issue |
| GET | `/repos/{owner}/{repo}/issues/{number}` | Get issue |
| PATCH | `/repos/{owner}/{repo}/issues/{number}` | Update issue (close via `state: closed`) |
| GET | `/repos/{owner}/{repo}/issues/{number}/comments` | List issue/PR discussion comments |
| POST | `/repos/{owner}/{repo}/issues/{number}/comments` | Create issue/PR discussion comment |
| GET | `/repos/{owner}/{repo}/issues/comments` | List repository-wide issue/PR discussion comments |
| GET | `/repos/{owner}/{repo}/issues/comments/{id}` | Get issue/PR discussion comment |
| PATCH | `/repos/{owner}/{repo}/issues/comments/{id}` | Update issue/PR discussion comment |
| DELETE | `/repos/{owner}/{repo}/issues/comments/{id}` | Delete issue/PR discussion comment |
| GET | `/repos/{owner}/{repo}/issues/{number}/labels` | List labels on an issue |
| POST | `/repos/{owner}/{repo}/issues/{number}/labels` | Add labels to an issue |
| PUT | `/repos/{owner}/{repo}/issues/{number}/labels` | Replace all labels on an issue |
| DELETE | `/repos/{owner}/{repo}/issues/{number}/labels` | Remove all labels from an issue |
| DELETE | `/repos/{owner}/{repo}/issues/{number}/labels/{name}` | Remove a label from an issue |
| GET | `/repos/{owner}/{repo}/issues/{number}/assignees` | ⚠️ No such GitHub endpoint (404 upstream) — read `assignees` off `GET /issues/{number}`; GitHub's own check route `/assignees/{assignee}` is not whitelisted |
| POST | `/repos/{owner}/{repo}/issues/{number}/assignees` | Add assignees |
| DELETE | `/repos/{owner}/{repo}/issues/{number}/assignees` | Remove assignees |
| GET | `/repos/{owner}/{repo}/labels` | List repository labels |
| GET | `/user` | Get authenticated user |

Anything else is **404**; a request GitHub cannot serve (network down, timeout) is **502** with `{"error": "upstream request failed"}`. The proxy forwards every method it implements — GET, HEAD, POST, PATCH, PUT, DELETE — without per-route enforcement; OPTIONS and TRACE are not implemented and return **501** from the HTTP layer itself. Requested-reviewer paths are accepted in GitHub's canonical underscore form too (`requested_reviewers`); the hyphenated alias is normalized before forwarding.

**Spec:** [`specs/proxy/openapi.yml`](specs/proxy/openapi.yml) — the whitelisted surface, request bodies and the proxy's own errors. Resource shapes are GitHub's, recorded in [`specs/github/openapi.yml`](specs/github/openapi.yml).

## Configuration

| Variable | Default | Purpose |
|----------|---------|---------|
| `PORT` | `8086` | Listen port |
| `BIND_HOST` | `0.0.0.0` (Docker) | Set `127.0.0.1` when running on a host; inside Docker `0.0.0.0` is required and compose publishes `127.0.0.1` only |
| `GITHUB_PERSONAL_ACCESS_TOKEN` | — **required** | Injected as the Bearer token; loaded from `secrets/` by the Docker scripts |

## Testing

```bash
python3 -m unittest tests.test_server -v    # or ./scripts/test-project.sh
```

The suite pins the whitelist (every PR, review, comment, reaction, label and assignee route above, plus the blocked families), query-string matching, credential injection, config and logging, method forwarding, `Content-Length` validation and the 502 path. Test names are the list.

**Skills:** [`github-create-pull-request`](../../skills/github-proxy/github-create-pull-request/SKILL.md), [`github-review-pull-request`](../../skills/github-proxy/github-review-pull-request/SKILL.md), [`github-manage-issues`](../../skills/github-proxy/github-manage-issues/SKILL.md).
