# thunderbird-proxy

Mail for agents, in the same shape as the other proxies in this repo: `curl
localhost:8090`, credentials never in the agent's hands, a regex whitelist on
every route, stdlib-only Python, one Docker container. The twist: mail lives
inside **Thunderbird**, and a Thunderbird add-on (WebExtension) cannot be
called over HTTP — it can only dial out. So the connection is inverted:

```
Agent → curl → localhost:8090 (thunderbird-proxy) ── enqueue command ─┐
                                                                      │
  Thunderbird + add-on (background script)                            │
    long-poll GET /addon/poll   ◄── one command ──────────────────────┘
    execute via browser.accounts / folders / messages APIs
    POST /addon/result  { id, ok, data | error }
Agent's original request blocks until the result arrives (504 on timeout
or when Thunderbird is not connected).
```

The proxy therefore has two faces:

- **Agent face** — the REST API below; every (method, path) maps to one
  command from a closed set. Unknown paths 404, wrong method 405, uniform
  `{"error": "..."}` body. Gated by `THUNDERBIRD_PROXY_TOKEN`.
- **Add-on face** — exactly `POST /addon/hello`, `GET /addon/poll`,
  `POST /addon/result`, `GET /addon/status`. Gated by its own
  `THUNDERBIRD_ADDON_TOKEN`, and every response is signed with
  `THUNDERBIRD_ADDON_SECRET` (`X-Proxy-Proof`) so the add-on can verify it
  is talking to *your* proxy. The wire can only ever trigger whitelisted
  commands with schema-checked params; it cannot drive arbitrary code in
  Thunderbird.

## Requirements

- Thunderbird **153 or newer** on the machine running the proxy (the
  `messages.sendMessage` / `messages.saveMessage` APIs used here were added
  in 153; older releases need the superseded `mailTasks` API family). Sending
  has a fallback: where `messages.sendMessage` is unavailable (it is gated by
  the `messages.send` permission, which some builds' validators refuse), the
  add-on sends through a compose window instead — the window flashes open and
  closes itself once the message is away.
- The proxy in Docker (like the other servers) — the add-on connects to the
  published loopback port `127.0.0.1:8090`; an agent container connects to
  `http://thunderbird-proxy:8090` on the shared `pia-network`.

Thunderbird ships no machine-readable spec for its add-on APIs, so this repo
keeps its own record: [`specs/thunderbird/thunderbird-api.md`](specs/thunderbird/thunderbird-api.md)
documents every upstream call the bridge makes, the shapes it observed on a
live Thunderbird, which of that is verified versus merely assumed, and the
open questions. Read it before changing anything in `addon/`.

## Setup

```bash
cd servers/thunderbird-proxy

# 1. Three secrets are mandatory — the proxy refuses to start without them:
#    the agent token, the add-on's own token, and the response-signing secret.
openssl rand -hex 32 > secrets/thunderbird-proxy-token.txt
openssl rand -hex 32 > secrets/thunderbird-addon-token.txt
openssl rand -hex 32 > secrets/thunderbird-addon-secret.txt

# 2. Optional recipient allowlist for send/draft (one address per line).
# echo "friend@example.com" > secrets/allowed-recipients.txt

# 3. Build and run
./scripts/build-docker.sh
./scripts/run-docker.sh          # proxy at http://localhost:8090
./scripts/stop-docker.sh         # done
```

To let a [pia](../../harnesses/pia/README.md) agent use the mail skill, forward the token into its container at start:

```bash
export THUNDERBIRD_PROXY_TOKEN=$(cat secrets/thunderbird-proxy-token.txt) && pia run -e THUNDERBIRD_PROXY_TOKEN
```

### Install the add-on

The add-on source is in [`addon/`](addon/).

1. Thunderbird → *Add-ons and Themes* → gear icon → *Debug Add-ons* →
   *Load Temporary Add-on* → pick `addon/manifest.json` (quick testing; the
   add-on unloads on restart).
2. For a permanent install, package it and install from file:

   ```bash
   ./scripts/build-addon.sh          # -> dist/thunderbird-proxy-bridge-<version>.xpi
   ```

   The script zips `addon/` with the stdlib (`zipfile` — no `web-ext`, no
   `zip` needed), names the archive after the version in
   `addon/manifest.json`, and leaves out dev-only files. Use `--out DIR` for
   a different output directory.

   Then *Add-ons and Themes* → gear → *Install Add-on From File*.

3. Open the add-on's *Options*, set the proxy URL (default
   `http://127.0.0.1:8090` — prefer the literal IP: Thunderbird may resolve
   `localhost` to `::1`, which the loopback-published proxy does not listen
   on, and the fetch then fails with `NetworkError`), the **add-on token**
   from `secrets/thunderbird-addon-token.txt` and the **response secret**
   from `secrets/thunderbird-addon-secret.txt`. The **command timeout**
   (default 60 s) is the add-on-side hard deadline for one Thunderbird
   operation — raise it if a slow provider (moves on rate-limited IMAP
   providers run ~20-60 s) trips it. Its ceiling is 60 s on purpose, so the deadline always stays
   below the proxy's `COMMAND_TIMEOUT` (75 s default) — see Configuration.
   The toolbar badge shows `on` when the bridge is connected.

### Troubleshooting

- **`NetworkError` / `Cross-Origin Request Blocked` on *Test connection***
  — Thunderbird may resolve `localhost` to `::1` (the proxy listens on IPv4
  loopback only) and may apply CORS to the add-on's fetches even with the
  host permission declared. Use the literal `http://127.0.0.1:8090`. The
  proxy answers CORS preflights (`OPTIONS` with a `moz-extension://`
  origin) on every path with `204` and echoes that origin on responses, so
  the bridge works regardless of the permission-grant behaviour; preflight
  handling is logged as `OPTIONS <path> 204 ... preflight`. Other origins
  get no CORS at all, and the token gates every real request either way.
- **`browser.folders.create is not a function`** (or `rename`/`delete`) —
  Thunderbird silently strips WebExtension functions whose permission is not
  granted. Folder management needs the **`accountsFolders`** permission (plus
  `accountsRead`; `folders.delete` also uses `messagesDelete`). Rebuild the xpi
  (`./scripts/build-addon.sh`) and reinstall it — a reload of an old build is
  not enough.
- **`browser.messages.sendMessage is not a function`** on `POST /mail/send` —
  the same silent-stripping symptom: `messages.sendMessage` is gated by the
  **`messages.send`** permission (`compose`/`compose.send` do not unlock it).
  The manifest declares `messages.send`, and the add-on also falls back to the
  compose-window send (`compose.beginNew` + `compose.sendMessage`) whenever the
  function is missing, so sending works either way. If the
  *whole add-on* fails to install after a rebuild, the running Thunderbird
  rejects the `messages.send` permission string — drop that one line from
  `addon/manifest.json`, rebuild, and rely on the fallback.
- **"proxy response signature invalid" in the add-on console** — the
  service answering the port did not sign its responses with your
  `THUNDERBIRD_ADDON_SECRET`. Either the secret differs between options
  page and `secrets/thunderbird-addon-secret.txt`, the proxy was restarted
  with a different secret, or something else is listening on the port — the
  add-on refuses to execute anything from it by design.

## Endpoints

All requests need `Authorization: Bearer <token>`. Message ids are numeric
Thunderbird keys that are only valid for the current Thunderbird session —
re-fetch them after a Thunderbird restart.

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
| POST | `/mail/mark` | `messages.mark` | `{"ids":[...],"read"?:bool,"starred"?:bool}` — batch read/star via Thunderbird's set-level folder operations (through the bundled `mailBulk` experiment API): one call per folder holding messages, never one per message. No folder needed: ids resolve session-wide, each carrying its own folder. If any id is unknown (ids are per-session), nothing is marked and the error names the id. Tags stay per-message |
| POST | `/mail/trash` | `messages.trash` | `{"ids":[...]}` — batch move to Trash; if any id is already in Trash, nothing is moved and the error names the id (a second delete would purge it) |
| PATCH | `/mail/{id}` | `message.update` | subset of `{"read":bool,"starred":bool,"tags":[...],"moveTo":"folderId","junk":bool}` — `junk:true` marks as junk **and** moves to the account's Junk folder (like the UI's junk button; mark-only if no junk folder resolves, `movedToJunk` says); `junk` and `moveTo` are mutually exclusive (`400` — junk's own move would override `moveTo`) |
| DELETE | `/mail/{id}` | `message.delete` | moves the message to the account's **Trash** — the proxy never deletes mail permanently (deleting a message that already sits in Trash is refused with `502`) |

`HEAD` is supported on every GET path. Folder ids in paths must be
percent-encoded (they contain `/`, `:` and sometimes `[ ]`). Where a `folder`
name is accepted, it must match the folder's exact **name** or exact **path**
— the two can differ: some providers name the junk folder `Spam` while its
path is `/Junk`, so `folder=Junk` finds nothing but `folder=Spam` and
`folder=/Junk` both hit. Status codes: `400` invalid body
(the error names the field), `401` bad token, `403` recipient outside
`ALLOWED_SENDERS`, `404`/`405` whitelist, `502` the add-on reported a
failure, `504` Thunderbird not connected or command timed out. Methods the
server does not implement at all (`PUT`, `TRACE`, and `OPTIONS` without a
`moz-extension://` Origin) are refused by the HTTP layer itself with `501`,
before the token gate and with no error body.

```bash
TOKEN=$(cat secrets/thunderbird-proxy-token.txt)
AUTH="Authorization: Bearer $TOKEN"

curl -s -H "$AUTH" localhost:8090/status
curl -s -H "$AUTH" localhost:8090/accounts
curl -s -H "$AUTH" "localhost:8090/mail/list?account=account4&folder=Inbox&limit=5"
curl -s -H "$AUTH" localhost:8090/mail/<messageId>

# Attachments: the manifest above names each one's partName; the download
# is the raw file, byte-for-byte (base64 -w0 turns a file into a send body)
curl -s -H "$AUTH" localhost:8090/mail/<messageId>/attachments/1.2 -o invoice.pdf
curl -s -H "$AUTH" -X POST localhost:8090/mail/send \
  -H "Content-Type: application/json" \
  -d '{"to":["someone@example.com"],"subject":"hi","body":"from the agent"}'
curl -s -H "$AUTH" -X POST localhost:8090/mail/send \
  -H "Content-Type: application/json" \
  -d "{\"to\":[\"someone@example.com\"],\"subject\":\"report\",\"body\":\"attached\",\"attachments\":[{\"name\":\"report.pdf\",\"contentType\":\"application/pdf\",\"data\":\"$(base64 -w0 report.pdf)\"}]}"
curl -s -H "$AUTH" -X PATCH localhost:8090/mail/<messageId> \
  -H "Content-Type: application/json" -d '{"read":true}'

# Batch operations — one Thunderbird/IMAP operation each. Only native bulk
# paths are exposed: id arrays for move/trash, and the set-level folder
# operations (markMessagesRead/markMessagesFlagged) for bulk read/star.
# Tags have no native bulk path and stay per-message (PATCH).
curl -s -H "$AUTH" -X POST localhost:8090/mail/move \
  -H "Content-Type: application/json" -d '{"ids":[12,13,14],"to":"account4://INBOX/Newsletter"}'
curl -s -H "$AUTH" -X POST localhost:8090/mail/mark \
  -H "Content-Type: application/json" -d '{"ids":[12,13,14],"read":true}'
curl -s -H "$AUTH" -X POST localhost:8090/mail/trash \
  -H "Content-Type: application/json" -d '{"ids":[15,16]}'

# Mark a whole folder read (set-level folder operation — distinct from the
# /mail/mark bulk flag, which takes a selection of ids)
curl -s -H "$AUTH" -X POST localhost:8090/folders/mark-read \
  -H "Content-Type: application/json" -d '{"folderId":"account4://INBOX"}'

# Folder management — create, rename, delete (empty folders only)
curl -s -H "$AUTH" -X POST localhost:8090/folders \
  -H "Content-Type: application/json" -d '{"name":"Newsletter","parentFolderId":"<parentFolderId>"}'
curl -s -H "$AUTH" -X PATCH localhost:8090/folders/<folderId> \
  -H "Content-Type: application/json" -d '{"name":"Archive"}'
curl -s -H "$AUTH" -X DELETE localhost:8090/folders/<folderId>
```

## Configuration (env vars)

| Var | Default | Meaning |
|-----|---------|---------|
| `PROXY_PORT` | `8090` | listen port |
| `BIND_HOST` | `0.0.0.0` (Docker) | set `127.0.0.1` when running on a host |
| `THUNDERBIRD_PROXY_TOKEN` | — **required** | agent-face secret; startup exits without it |
| `THUNDERBIRD_ADDON_TOKEN` | — **required** | add-on-face secret (separate so a leak on one face cannot use the other) |
| `THUNDERBIRD_ADDON_SECRET` | — **required** | HMAC key for signing add-on-face responses (`X-Proxy-Proof`) |
| `COMMAND_TIMEOUT` | `75` | seconds an agent request waits for the add-on — must stay above the add-on's command deadline (options page, default 60 s, capped at 60 s so it cannot outrun this default): set lower and the proxy 504s first, and the add-on's late result then arrives for an id the bridge no longer knows (`/addon/result` answers 404). Sized for rate-limited IMAP providers, where a single move measured ~21 s |
| `ATTACHMENT_MAX_BYTES` | `26214400` (25 MiB) | total attachment bytes per request: the decoded sum of a send/draft's `attachments` (checked before dispatch — the offending attachment is named in the `400`), and the largest single attachment a download may fetch (the size of a stored attachment is only knowable add-on-side, so that failure is the `502` naming the cap) |
| `ALLOWED_SENDERS` | *(any)* | comma-separated recipient allowlist for send/draft |

The three secrets live in `secrets/*.txt` (gitignored) and are loaded by
`run-docker.sh`.

## Tests

```bash
python3 -m unittest discover -s tests -v   # or ./scripts/test-project.sh
node --test addon/__test__/*.test.mjs   # add-on dispatcher tests (node)
./scripts/lint-project.sh
```

The Python suite covers the endpoint whitelist and command mapping, body
validation, config loading and mandatory-token startup check, the bridge
(queue → poll → result correlation, timeouts, disconnect), and a live-socket
HTTP pass against a fake add-on (token gate, 404/405, 504, end-to-end
round-trips). The add-on dispatcher (`addon/commands.js`) and the `mailBulk`
experiment API (`addon/bulk/api.js`) have their own node tests under
`addon/__test__/` (the plain scripts are loaded in a `vm` with a stubbed
`browser` / extension context); `test-project.sh` runs both suites and skips
the node ones loudly when node is unavailable. `addon/__test__/` is dev-only —
`scripts/build-addon.sh` excludes it (and any dotfile or previous archive)
from the xpi it writes to `dist/`.

## Security notes

- Each face is gated by its own token, compared in constant time, never
  logged. Unlike the llm-proxy there is no open default — this proxy can
  read and send mail as you.
- **Mutual trust.** The add-on authenticates to the proxy with
  `THUNDERBIRD_ADDON_TOKEN`; the proxy authenticates *to the add-on* by
  HMAC-signing every add-on-face response over a per-request nonce with
  `THUNDERBIRD_ADDON_SECRET`. The add-on refuses to execute any command it
  cannot verify, so a process that squats the port while the proxy is down
  (or a wrong URL in the options) cannot feed it commands — and it captures
  only the add-on token, which is worthless on the agent face.
- The compose file publishes on `127.0.0.1` only. That publish describes the
  host's face: joining `pia` lets **any container on that network** reach this
  service by name whatever the publish says, so the agent token — not the
  bind address — is the boundary for container callers. Keep
  `ALLOWED_SENDERS` tight, and do not widen the publish without adding TLS or
  a tunnel.
- Nothing is persisted: commands and results only live in the in-memory
  queue; no message content touches disk. Attachment bytes ride that queue
  whole (no streaming), bounded per request by `ATTACHMENT_MAX_BYTES`.
- The add-on executes only the closed command set with checked parameters.
- **Experiment API for bulk flags**: bulk read/star is the one operation that
  runs outside the permission-gated WebExtension APIs, in the `mailBulk`
  experiment API (`bulk/`), whose parent script has the chrome-side access the
  sandboxed background page lacks. It exposes two fixed methods and nothing
  else; everything else — all reads, moves and deletes — stays on the gated
  APIs. Surface and rationale: `specs/thunderbird/thunderbird-api.md`.
- **Mail is never destroyed.** `message.delete` always moves to Trash and
  refuses messages already there, failing closed when trash membership cannot
  be determined; `folders.delete` refuses any folder whose own or nested
  subtree still holds messages. No command permanently deletes mail.
- Set `ALLOWED_SENDERS` if agents should only mail known addresses.

## Known limitations

- **Deleting folders on IMAP accounts is broken upstream in current
  Thunderbird** ([bug 2013929](https://bugzilla.mozilla.org/show_bug.cgi?id=2013929)):
  the proxy reports a clean `502`, and on some providers the folder is often
  moved to Trash server-side even though Thunderbird reports failure. Deletion
  works on Local Folders; the empty-folder guard always runs first, so nothing
  with mail in it (or in its sub-folders) is ever removed.
- A folder rename can hang inside Thunderbird on server-side name conflicts.
  The add-on pre-checks sibling collisions and aborts any command past its
  deadline (options page), so the bridge survives — the agent gets a timeout
  instead of a silent wedge. The abort does not release the wedge itself: the
  parked Thunderbird prompt survives it, so folder commands keep timing out
  until the user dismisses it. Keep `COMMAND_TIMEOUT` above the add-on deadline
  — below it the proxy times out first and the add-on's late result lands on an
  already-popped command.
- **Moves re-key message ids and can outlive their timeout.** Session
  message ids are per-folder, so after a move an agent must re-list before
  touching the message again. Moves on rate-limited providers are slow enough
  that a `504` does not mean the move failed — the server-side move often
  completes after the timeout. Re-list both folders before retrying rather than
  blind-retrying the move.
- **A `504` on a send with attachments does not mean it failed.** A large
  upload to a rate-limited provider can outlive the add-on's 60 s deadline and
  `COMMAND_TIMEOUT` while the send still completes — re-check Sent/Drafts
  before retrying, the same rule as timed-out moves.
- One add-on instance: a second `hello` (e.g. Thunderbird on two machines
  against one proxy) replaces the first.
- If Thunderbird goes down mid-command, the waiting request fails with the
  command timeout; commands queued while disconnected are refused at once.
- Thunderbird < 153 is not supported: the add-on targets the current
  MailExtensions APIs only — no legacy fallbacks are kept, so older builds
  fail loudly rather than differently.
