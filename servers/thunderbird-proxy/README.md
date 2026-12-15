# thunderbird-proxy

Mail for agents, in the shape of the other proxies here: `curl localhost:8090`, credentials never in the agent's hands, a regex whitelist on every route, stdlib-only Python, one container. The twist is that mail lives inside **Thunderbird**, and a Thunderbird add-on cannot be called over HTTP — it can only dial out. So the connection is inverted:

```
Agent → curl → localhost:8090 (thunderbird-proxy) ── enqueue command ─┐
                                                                      │
  Thunderbird + add-on (background script)                            │
    long-poll GET /addon/poll   ◄── one command ──────────────────────┘
    execute via browser.accounts / folders / messages APIs
    POST /addon/result  { id, ok, data | error }
```

The agent's original request blocks until the result arrives — **504** on timeout or when Thunderbird is not connected, **502** when the add-on reports a failure.

The proxy has two faces, each with its own token: the **agent face**, the REST API below, where every (method, path) maps to one command from a closed set; and the **add-on face** — exactly `POST /addon/hello`, `GET /addon/poll`, `POST /addon/result`, `GET /addon/status`. The wire can only ever trigger whitelisted commands with schema-checked parameters; it cannot drive arbitrary code in Thunderbird.

Thunderbird ships no machine-readable spec for its add-on APIs, so this repo keeps its own record: [`specs/thunderbird/thunderbird-api.md`](specs/thunderbird/thunderbird-api.md) — every upstream call the bridge makes, the shapes observed on a live Thunderbird, what is verified versus assumed, and the open questions. Read it before changing anything in `addon/`.

[Requirements](#requirements) · [Setup](#setup) · [Endpoints](#endpoints) · [Configuration](#configuration) · [Security](#security-notes) · [Troubleshooting](#troubleshooting) · [Limitations](#known-limitations) · [Testing](#testing)

## Requirements

- **Thunderbird 153 or newer** on the machine running the proxy (`messages.sendMessage` / `messages.saveMessage` were added in 153; older releases need the superseded `mailTasks` family). No legacy fallbacks are kept, so older builds fail loudly rather than differently.
- The proxy in Docker, like the other servers — the add-on connects to the published loopback port `127.0.0.1:8090`; an agent container connects to `http://thunderbird-proxy:8090` on the shared `pia-network`.

## Setup

```bash
cd servers/thunderbird-proxy

# Three secrets are mandatory — the proxy refuses to start without them:
openssl rand -hex 32 > secrets/thunderbird-proxy-token.txt      # agent face
openssl rand -hex 32 > secrets/thunderbird-addon-token.txt      # add-on face
openssl rand -hex 32 > secrets/thunderbird-addon-secret.txt     # response signing

# Optional recipient allowlist for send/draft (one address per line):
# echo "friend@example.com" > secrets/allowed-recipients.txt

./scripts/build-docker.sh
./scripts/run-docker.sh      # proxy at http://localhost:8090
./scripts/stop-docker.sh
```

To let a [pia](../../harnesses/pia/README.md) agent use the mail skill, forward the token into its container at start:

```bash
export THUNDERBIRD_PROXY_TOKEN=$(cat secrets/thunderbird-proxy-token.txt) && pia run -e THUNDERBIRD_PROXY_TOKEN
```

### Install the add-on

Source in [`addon/`](addon/). For quick testing, *Add-ons and Themes* → gear → *Debug Add-ons* → *Load Temporary Add-on* → `addon/manifest.json` (unloads on restart). For a permanent install:

```bash
./scripts/build-addon.sh     # → dist/thunderbird-proxy-bridge-<version>.xpi  (stdlib zipfile; --out DIR to change the target)
```

then *Add-ons and Themes* → gear → *Install Add-on From File*.

Open the add-on's *Options* and set the proxy URL (default `http://127.0.0.1:8090` — see Troubleshooting), the **add-on token** and the **response secret** from the two files above. The **command timeout** (default 60 s) is the add-on-side hard deadline for one Thunderbird operation; raise it if a slow provider (moves on rate-limited IMAP run ~20-60 s) trips it, but its ceiling is 60 s on purpose so it always stays below the proxy's `COMMAND_TIMEOUT`. The toolbar badge shows `on` when the bridge is connected.

## Endpoints

All requests need `Authorization: Bearer <token>`. Message ids are numeric Thunderbird keys valid only for the current Thunderbird session — re-fetch them after a restart.

| Method | Path | Command | Notes |
|--------|------|---------|-------|
| GET | `/status` | — | proxy-local: `connected`, `lastSeen`, `queued`, add-on info |
| GET | `/accounts` | `accounts.list` | list accounts (id, name, type); use `GET /folders?account=<id>` for folder trees |
| GET | `/identities` | `identities.list` | `?account=<accountId>` (optional) — the ids for `identityId` when sending |
| GET | `/folders` | `folders.list` | `?account=<accountId>` (required) |
| POST | `/folders` | `folders.create` | `{"name":"Newsletter","parentFolderId":"<id>"}` — or `"account"`+`"folder"` (parent name/path); the two locators are mutually exclusive (`400` if both given) |
| POST | `/folders/mark-read` | `folders.markRead` | `{"folderId":"<id>"}` (or `"account"`+`"folder"`) — marks the **whole folder** read; the only native set-level flag Thunderbird exposes, a selection of ids has none (`POST /mail/mark`) |
| PATCH | `/folders/{folderId}` | `folders.update` | `{"name":"<new name>"}` (rename — ids are path-derived, so the id **changes**; the response carries the new one) |
| DELETE | `/folders/{folderId}` | `folders.delete` | **only empty folders** — a folder that still holds messages, or whose sub-folders do, gets `502 folder is not empty` |
| GET | `/mail/list` | `messages.list` | `?folderId=` or `?account=&folder=`; `?limit=` (≤200), `?offset=`; newest first |
| GET | `/mail/search` | `messages.search` | at least one of `?subject=`, `?body=`, `?author=`, `?to=`, `?unread=`, `?account=`/folder scope; up to 500 results |
| GET | `/mail/{id}` | `message.get` | header + body parts + attachment manifest (`attachments: [{name,size,contentType,partName}]`, `[]` when the message has none) |
| GET | `/mail/{id}/attachments/{partName}` | `message.attachment` | download one attachment as **raw bytes** (`curl -o file`) — `partName` comes from the manifest; `Content-Type` is the attachment's own (`application/octet-stream` when it has none); unknown part or an attachment over `ATTACHMENT_MAX_BYTES` → `502` naming it |
| POST | `/mail/send` | `message.send` | `{"to":[...],"subject":...,"body":...,"cc"?,"bcc"?,"html"?,"identityId"?,"attachments"?:[{"name":...,"data":"<base64>","contentType"?}]}` |
| POST | `/mail/draft` | `message.draft` | same body, saved to the identity's Drafts |
| POST | `/mail/move` | `messages.move` | `{"ids":[...],"to":"<folderId>"}` — batch move (≤500 ids), one Thunderbird call for the whole selection. Moved messages get **new ids** in the destination folder — re-list before reusing them |
| POST | `/mail/mark` | `messages.mark` | `{"ids":[...],"read"?:bool,"starred"?:bool}` — batch read/star through Thunderbird's set-level folder operations (bundled `mailBulk` experiment API): one call per folder holding messages, never one per message. No folder needed — ids resolve session-wide. If any id is unknown, nothing is marked and the error names it. Tags stay per-message |
| POST | `/mail/trash` | `messages.trash` | `{"ids":[...]}` — batch move to Trash; if any id is already in Trash, nothing is moved and the error names the id (a second delete would purge it) |
| PATCH | `/mail/{id}` | `message.update` | subset of `{"read":bool,"starred":bool,"tags":[...],"moveTo":"folderId","junk":bool}` — `junk:true` marks as junk **and** moves to the account's Junk folder (mark-only if no junk folder resolves, `movedToJunk` says); `junk` and `moveTo` are mutually exclusive (`400` — junk's own move would override `moveTo`) |
| DELETE | `/mail/{id}` | `message.delete` | moves the message to the account's **Trash** — the proxy never deletes mail permanently (deleting a message that already sits in Trash is refused with `502`) |

```bash
AUTH="Authorization: Bearer $(cat secrets/thunderbird-proxy-token.txt)"

curl -s -H "$AUTH" localhost:8090/status
curl -s -H "$AUTH" "localhost:8090/mail/list?account=account4&folder=Inbox&limit=5"
curl -s -H "$AUTH" localhost:8090/mail/<messageId>/attachments/1.2 -o invoice.pdf
curl -s -H "$AUTH" -X POST localhost:8090/mail/send -H "Content-Type: application/json" \
  -d "{\"to\":[\"someone@example.com\"],\"subject\":\"report\",\"body\":\"attached\",\"attachments\":[{\"name\":\"report.pdf\",\"data\":\"$(base64 -w0 report.pdf)\"}]}"
curl -s -H "$AUTH" -X POST localhost:8090/mail/mark -H "Content-Type: application/json" \
  -d '{"ids":[12,13,14],"read":true}'
curl -s -H "$AUTH" -X POST localhost:8090/folders -H "Content-Type: application/json" \
  -d '{"name":"Newsletter","parentFolderId":"<parentFolderId>"}'
```

**Method and status face.** `HEAD` is supported on every GET path. Folder ids in paths must be percent-encoded (they contain `/`, `:` and sometimes `[ ]`). Where a `folder` name is accepted it must match the folder's exact **name** or exact **path** — the two can differ: some providers name the junk folder `Spam` while its path is `/Junk`, so `folder=Junk` finds nothing but `folder=Spam` and `folder=/Junk` both hit. Status codes: `400` invalid body (the error names the field), `401` bad token, `403` recipient outside `ALLOWED_SENDERS`, `404`/`405` whitelist, `502` the add-on reported a failure, `504` Thunderbird not connected or command timed out. Methods the server does not implement at all (`PUT`, `TRACE`, and `OPTIONS` without a `moz-extension://` Origin) are refused by the HTTP layer with `501`, before the token gate and with no error body.

## Configuration

| Var | Default | Meaning |
|-----|---------|---------|
| `PORT` | `8090` | listen port |
| `BIND_HOST` | `0.0.0.0` (Docker) | set `127.0.0.1` when running on a host |
| `THUNDERBIRD_PROXY_TOKEN` | — **required** | agent-face secret; startup exits without it |
| `THUNDERBIRD_ADDON_TOKEN` | — **required** | add-on-face secret (separate so a leak on one face cannot use the other) |
| `THUNDERBIRD_ADDON_SECRET` | — **required** | HMAC key for signing add-on-face responses (`X-Proxy-Proof`) |
| `COMMAND_TIMEOUT` | `75` | seconds an agent request waits for the add-on. **Must stay above the add-on's command deadline** (options page, default 60 s, capped at 60 s): set lower and the proxy 504s first, and the add-on's late result then arrives for an id the bridge no longer knows (`/addon/result` answers 404). Sized for rate-limited IMAP providers, where a single move measured ~21 s |
| `ATTACHMENT_MAX_BYTES` | `26214400` (25 MiB) | total attachment bytes per request: the decoded sum of a send/draft's `attachments` (checked before dispatch — the offending attachment is named in the `400`), and the largest single attachment a download may fetch (a stored attachment's size is only knowable add-on-side, so that failure is the `502` naming the cap) |
| `ALLOWED_SENDERS` | *(any)* | comma-separated recipient allowlist for send/draft |

The three secrets live in `secrets/*.txt` (gitignored) and are loaded by `run-docker.sh`.

## Security notes

- Each face is gated by its own token, compared in constant time, never logged. Unlike the llm-proxy there is no open default — this proxy can read and send mail as you.
- **Mutual trust.** The add-on authenticates to the proxy with `THUNDERBIRD_ADDON_TOKEN`; the proxy authenticates *to the add-on* by HMAC-signing every add-on-face response over a per-request nonce with `THUNDERBIRD_ADDON_SECRET`. The add-on refuses to execute any command it cannot verify, so a process squatting the port while the proxy is down (or a wrong URL in the options) cannot feed it commands — and captures only the add-on token, which is worthless on the agent face.
- The compose file publishes on `127.0.0.1` only. That publish describes the host's face: joining `pia-network` lets **any container on it** reach this service by name whatever the publish says, so the agent token — not the bind address — is the boundary for container callers. Keep `ALLOWED_SENDERS` tight, and do not widen the publish without TLS or a tunnel.
- Nothing is persisted: commands and results live only in the in-memory queue, and no message content touches disk. Attachment bytes ride that queue whole (no streaming), bounded per request by `ATTACHMENT_MAX_BYTES`.
- The add-on executes only the closed command set with checked parameters.
- **Bulk flags run outside the gated APIs.** Bulk read/star is the one operation the permission-gated WebExtension APIs cannot do, so it lives in the bundled `mailBulk` experiment API (`bulk/`), whose parent script has the chrome-side access the sandboxed background page lacks. It exposes two fixed methods and nothing else; every read, move and delete stays on the gated APIs. Surface and rationale: `specs/thunderbird/thunderbird-api.md`.
- **Mail is never destroyed.** `message.delete` always moves to Trash and refuses messages already there, failing closed when trash membership cannot be determined; `folders.delete` refuses any folder whose own or nested subtree still holds messages. No command permanently deletes mail.

## Troubleshooting

- **`NetworkError` / `Cross-Origin Request Blocked` on *Test connection*** — Thunderbird may resolve `localhost` to `::1` (the proxy listens on IPv4 loopback only) and may apply CORS to the add-on's fetches even with the host permission declared. Use the literal `http://127.0.0.1:8090`. The proxy answers CORS preflights (`OPTIONS` with a `moz-extension://` origin) on every path with `204` and echoes that origin, so the bridge works regardless of the permission-grant behaviour; other origins get no CORS at all, and the token gates every real request either way.
- **`browser.folders.create is not a function`** (or `rename`/`delete`) — Thunderbird silently strips WebExtension functions whose permission is not granted. Folder management needs **`accountsFolders`** (plus `accountsRead`; `folders.delete` also uses `messagesDelete`). Rebuild the xpi and reinstall it — reloading an old build is not enough.
- **`browser.messages.sendMessage is not a function`** on `POST /mail/send` — the same silent-stripping symptom: `sendMessage` is gated by **`messages.send`** (`compose`/`compose.send` do not unlock it). The manifest declares it, and the add-on falls back to a compose-window send (`compose.beginNew` + `compose.sendMessage`) whenever the function is missing — the window flashes open and closes itself — so sending works either way. If the *whole add-on* fails to install after a rebuild, that Thunderbird rejects the `messages.send` permission string: drop that one line from `addon/manifest.json`, rebuild, and rely on the fallback.
- **"proxy response signature invalid" in the add-on console** — whatever is answering the port did not sign with your `THUNDERBIRD_ADDON_SECRET`: the secret differs between the options page and `secrets/thunderbird-addon-secret.txt`, the proxy restarted with a different one, or something else listens there. The add-on refuses to execute anything from it by design.

## Known limitations

- **Folder deletion on IMAP is broken upstream** ([bug 2013929](https://bugzilla.mozilla.org/show_bug.cgi?id=2013929)): the proxy reports a clean `502`, and on some providers the folder is often moved to Trash server-side despite the reported failure. Deletion works on Local Folders; the empty-folder guard always runs first, so nothing holding mail is ever removed.
- **A folder rename can hang inside Thunderbird** on server-side name conflicts. The add-on pre-checks sibling collisions and aborts any command past its deadline, so the bridge survives — the agent gets a timeout instead of a silent wedge. The abort does not release the wedge itself: the parked prompt survives it, so folder commands keep timing out until the user dismisses it.
- **Moves re-key message ids and can outlive their timeout.** Ids are per-folder, so after a move an agent must re-list before touching the message again. On rate-limited providers a `504` does not mean the move failed — the server-side move often completes after the timeout. Re-list both folders rather than blind-retrying.
- **A `504` on a send with attachments does not mean it failed** — the same rule: re-check Sent/Drafts before retrying.
- One add-on instance: a second `hello` (e.g. Thunderbird on two machines against one proxy) replaces the first.
- If Thunderbird goes down mid-command, the waiting request fails with the command timeout; commands queued while disconnected are refused at once.

## Testing

```bash
python3 -m unittest discover -s tests -v    # or ./scripts/test-project.sh
node --test addon/__test__/*.test.mjs       # add-on dispatcher tests
```

The Python suite covers the endpoint whitelist and command mapping, body validation, config and mandatory-token startup, the bridge (queue → poll → result correlation, timeouts, disconnect), and a live-socket HTTP pass against a fake add-on. The add-on dispatcher (`addon/commands.js`) and the `mailBulk` experiment (`addon/bulk/api.js`) have node tests under `addon/__test__/` (plain scripts loaded in a `vm` with a stubbed `browser`); `test-project.sh` runs both and skips the node ones loudly when node is missing. `addon/__test__/` is dev-only and excluded from the xpi.
