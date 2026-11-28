# Thunderbird API surface used by the bridge add-on

This is **this repository's own record of the upstream API** the bridge calls. It exists because
Thunderbird ships no machine-readable spec that the add-on could be built against: the schemas are
in the application, the docs describe behavior loosely, and several details that matter here had to
be settled empirically (account ids are strings, not integers; argument validation is strict; the
per-session nature of message ids). Every claim below carries how it was established.

Baseline for all live entries: **Thunderbird 161.0**, bridge add-on **1.4.2**, MV2 background page,
run 2026-11-28 against a live profile (IMAP accounts plus Local Folders).

| Mark | Meaning |
|------|---------|
| ✅ | Observed live on TB 161 through the proxy — trustworthy for this baseline |
| 🧪 | Exercised only by the stubbed unit tests (`addon/__test__/`) — the shape is what our code assumes |
| 📋 | Documented upstream / relied upon, not verified here (would mutate mail, or unreachable path) |

> Shapes marked ✅ are what the **bridge returns** (`slimAccount`/`slimFolder`/`slimMessage` map the
> raw objects). They prove which properties exist upstream; they do not claim those are the only ones.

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
  before touching a message that was just moved. 📋

## 2. `mailAccounts` — `accounts.list`

| Call | Verified | Notes |
|------|----------|-------|
| `accounts.list()` | ✅ | Returns `{ id: string, name, type }`. `type` is `imap` / `none` (Local Folders) / … |
| `accounts.list(true)` | ✅ | **No observable difference.** `GET /accounts` and `GET /accounts?includeSubFolders=true` returned byte-identical bodies; no `subFolders` and no `key` property came back at all |

Consequences for the bridge: `slimAccount`'s `key` and `subFolders` fields are always `undefined` on
this baseline, and the agent-facing `?includeSubFolders=` parameter is a knob with no effect.
**Folder discovery goes through `folders.query`** — that path works. See `review.md` item 10.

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
| `{ folderId }` (trash-guard fallback) | 📋 **unverified live**: on 161 `messages.get()` headers carry a folder with `specialUse`, so the fallback never runs and this call is never reached |

| Call | Verified | Notes |
|------|----------|-------|
| `folders.create(parentId, name)` | ✅ | Returns the new folder: `{ id, accountId, name, path, specialUse: [] }`. Name must not contain `/` |
| `folders.rename(id, name)` | ✅ | The rename API — returns the folder **with a new id** (ids are path-derived). `folders.update` is *not* the rename path: on current Thunderbird it only edits `isFavorite` |
| `folders.delete(id)` | ✅ | Works on Local Folders. Thunderbird moves the deleted folder into Trash, so the folder reappears under `/Trash/…` |
| `folders.delete(id)` on IMAP | 📋 | Broken upstream ([bug 2013929](https://bugzilla.mozilla.org/show_bug.cgi?id=2013929)); the server side often still moves the folder to Trash while Thunderbird reports failure. The bridge maps the opaque `unknown reasons` error to a named cause |
| `folders.markAsRead(id)` | 📋 | Whole-folder mark-read — the **only native set-level flag** Thunderbird exposes to add-ons. Not exercised here (it would mark real mail read) |

Folder object properties relied on: `id`, `accountId` (flat, not nested), `name`, `path`,
`specialUse` (array — `inbox`, `trash`, `junk`, `outbox`, …). ✅
Paths always carry the provider delimiter: Local Folders reads `/Trash`, `/Trash/zz-check`; IMAP
reads `/INBOX`, and a provider-namespaced folder sits under a bracketed namespace, e.g.
`/[System]/Trash`. ✅ (The bridge therefore never derives a parent by slicing at
the last `/` — it strips the folder's own name from its own path, which also survives providers
whose paths carry no `/` at all.)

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

Message header properties relied on: `id`, `subject`, `author`, `date`, `read`, **`flagged`** (the
agent face calls it `starred`), `new`, `size`, `folder{id,name}`, `folderId`. ✅

## 6. `mailMessages` — mutation

Nothing in this section was exercised in the live run: each call either changes mail state or needs
mail in a state this profile did not have. Treat them as 🧪/📋 until a live pass covers them.

| Call | Verified | Notes |
|------|----------|-------|
| `messages.update(id, { read, flagged, tags })` | 🧪 | `tags: []` clears tags. Property name is `flagged`, not `starred` |
| `messages.update(id, { junk })` | 📋 | **Open question** — whether `junk` is an accepted property on 161. The bridge sends it together with the other properties, so an unsupported `junk` fails the whole call (see `review.md`) |
| `messages.move([ids], folderId)` | 📋 | Native id-array batch. Re-keys ids in the destination; slow on rate-limited IMAP providers (~20-60 s measured), and a proxy `504` does not mean the move failed |
| `messages.delete([ids], { deletePermanently: false })` | 📋 | The never-destroy rule depends on this option being honored; a message already in a `trash`-specialUse folder would otherwise be purged |
| `messages.sendMessage(outgoing, { mode: "sendNow" })` | 📋 | `OutgoingMessage`: `to`/`cc`/`bcc` (arrays), `subject`, `plainTextBody` + `isPlainText: true`, or `body` + `isPlainText: false` for HTML-only, optional `identityId`. Resolves to `{ messages: [...] }`, not a bare header. Empty `cc`/`bcc` arrays are omitted by the bridge because Thunderbird's handling of `[]` is unspecified |
| `messages.saveMessage(outgoing)` | 📋 | Same shape, saved to the identity's Drafts |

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
`messagesMove`, `messagesDelete`, `messages.save`, `compose`, `compose.send`, `storage`.

| Function | Needs | Verified |
|----------|-------|----------|
| `accounts.list` | `accountsRead` | ✅ |
| `folders.create` / `folders.rename` / `folders.delete` / `folders.markAsRead` | `accountsFolders` (plus `accountsRead`; `folders.delete` also `messagesDelete`) | ✅ |
| `messages.list/get/getFull/query` | `messagesRead` | ✅ |
| `messages.update`, `messages.move` | `messagesUpdate`, `messagesMove` | 🧪 |
| `messages.delete` | `messagesDelete` | 🧪 |
| `messages.saveMessage` | `messages.save` | 🧪 |
| `messages.sendMessage` | `compose` + `compose.send` — **there is no `messages.send` permission**, despite what the docs claim | 📋 |

Failure mode worth remembering: an ungranted function is **silently stripped** from `browser.*`
rather than throwing on grant, so the symptom is `browser.folders.create is not a function`. Rebuild
*and* reinstall — reloading an old build does not pick up a newly declared permission.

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
curl -s -H "$AUTH" "$PROXY/mail/<id>"                                 # parts + decodeContent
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

1. `folders.query({ folderId })` — is `folderId` the accepted key on 161? The bridge's trash-guard
   fallback depends on it and no live path reaches it.
2. `messages.update({ junk })` — accepted property, or does it reject the whole property set?
3. `accounts.list(true)` sub-folders — renamed, moved, or gone? The bridge's `?includeSubFolders=`
   is currently a no-op (item 10 in `review.md`).
4. `OutgoingMessage.identityId` — string `"id3"` is what `identities.list` hands out; sending has
   never been exercised from this document's runs.
