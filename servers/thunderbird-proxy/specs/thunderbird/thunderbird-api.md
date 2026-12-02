# Thunderbird API surface used by the bridge add-on

This is **this repository's own record of the upstream API** the bridge calls. It exists because
Thunderbird ships no machine-readable spec that the add-on could be built against: the schemas are
in the application, the docs describe behavior loosely, and several details that matter here had to
be settled empirically (account ids are strings, not integers; argument validation is strict; the
per-session nature of message ids). Every claim below carries how it was established.

Baseline for all live entries: **Thunderbird 161.0**, bridge add-on **1.4.2**, MV2 background page,
run 2026-11-28 against a live profile (IMAP accounts plus Local Folders). The attachment-surface
entries (§5/§6, §11.6–7) were verified live **2026-12-02** with bridge add-on **1.5.0** on the same
profile. Source entries: upstream **comm-central** (`mail/components/extensions/`) via searchfox,
fetched 2026-11-29.

| Mark | Meaning |
|------|---------|
| ✅ | Observed live on TB 161 through the proxy — trustworthy for this baseline |
| 🧪 | Exercised only by the stubbed unit tests (`addon/__test__/`) — the shape is what our code assumes |
| 📋 | Documented upstream / relied upon, not verified here (would mutate mail, or unreachable path) |
| 🔎 | Read in the upstream comm-central source (schema or implementation) — stronger than 📋, weaker than ✅ (a release build may lag the tip) |

> Shapes marked ✅ are what the **bridge returns** (`slimFolder`/`slimMessage` map the raw objects).
> They prove which properties exist upstream; they do not claim those are the only ones.

---

## 1. Ids, types and validation

| Id | Type | Evidence |
|----|------|----------|
| Account | **string** — `account1`, `account4`, `account2` | ✅ `/accounts` |
| Identity | **string** — `id1`, `id3` | ✅ `/identities` |
| Folder | **string**, path-derived — `account3://[System]/Trash`, `account2://Trash/zz-check` | ✅ `/folders` |
| Message | **integer** — `2240`, `2211`; **valid only for the current Thunderbird session** | ✅ `/mail/list` |

- **Argument validation is strict and does not coerce.** Passing a number where a string is
  expected fails the call outright:
  `Type error for parameter queryInfo (Error processing accountId: Expected string instead of 4)
  for folders.query.` ✅ — which is why the bridge passes account/identity ids through verbatim and
  converts only message ids (`Number()`, rejecting non-integers loudly).
- **Message ids are per-session.** An id from before a Thunderbird restart resolves to nothing; the
  bridge surfaces that as `messages not found (ids are per-session — re-list them): <id>`. ✅
- **A move re-keys the message id** in the destination folder (per-folder session keys) — re-list
  before touching a message that was just moved. 🔎 (`ext-messages.js` move = copy + delete: the
  destination holds new headers, which carry new session ids; if the source cannot delete, the
  message is *copied* rather than moved) ✅ (live: batch move re-keyed 284→325, 285→326 exactly so)

## 2. `mailAccounts` — `accounts.list`

| Call | Verified | Notes |
|------|----------|-------|
| `accounts.list()` | ✅ | Returns `{ id: string, name, type }`. `type` is `imap` / `none` (Local Folders) / … |

Consequences for the bridge: accounts never carry nested folder trees here. **Folder discovery goes
through `folders.query`** — that path works.

## 3. `mailFolders` — `folders.*`

`folders.query(queryInfo)` accepts exactly these filter keys: `accountId`, `folderId`, `folderName`,
`folderPath`, `hasMessages`, `specialUseFolders`; an unrecognized key is an error, not a silently
ignored filter (that is how Thunderbird's own implementation reports it, and its strictness on
arguments is ✅ above).

| Filter used by the bridge | Verified |
|---------------------------|----------|
| `{}` (all folders, flat list) | ✅ |
| `{ accountId }` | ✅ |
| `{ hasMessages: true }` (empty-folder guard) | ✅ accepted — the guard ran and correctly allowed an empty folder |
| `{ folderId }` (trash-guard fallback) | 🔎 `folderId` is an accepted `queryInfo` key upstream; still **unreached live**: on 161 `messages.get()` headers carry a folder with `specialUse`, so the fallback never runs |

| Call | Verified | Notes |
|------|----------|-------|
| `folders.create(parentId, name)` | ✅ | Returns the new folder: `{ id, accountId, name, path, specialUse: [] }`. Name must not contain `/` |
| `folders.rename(id, name)` | ✅ | The rename API — returns the folder **with a new id** (ids are path-derived). `folders.update` is *not* the rename path: on current Thunderbird it only edits `isFavorite` |
| `folders.delete(id)` | ✅ | Works on Local Folders. Thunderbird moves the deleted folder into Trash, so the folder reappears under `/Trash/…` |
| `folders.delete(id)` on IMAP | 📋 | Broken upstream ([bug 2013929](https://bugzilla.mozilla.org/show_bug.cgi?id=2013929)); the server side often still moves the folder to Trash while Thunderbird reports failure. The bridge maps the opaque `unknown reasons` error to a named cause |
| `folders.markAsRead(id)` | 🔎 | Whole-folder mark-read — the **only native set-level flag** Thunderbird exposes to add-ons (schema: `accountsFolders` permission). Not exercised live (it would mark real mail read) |

Folder object properties relied on: `id`, `accountId` (flat, not nested), `name`, `path`,
`specialUse` (array — `inbox`, `trash`, `junk`, `outbox`, …). ✅
Paths always carry the provider delimiter: Local Folders reads `/Trash`, `/Trash/zz-check`; IMAP
reads `/INBOX`, and a provider-namespaced folder sits under a bracketed namespace, e.g.
`/[System]/Trash`. ✅ (The bridge therefore never derives a parent by slicing at
the last `/` — it strips the folder's own name from its own path, which also survives providers
whose paths carry no `/` at all.)

Two folder-record facts the bridge defends against instead of relying on:

| Fact | Mark | Consequence in the bridge |
|------|------|---------------------------|
| `getSubFolders` may return a flat list without `subFolders`, or ignore `recursive` | 📋 (upstream shape, not verified here) | The subtree for the non-empty delete guard is derived from `path` prefixes, never from a tree walk — a shrunken subtree would let nested mail be deleted |
| A folder record can arrive without `path` | 📋 (defensive; not observed on the baseline) | Rename and delete refuse the call rather than compute a prefix from an empty path, which would match every folder in the account |

## 4. `identities` — `identities.list`

`identities.list(accountId?)` ✅ → `{ id: string, accountId: string, email, name }`. The `id` is what
`OutgoingMessage.identityId` expects; omitting it lets Thunderbird pick the account default.

## 5. `mailMessages` — listing and reading

| Call | Verified | Notes |
|------|----------|-------|
| `messages.list(folderId, { sortType: "date", sortOrder: "descending" })` | ✅ | Returns `{ id, messages }`; `id` is the continuation token, `null` when the whole list already fit |
| `messages.continueList(id)` | ✅ | Accepted — used to reach `offset + limit`; a 185-message folder was paged without error |
| `messages.abortList(id)` | ✅ | Accepted — called once the wanted window is collected, so the server-side list is released |
| `messages.query(queryInfo)` | ✅ | `subject`/`body`/`author`/`recipients`/`folderId`/`accountId` accepted. **Read-state property:** `{ read: false }` is the variant the running build accepts (returned 185 unread); the `{ unread }` fallback in the bridge stayed unused |
| `messages.get(id)` | ✅ | Header object; the bridge reads `id`, `subject`, `author`, `date`, `read`, `flagged`, `new`, `size`, `folder{id,name}`, `folderId` |
| `messages.getFull(id, { decodeContent: true })` | ✅ | Returns an **array** of parts. Containers (`multipart/alternative`) carry `parts` and no `body`; leaves carry a decoded `body` (`text/plain` 3840 chars, `text/html` 17040 chars). `partName` is dotted (`1`, `1.1`, `1.2`); each part has `contentType`, `headers`, `size` |
| `messages.listAttachments(id)` | ✅ + 🔎 | → `MessageAttachment[]` with `name`, `contentType`, `size`, `partName`, `contentDisposition`, `headers`, `type` (TB 153). `partName` is the same dotted MIME part name `getFull` uses and the only key `getAttachmentFile` accepts — there is **no numeric part index** on current Thunderbird (`downloadAttachment`/`partIndex` are the superseded TB 115-era API). Added TB 88 (docs@webext-docs `release-mv2`). **Live on 161 (add-on 1.5.0, 2026-12-02):** a 500 KB attachment reported `{name, size: 500000, contentType, partName: "1.2"}` — `size` **is the decoded size** (§11.6 answered); a message with no attachments returns `[]` |
| `messages.getAttachmentFile(id, partName)` | ✅ + 🔎 | → DOM `File`. Added TB 88 (docs@`release-mv2`); `partName` is its only key — `downloadAttachment`/`partIndex` exist on **no current branch** (absent from `esr-mv2` and the tip schema). **Live on 161 (add-on 1.5.0): byte-exact round-trip** — sent a 500 KB random file to self, downloaded it through the proxy, `cmp`/`sha256` identical to the source; the `arrayBuffer()` → base64 → proxy-decode chain loses nothing |

Upstream's other `MessageAttachment` properties (`contentDisposition`, `headers`, `type`,
`contentId`) stay out of the agent-face manifest — the four fields the download route consumes
are `name`, `size`, `contentType`, `partName`.

Message header properties relied on: `id`, `subject`, `author`, `date`, `read`, **`flagged`** (the
agent face calls it `starred`), `new`, `size`, `folder{id,name}`, `folderId`. ✅

## 6. `mailMessages` — mutation

Entries below carry live marks from the 2026-11-28 feature-set run (`report.md`) plus 🔎 source
verification of the upstream schema and implementation.

| Call | Verified | Notes |
|------|----------|-------|
| `messages.update(id, { read, flagged, tags })` | ✅ | Live on 161 (`read`, `tags`; unknown fields are refused proxy-side before dispatch). `tags: []` clears tags. Property name is `flagged`, not `starred` |
| `messages.update(id, { junk })` | ✅ + 🔎 | Live on 161 (`junk:true` marked the message; the bridge then moved it to the junk folder). Schema: `junk` is an accepted `MessageProperties` property ("Only supported in `messages.update`"); the implementation sets the junk score via `setJunkScoreForMessages` — it does **not** move the message, the bridge's explicit move to the junk folder is what files it |
| `messages.move([ids], folderId)` | ✅ + 🔎 | Live on 161: 2-id cross-account move, ids re-keyed exactly as documented. Schema confirms the native id-array batch. Slow on rate-limited IMAP providers (~20-60 s measured), and a proxy `504` does not mean the move failed |
| `messages.delete([ids], { deletePermanently: false })` | ✅ + 🔎 | Live on 161: batch trash, and delete from a Trash-specialUse folder refused with `already in the Trash`. Schema: default `false` moves to the trash folder **"honoring the account's deletion behavior settings"** — the never-destroy rule therefore also assumes the account's delete behavior is trash-based, which the bridge's own Trash guard double-checks |
| `messages.sendMessage(outgoing, { mode: "sendNow" })` | 🔎 + ❌ live | Schema: gated by the **`messages.send`** permission; `mode` ∈ `default`/`sendNow`/`sendLater`; resolves to `{ mode, headerMessageId?, messages: [...] }` (`messages` = fcc copies), not a bare header; `NewMessageDetails.identityId` is the identity id string (needs `accountsRead`). **Live on 161 (add-on 1.4.4): still stripped even with `messages.send` declared** — the manifest
validator accepts the permission (the xpi installs and connects), but only the compose-window
fallback delivers: two self-addressed sends arrived in Inbox + Sent, answering `{ sent: true,
message: {} }` (the schema path would return a header copy). The bridge falls back to
`compose.beginNew` + `compose.sendMessage` when the function is missing; empty `cc`/`bcc` arrays
stay omitted because Thunderbird's handling of `[]` is unspecified |
| `messages.saveMessage(outgoing)` | ✅ + 🔎 | Works live on 161 with `messages.save` declared. Schema: `mode` ∈ `draft`/`template` (default `draft`), same `{ messages: [...] }` return |
| `NewMessageDetails.attachments` (`sendMessage`/`saveMessage`) | ✅ (`saveMessage`) + 🔎 | Array of `compose.FileAttachment` = `{file?: DOM File, name?}` — the old data-URL shape is gone (three-way agreement: docs `release-mv2`, `esr-mv2`, tip `compose.json`). The bridge maps the agent-face `{name, contentType?, data (base64)}` to `File` objects. **Live on 161 (add-on 1.5.0): `saveMessage` with a `File` produced a real attachment** — the draft carried `draft-att.bin` (part 1.2), downloaded byte-identical. The `sendMessage` half stays unexercised on this baseline (the function is stripped, §6 send row) |
| `ComposeDetails.attachments` (compose fallback) | ✅ + 🔎 | Honoured in the `begin*` functions since TB 82 (docs@`release-mv2`), same `FileAttachment` shape. **Live on 161 (add-on 1.5.0): the fallback send (the live send path on this baseline) delivered a self-addressed mail with the attachment intact** — arrived in Inbox, downloadable via the manifest; EC-7 did not trigger |

## 7. `mailBulk` — this repository's own experiment API

Not upstream: the one operation the bridge implements outside the permission-gated WebExtension
APIs, because there is **no set-level update for a selection of messages** (whole-folder
`folders.markAsRead` being the only native exception).

| Surface | Verified | Notes |
|---------|----------|-------|
| `mailBulk.markMessages({ messageIds: int[], read?, flagged? })` → `{ updated, missing }` | ✅ | Live on 161: a valid id returned `{"updated": 1}`; a stale id returned `messages not found (ids are per-session — re-list them): 987654` and marked nothing |
| `context.extension.messageManager.get(id)` → `nsIMsgMsgHdr` | ✅ | The same session-id → header lookup `messages.update` performs, which is why `/mail/mark` needs no folder |
| `nsIMsgFolder.markMessagesRead(headers, bool)` / `.markMessagesFlagged(headers, bool)` | ✅ | One set-level call per folder holding the messages — the calls Thunderbird's own UI uses. Never one call per message |

Fails closed: every id resolves before anything is marked; a single unknown id marks nothing and is
named in the error.

## 8. Add-on plumbing

| Surface | Verified | Notes |
|---------|----------|-------|
| `browser.storage.local` + `storage.onChanged` | ✅ | Settings (proxy URL, add-on token, response secret, `commandTimeoutSec`) live here; a saved change re-registers the bridge without a restart |
| `browser.browserAction.setBadgeText/BackgroundColor` | ✅ | MV2 `browser_action`; badge shows bridge state |
| `browser.runtime.getManifest()` / `getBrowserInfo()` | ✅ | Reported to the proxy through `POST /addon/hello` (`addonVersion`, `thunderbird`) |
| `crypto.subtle` HMAC-SHA256 | ✅ | Verifies `X-Proxy-Proof` on every add-on-face response before any command is executed |

## 9. Permissions ↔ API

Manifest declares: `accountsRead`, `accountsFolders`, `messagesRead`, `messagesUpdate`,
`messagesMove`, `messagesDelete`, `messages.save`, `messages.send`, `compose`, `compose.send`,
`storage`.

| Function | Needs | Verified |
|----------|-------|----------|
| `accounts.list` | `accountsRead` | ✅ |
| `folders.create` / `folders.rename` / `folders.delete` / `folders.markAsRead` | `accountsFolders` (plus `accountsRead`; `folders.delete` also `messagesDelete`) | ✅ |
| `messages.list/get/getFull/query` | `messagesRead` | ✅ |
| `messages.update`, `messages.move` | `messagesUpdate`, `messagesMove` | 🧪 (permissions per upstream schema) |
| `messages.delete` | `messagesDelete` | 🧪 (permission per upstream schema) |
| `messages.saveMessage` | `messages.save` | ✅ (drafts work live on 161; permission matches the upstream schema) |
| `messages.sendMessage` | **`messages.send`** (upstream `schemas/messages.json`) — `compose`+`compose.send` do **not** unlock it; and on 161 the function stays stripped **even with `messages.send` declared and accepted** — the compose-window fallback is what sends on this baseline | 🔎 + ❌ live |
| `compose.beginNew` + `compose.sendMessage(tabId, { mode: "sendNow" })` | `compose` + `compose.send` | ✅ (the 1.0.0 send path, re-verified live on 161 with 1.4.4 — two self-addressed sends delivered to Inbox + Sent; the compose window flashes open and closes itself) |

Failure mode worth remembering: an ungranted function is **silently stripped** from `browser.*`
rather than throwing on grant, so the symptom is `browser.folders.create is not a function`. Rebuild
*and* reinstall — reloading an old build does not pick up a newly declared permission.

Two more that shape the bridge's send path:

- **Older builds' manifest validator rejects the literal `messages.send` permission string** — 📋.
  The compose-window fallback therefore stays: the permission cannot be declared on every build the
  add-on runs on.
- **`compose.beginNew` `body` is a plain string** — 🔎: the docs describe a
  `{ format, plainText, html }` object, the runtime schema accepts only a string, so the bridge sends
  `String(...)` (the send itself is ✅ on the row above).

## 10. Re-verifying this document

The live entries came from read-only and self-cleaning calls; run them the same way to refresh the
document (from a container, the host proxy is `host.docker.internal:8090`):

```bash
PROXY=http://host.docker.internal:8090
AUTH="Authorization: Bearer $(cat secrets/thunderbird-proxy-token.txt)"
CT="Content-Type: application/json"
enc(){ python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe=''))" "$1"; }

curl -s -H "$AUTH" "$PROXY/status"                                    # add-on + Thunderbird version
curl -s -H "$AUTH" "$PROXY/accounts"                                  # id types
curl -s -H "$AUTH" "$PROXY/identities"
curl -s -H "$AUTH" "$PROXY/folders?account=<accountId>"              # path/specialUse shapes
curl -s -H "$AUTH" "$PROXY/mail/list?account=<accountId>&folder=INBOX&limit=3"
curl -s -H "$AUTH" "$PROXY/mail/<id>"                                 # parts + decodeContent + attachment manifest
curl -s -H "$AUTH" "$PROXY/mail/<id>/attachments/<partName>" -o /tmp/dl.bin   # raw bytes; cmp against a known source
curl -s -H "$AUTH" -H "$CT" -X POST "$PROXY/mail/mark" -d '{"ids":[987654],"read":true}'   # stale id → 502 naming it

# Self-cleaning rename-guard check (Local Folders): create two, collide, delete both.
curl -s -H "$AUTH" -H "$CT" -X POST "$PROXY/folders" -d '{"name":"zz-check-a","parentFolderId":"account2://"}'
curl -s -H "$AUTH" -H "$CT" -X POST "$PROXY/folders" -d '{"name":"zz-check-b","parentFolderId":"account2://"}'
curl -s -o /dev/null -w "%{http_code}\n" -H "$AUTH" -H "$CT" \
  -X PATCH "$PROXY/folders/$(enc 'account2://zz-check-b')" -d '{"name":"zz-check-a"}'   # expect 502
curl -s -X DELETE -H "$AUTH" "$PROXY/folders/$(enc 'account2://zz-check-a')"
curl -s -X DELETE -H "$AUTH" "$PROXY/folders/$(enc 'account2://zz-check-b')"
```

Deleting folders leaves them in Trash (Thunderbird behavior) and the proxy will not purge anything —
clean up in the UI.

## 11. Open questions

1. `folders.query({ folderId })` — **answered 🔎**: `folderId` is an accepted `queryInfo` key in the
   upstream schema. The bridge's trash-guard fallback stays unreached on 161 (headers carry
   `specialUse` directly), but the key is real.
2. `messages.update({ junk })` — **answered 🔎**: accepted (`MessageProperties.junk`, only supported
   in `update`); it sets the junk score without moving the message.
3. `accounts.list(true)` sub-folders — the `includeSubFolders` parameter still exists upstream and
   populates `rootFolder.subFolders` (and the MV2-deprecated `folders` property); the live no-op on
   161 was measured against our `slimAccount`, which reads none of those. Removed from the bridge
   surface (finding 10) — folder discovery stays on `folders.query`.
4. `OutgoingMessage.identityId` — **answered 🔎**: a string identity id (as handed out by
   `identities.list`), needs `accountsRead`. Live send remains unexercised for this document's runs;
   the fallback path passes the same id to `compose.beginNew`.
5. `messages.query` `hasAttachments` filter — **answered 🔎**: exists **at comm-central tip only**
   (range-aware `hasAttachments`), absent from the release-train docs — newer than the baseline, so
   `/mail/list` marking stays out of scope. Re-check live when the filter reaches a release.
6. `listAttachments` `size` = decoded bytes? — **answered ✅**: live on 161 (add-on 1.5.0) a
   500 000-byte source file was reported as `size: 500000` — decoded bytes, so the proxy's cap
   means real bytes on both sides.
7. Attachment live round-trips — **answered ✅ (2026-12-02, add-on 1.5.0, TB 161)**: manifest of a
   known message ✅; `curl -o` + `cmp` byte-exact download ✅; send-with-attachment via the compose
   fallback ✅; draft-with-attachment ✅. Test mail was moved to Trash afterwards (never purged).
   `hasAttachments` (tip-only filter) stays unprobed — the proxy's query surface does not expose it.
8. Upstream sanitisation of outgoing attachment `name`/`contentType` in MIME headers — the proxy
   refuses control characters and values over 255 characters on both faces (send/draft validation;
   the download response's reflected `Content-Type` falls back to `application/octet-stream`), so
   the injection class never leaves the proxy. Whether Thunderbird further constrains
   printable-but-unusual names (`../`, 255 chars) in `Content-Disposition` is unverified —
   cosmetic once the dangerous class is refused proxy-side.
