// Unit tests for the add-on command dispatcher: node --test addon/__test__/.
// commands.js is a plain script (no modules), so it runs in a vm context
// with a stubbed `browser` and the handlers are read back out of it.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createContext, runInContext } from "node:vm";

const source = readFileSync(new URL("../commands.js", import.meta.url), "utf8");

// commands.js runs in a browser page where atob/btoa/File are globals; a bare
// vm context has only the ECMAScript builtins, so the host realm's are handed in.
function load(stub) {
  const context = createContext({ browser: stub, atob, btoa, File });
  runInContext(source, context);
  return runInContext("ProxyCommands", context);
}

// folders.query stub that only accepts the documented filter keys and matches
// on them — an unknown key throws the way Thunderbird throws.
const QUERY_KEYS = ["accountId", "folderId", "folderName", "folderPath", "hasMessages", "specialUseFolders"];
function strictFolderQuery(all) {
  return async (filter = {}) => {
    const invalid = Object.keys(filter).filter((key) => !QUERY_KEYS.includes(key));
    if (invalid.length) throw new Error(`An invalid '${invalid[0]}' property was supplied`);
    if (filter.hasMessages) return all.filter((f) => f.hasMessages);
    if (filter.folderId !== undefined) return all.filter((f) => f.id === filter.folderId);
    return all;
  };
}

test("the dispatcher handles exactly the proxy's closed command set", async () => {
  // The same list tests/command-set.json pins against whitelist.COMMANDS — the
  // two sides are only guaranteed equal while both are checked against it.
  const handlers = Object.keys(load({}).handlers).sort();
  const expected = JSON.parse(readFileSync(new URL("../../tests/command-set.json", import.meta.url), "utf8")).sort();
  assert.deepEqual(handlers, expected);
});

test("the dispatcher refuses inherited Object.prototype names as commands", async () => {
  // The closed-set guarantee is own-property, not truthiness: `handlers[name]`
  // also resolves inherited members, and `constructor`/`toString` were "accepted".
  const commands = load({});
  for (const name of ["constructor", "toString"]) {
    await assert.rejects(async () => commands.run(name, {}), new RegExp(`unknown command: ${name}`));
  }
});

test("account and identity ids are passed through verbatim (Thunderbird's are strings)", async () => {
  // Live on TB 161: /accounts hands out "account4", /identities "id3", and
  // folders.query rejects a number with "Expected string instead of 4" — a
  // Number() conversion here would break the locators that actually work.
  const seen = [];
  const commands = load({
    identities: { list: async (accountId) => { seen.push(accountId); return []; } },
    folders: { query: async (filter) => { seen.push(filter.accountId); return []; } },
    messages: {
      query: async (query) => { seen.push(query.accountId); return { messages: [], id: null }; },
      sendMessage: async (details) => { seen.push(details.identityId); return { messages: [] }; },
    },
  });
  await commands.run("folders.list", { account: "account4" });
  await commands.run("identities.list", { account: "account4" });
  await commands.run("messages.search", { account: "account4", subject: "hi" });
  await commands.run("message.send", { to: ["a@b.c"], subject: "s", body: "t", identityId: "id3" });
  assert.deepEqual(seen, ["account4", "account4", "account4", "id3"]);
  // No identity requested must mean no identityId sent at all.
  await commands.run("message.send", { to: ["a@b.c"], subject: "s", body: "t" });
  assert.equal(seen[4], undefined);
});

test("accounts.list calls browser.accounts.list with no argument", async () => {
  const calls = [];
  const commands = load({ accounts: { list: async (...args) => { calls.push(args); return []; } } });
  await commands.run("accounts.list", {});
  assert.deepEqual(calls, [[]]);
});

test("message.send omits empty cc/bcc arrays (only non-empty recipients are sent)", async () => {
  const sent = [];
  const commands = load({
    messages: { sendMessage: async (details) => { sent.push(details); return { messages: [] }; } },
  });
  await commands.run("message.send", { to: ["a@b.c"], cc: [], bcc: [], subject: "s", body: "t" });
  await commands.run("message.send", { to: ["a@b.c"], cc: ["c@d.e"], subject: "s", body: "t" });
  assert.deepEqual(sent[0].to, ["a@b.c"]);
  assert.equal("cc" in sent[0], false);
  assert.equal("bcc" in sent[0], false);
  assert.deepEqual(sent[1].cc, ["c@d.e"]);
});

test("message.send falls back to the compose window when messages.sendMessage is stripped", async () => {
  // TB gates messages.sendMessage behind the "messages.send" permission and
  // silently strips it without one — the send must still work via
  // compose.beginNew + compose.sendMessage (gated by compose + compose.send).
  const sent = [];
  const commands = load({
    messages: {},
    compose: {
      beginNew: async (mode, details) => { sent.push(details); return { id: 7 }; },
      sendMessage: async (tabId, options) => { sent.push({ tabId, options }); },
    },
  });
  const result = await commands.run("message.send", { to: ["a@b.c"], cc: [], subject: "s", body: "t", identityId: "id3" });
  assert.deepEqual(sent[0].to, ["a@b.c"]);
  assert.equal("cc" in sent[0], false);
  assert.equal(sent[0].body, "t");
  assert.equal(sent[0].identityId, "id3");
  assert.equal(sent[1].tabId, 7);
  assert.equal(sent[1].options.mode, "sendNow");
  assert.equal(result.sent, true);
  assert.equal(Object.keys(result.message).length, 0);
});

test("message.draft omits empty cc/bcc arrays (saveMessage never sees cc: [])", async () => {
  let saved = null;
  const commands = load({
    messages: { saveMessage: async (details) => { saved = details; return { messages: [] }; } },
  });
  await commands.run("message.draft", { to: ["a@b.c"], cc: [], bcc: [], subject: "s", body: "t" });
  assert.deepEqual(saved.to, ["a@b.c"]);
  assert.equal("cc" in saved, false);
  assert.equal("bcc" in saved, false);
});

test("message.get adds the attachment manifest from listAttachments", async () => {
  const commands = load({
    messages: {
      get: async () => ({ id: 7, subject: "s", folder: { id: "acc1/INBOX", name: "Inbox" } }),
      getFull: async () => ({ parts: [{ partName: "1", contentType: "text/plain", body: "hi" }] }),
      listAttachments: async () => [
        // Upstream carries more (contentDisposition, headers, type) — the
        // agent face is the four fields the download route needs.
        { name: "report.pdf", size: 1234, contentType: "application/pdf", partName: "2", contentDisposition: "attachment" },
      ],
    },
  });
  const result = await commands.run("message.get", { message_id: "7" });
  assert.deepEqual(JSON.parse(JSON.stringify(result.attachments)), [
    { name: "report.pdf", size: 1234, contentType: "application/pdf", partName: "2" },
  ]);
  assert.equal(result.header.id, 7); // pre-existing fields unchanged
  assert.equal(result.parts[0].partName, "1");
});

test("message.get reports an empty attachments list for a message without any", async () => {
  const commands = load({
    messages: {
      get: async () => ({ id: 7, folder: { id: "acc1/INBOX", name: "Inbox" } }),
      getFull: async () => ({ parts: [] }),
      listAttachments: async () => [],
    },
  });
  const result = await commands.run("message.get", { message_id: "7" });
  assert.deepEqual(JSON.parse(JSON.stringify(result.attachments)), []);
});

test("message.get keeps header and parts when listAttachments throws", async () => {
  // The manifest is additive — losing the whole read to a failing attachment
  // listing would break the promise that pre-existing fields are unchanged.
  const commands = load({
    messages: {
      get: async () => ({ id: 7, folder: { id: "acc1/INBOX", name: "Inbox" } }),
      getFull: async () => ({ parts: [{ partName: "1", body: "hi" }] }),
      listAttachments: async () => {
        throw new Error("message is not cached");
      },
    },
  });
  const result = await commands.run("message.get", { message_id: "7" });
  assert.equal(result.header.id, 7);
  assert.equal(result.parts[0].partName, "1");
  assert.deepEqual(JSON.parse(JSON.stringify(result.attachments)), []);
});

test("message.attachment returns base64 bytes with the manifest content type", async () => {
  const original = new Uint8Array([0, 1, 253, 254, 255]);
  const fetched = [];
  const commands = load({
    messages: {
      listAttachments: async () => [{ name: "x.bin", size: 5, contentType: "application/octet-stream", partName: "1.2" }],
      getAttachmentFile: async (id, partName) => {
        fetched.push([id, partName]);
        return new File([original], "x.bin", { type: "application/octet-stream" });
      },
    },
  });
  const result = await commands.run("message.attachment", { message_id: "7", part_name: "1.2", maxBytes: 1000 });
  assert.deepEqual(fetched, [[7, "1.2"]]);
  assert.equal(result.contentType, "application/octet-stream");
  assert.deepEqual([...Buffer.from(result.data, "base64")], [...original]); // byte-exact over the wire
});

test("message.attachment refuses an unknown part naming it, without fetching", async () => {
  let fetched = false;
  const commands = load({
    messages: {
      listAttachments: async () => [{ name: "a", partName: "1" }],
      getAttachmentFile: async () => { fetched = true; },
    },
  });
  await assert.rejects(
    () => commands.run("message.attachment", { message_id: "7", part_name: "9", maxBytes: 1000 }),
    /attachment not found: part 9/,
  );
  assert.equal(fetched, false);
});

test("message.attachment refuses an over-cap attachment before fetching it", async () => {
  let fetched = false;
  const commands = load({
    messages: {
      listAttachments: async () => [{ name: "big.zip", size: 5000, contentType: "application/zip", partName: "1" }],
      getAttachmentFile: async () => { fetched = true; },
    },
  });
  await assert.rejects(
    () => commands.run("message.attachment", { message_id: "7", part_name: "1", maxBytes: 1000 }),
    /big\.zip.*5000 bytes, over the 1000-byte ATTACHMENT_MAX_BYTES cap/,
  );
  assert.equal(fetched, false); // nothing oversized ever enters the queue
});

test("message.attachment fetches an attachment whose size is exactly the cap", async () => {
  const fetched = [];
  const commands = load({
    messages: {
      listAttachments: async () => [{ name: "at-cap.bin", size: 100, contentType: "text/plain", partName: "1" }],
      getAttachmentFile: async (id, partName) => {
        fetched.push(partName);
        return new File(["x".repeat(100)], "at-cap.bin", { type: "text/plain" });
      },
    },
  });
  const result = await commands.run("message.attachment", { message_id: "7", part_name: "1", maxBytes: 100 });
  assert.deepEqual(fetched, ["1"]); // the cap is inclusive: at the cap is not over it
  assert.deepEqual([...Buffer.from(result.data, "base64")], [..."x".repeat(100)].map((c) => c.charCodeAt(0)));
});

test("message.send builds File attachments into NewMessageDetails.attachments", async () => {
  let sent = null;
  const commands = load({
    messages: { sendMessage: async (details) => { sent = details; return { messages: [] }; } },
  });
  const b64 = Buffer.from("hello").toString("base64");
  await commands.run("message.send", {
    to: ["a@b.c"], subject: "s", body: "t",
    attachments: [{ name: "note.txt", contentType: "text/plain", data: b64 }],
  });
  assert.equal(sent.attachments.length, 1);
  assert.equal(sent.attachments[0].name, "note.txt");
  assert.equal(sent.attachments[0].file.name, "note.txt");
  assert.equal(sent.attachments[0].file.type, "text/plain");
  assert.equal(Buffer.from(await sent.attachments[0].file.arrayBuffer()).toString(), "hello");
});

test("send/draft without attachments carry no attachments key at all (behaviour unchanged)", async () => {
  const seen = [];
  const commands = load({
    messages: {
      sendMessage: async (details) => { seen.push(details); return { messages: [] }; },
      saveMessage: async (details) => { seen.push(details); return { messages: [] }; },
    },
  });
  await commands.run("message.send", { to: ["a@b.c"], subject: "s", body: "t", attachments: [] });
  await commands.run("message.draft", { to: ["a@b.c"], subject: "s", body: "t" });
  assert.equal("attachments" in seen[0], false); // [] ≡ absent (EC-8)
  assert.equal("attachments" in seen[1], false);
});

test("message.draft builds File attachments into saveMessage details", async () => {
  let saved = null;
  const commands = load({
    messages: { saveMessage: async (details) => { saved = details; return { messages: [] }; } },
  });
  await commands.run("message.draft", {
    to: ["a@b.c"], subject: "s", body: "t",
    attachments: [{ name: "x.bin", data: Buffer.from([1, 2, 3]).toString("base64") }],
  });
  assert.equal(saved.attachments[0].name, "x.bin");
  assert.equal(saved.attachments[0].file.type, "application/octet-stream"); // defaulted
  assert.deepEqual([...new Uint8Array(await saved.attachments[0].file.arrayBuffer())], [1, 2, 3]);
});

test("compose-window fallback carries attachments on ComposeDetails", async () => {
  const seen = [];
  const commands = load({
    messages: {},
    compose: {
      beginNew: async (mode, details) => { seen.push(details); return { id: 7 }; },
      sendMessage: async () => {},
    },
  });
  await commands.run("message.send", {
    to: ["a@b.c"], subject: "s", body: "t",
    attachments: [{ name: "note.txt", data: Buffer.from("hi").toString("base64") }],
  });
  assert.equal(seen[0].attachments.length, 1);
  assert.equal(seen[0].attachments[0].name, "note.txt");
  assert.equal(Buffer.from(await seen[0].attachments[0].file.arrayBuffer()).toString(), "hi");
});

test("message.update passes an empty tags array through (clears tags)", async () => {
  let updated = null;
  const commands = load({
    messages: { update: async (id, properties) => { updated = { id, properties }; } },
  });
  await commands.run("message.update", { message_id: "42", tags: [] });
  // Objects built inside the vm context carry that realm's prototypes —
  // round-trip through JSON before comparing.
  assert.deepEqual(JSON.parse(JSON.stringify(updated)), { id: 42, properties: { tags: [] } });
});

test("folders.create creates under the resolved parent folder", async () => {
  const calls = [];
  const commands = load({
    folders: {
      create: async (parentId, name) => { calls.push([parentId, name]); return { id: `${parentId}/News`, name }; },
      query: async () => [{ id: "acc1/INBOX", name: "Inbox", path: "/INBOX" }],
    },
  });
  await commands.run("folders.create", { folderId: "acc1", name: "Newsletter" });
  await commands.run("folders.create", { account: "acc1", folder: "INBOX", name: "Newsletter" });
  assert.deepEqual(calls, [["acc1", "Newsletter"], ["acc1/INBOX", "Newsletter"]]);
});

test("folder lookup prefers an exact name/path match over a case-insensitive one", async () => {
  const calls = [];
  const commands = load({
    folders: {
      create: async (parentId, name) => { calls.push(parentId); return { id: parentId, name }; },
      query: async () => [
        { id: "acc1/lo", name: "inbox", path: "/lo" },
        { id: "acc1/INBOX", name: "INBOX", path: "/INBOX" },
      ],
    },
  });
  await commands.run("folders.create", { account: "acc1", folder: "INBOX", name: "x" }); // exact name
  await commands.run("folders.create", { account: "acc1", folder: "/lo", name: "x" }); // exact path
  await commands.run("folders.create", { account: "acc1", folder: "Inbox", name: "x" }); // case-insensitive
  assert.deepEqual(calls, ["acc1/INBOX", "acc1/lo", "acc1/lo"]);
});

test("folders.markRead resolves the locator and calls folders.markAsRead once", async () => {
  const calls = [];
  const commands = load({
    folders: {
      markAsRead: async (id) => { calls.push(id); },
      query: async () => [{ id: "acc1/INBOX", name: "Inbox", path: "/INBOX" }],
    },
  });
  await commands.run("folders.markRead", { folderId: "acc1/INBOX" });
  await commands.run("folders.markRead", { account: "acc1", folder: "INBOX" });
  assert.deepEqual(calls, ["acc1/INBOX", "acc1/INBOX"]);
});

test("folders.update renames through browser.folders.rename", async () => {
  const calls = [];
  const seen = [];
  const commands = load({
    folders: {
      query: async (filter) => { seen.push(filter); return [{ id: "acc1/News", accountId: "acc1", name: "News", path: "/News" }]; },
      rename: async (id, newName) => { calls.push([id, newName]); return { id, name: newName }; },
    },
  });
  const result = await commands.run("folders.update", { folder_id: "acc1/News", name: "Archive" });
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [["acc1/News", "Archive"]]);
  assert.equal(JSON.parse(JSON.stringify(result)).folder.name, "Archive");
  assert.deepEqual(JSON.parse(JSON.stringify(seen)), [{}]); // the pre-check queries all folders
});

test("folders.update reports a clear error when the folder entry has no path", async () => {
  let renamed = false;
  const commands = load({
    folders: {
      query: async () => [{ id: "acc1/News", name: "News" }], // no path — no parent to compare against
      rename: async () => { renamed = true; },
    },
  });
  await assert.rejects(() => commands.run("folders.update", { folder_id: "acc1/News", name: "X" }), /folder not found: acc1\/News/);
  assert.equal(renamed, false);
});

test("folder lookup tolerates entries without name or path", async () => {
  const calls = [];
  const commands = load({
    folders: {
      create: async (parentId, name) => { calls.push(parentId); return { id: parentId, name }; },
      query: async () => [
        { id: "acc1/anon" }, // neither name nor path — must not throw, must not match
        { id: "acc1/INBOX", name: "Inbox", path: "/INBOX" },
      ],
    },
  });
  await commands.run("folders.create", { account: "acc1", folder: "inbox", name: "x" });
  assert.deepEqual(calls, ["acc1/INBOX"]);
});

test("folders.update refuses a rename onto an existing sibling (would hang Thunderbird)", async () => {
  let renamed = false;
  const seen = [];
  const commands = load({
    folders: {
      query: async (filter) => {
        seen.push(filter);
        return [
          { id: "acc1/News", accountId: "acc1", name: "News", path: "/News" },
          { id: "acc1/Archive", accountId: "acc1", name: "Archive", path: "/Archive" },
          { id: "acc2/Archive", accountId: "acc2", name: "Archive", path: "/Archive" }, // other account, no clash
        ];
      },
      rename: async () => { renamed = true; },
    },
  });
  await assert.rejects(() => commands.run("folders.update", { folder_id: "acc1/News", name: "Archive" }), /already exists/);
  assert.equal(renamed, false);
  assert.deepEqual(JSON.parse(JSON.stringify(seen)), [{}]);
});

test("folders.update detects a collision between top-level folders whose path has no delimiter", async () => {
  // Local Folders paths read "News", not "/News". Deriving the parent by
  // slicing at the last '/' gave "New" here, so the probe matched nothing and
  // the rename went through to Thunderbird's possibly-hanging conflict prompt.
  let renamed = false;
  const commands = load({
    folders: {
      query: async () => [
        { id: "Local Folders/News", accountId: "Local Folders", name: "News", path: "News" },
        { id: "Local Folders/Archive", accountId: "Local Folders", name: "Archive", path: "Archive" },
      ],
      rename: async () => { renamed = true; },
    },
  });
  await assert.rejects(
    () => commands.run("folders.update", { folder_id: "Local Folders/News", name: "Archive" }),
    /already exists/,
  );
  assert.equal(renamed, false);
});

test("folders.update still renames a nested folder when the sibling name is only free in its own folder", async () => {
  const calls = [];
  const commands = load({
    folders: {
      query: async () => [
        { id: "Local Folders/News", accountId: "Local Folders", name: "News", path: "News" },
        { id: "Local Folders/Archive", accountId: "Local Folders", name: "Archive", path: "Archive" },
        { id: "Local Folders/News/Old", accountId: "Local Folders", name: "Old", path: "News/Old" },
      ],
      rename: async (id, name) => { calls.push([id, name]); return { id, name }; },
    },
  });
  await commands.run("folders.update", { folder_id: "Local Folders/News/Old", name: "Archive" });
  assert.deepEqual(calls, [["Local Folders/News/Old", "Archive"]]); // News/Archive is free
});

test("folders.update refuses to guess where a folder lives when its path does not end with its name", async () => {
  let renamed = false;
  const commands = load({
    folders: {
      query: async () => [{ id: "acc1/News", accountId: "acc1", name: "News", path: "/Somewhere/Else" }],
      rename: async () => { renamed = true; },
    },
  });
  await assert.rejects(() => commands.run("folders.update", { folder_id: "acc1/News", name: "X" }), /refusing to rename/);
  assert.equal(renamed, false);
});

// Stub that answers query filters faithfully — the guards' safety depends on
// the filters they pass, so the tests pin that contract: an unrecognized
// filter key is reported exactly as Thunderbird reports one.
function folderStub(all) {
  const seen = [];
  return {
    seen,
    query: async (filter) => {
      seen.push(filter ?? {});
      return strictFolderQuery(all)(filter ?? {});
    },
  };
}

test("folders.delete refuses a folder that still holds messages", async () => {
  let deleted = false;
  const folders = folderStub([
    { id: "acc1/News", accountId: "acc1", path: "/News", hasMessages: true },
  ]);
  const commands = load({
    folders: { ...folders, delete: async () => { deleted = true; } },
  });
  await assert.rejects(() => commands.run("folders.delete", { folder_id: "acc1/News" }), /not empty/);
  assert.equal(deleted, false);
  assert.deepEqual(JSON.parse(JSON.stringify(folders.seen)), [{}, { hasMessages: true }]);
});

test("folders.delete refuses a folder whose sub-sub-folder holds messages (flat query, no subFolders)", async () => {
  let deleted = false;
  // A flat, subFolders-less list — the shape getSubFolders may return on some
  // builds. The path-derived subtree must not need the tree walk at all, so
  // no getSubFolders stub exists: calling it would throw a different error.
  const folders = folderStub([
    { id: "acc1/News", accountId: "acc1", path: "/News" },
    { id: "acc1/News/Sub", accountId: "acc1", path: "/News/Sub" },
    { id: "acc1/News/Sub/Leaf", accountId: "acc1", path: "/News/Sub/Leaf", hasMessages: true },
  ]);
  const commands = load({
    folders: { ...folders, delete: async () => { deleted = true; } },
  });
  await assert.rejects(() => commands.run("folders.delete", { folder_id: "acc1/News" }), /not empty/);
  assert.equal(deleted, false);
});

test("folders.delete is not blocked by a same-path folder in another account", async () => {
  const deleted = [];
  const folders = folderStub([
    { id: "acc1/News", accountId: "acc1", path: "/News" },
    { id: "acc2/News/Sub", accountId: "acc2", path: "/News/Sub", hasMessages: true },
  ]);
  const commands = load({
    folders: { ...folders, delete: async (id) => { deleted.push(id); } },
  });
  const result = await commands.run("folders.delete", { folder_id: "acc1/News" });
  assert.deepEqual(deleted, ["acc1/News"]);
  assert.equal(result.deleted, true);
});

test("folders.delete removes an empty folder (non-empty folders elsewhere do not block it)", async () => {
  const deleted = [];
  const folders = folderStub([
    { id: "acc1/News", accountId: "acc1", path: "/News" },
    { id: "acc1/News/Sub", accountId: "acc1", path: "/News/Sub" },
    { id: "acc1/INBOX", accountId: "acc1", path: "/INBOX", hasMessages: true },
  ]);
  const commands = load({
    folders: { ...folders, delete: async (id) => { deleted.push(id); } },
  });
  const result = await commands.run("folders.delete", { folder_id: "acc1/News" });
  assert.deepEqual(deleted, ["acc1/News"]);
  assert.equal(result.deleted, true);
});

test("folders.delete refuses a path-less target instead of over-blocking on same-account folders", async () => {
  let deleted = false;
  // The target's query entry carries no path: without the guard the derived
  // prefix would be "/" and every same-account folder would look like part of
  // the subtree, so a sibling's mail would block this delete.
  const folders = folderStub([
    { id: "acc1/News", accountId: "acc1", name: "News" },
    { id: "acc1/INBOX", accountId: "acc1", path: "/INBOX", hasMessages: true },
  ]);
  const commands = load({
    folders: { ...folders, delete: async () => { deleted = true; } },
  });
  await assert.rejects(() => commands.run("folders.delete", { folder_id: "acc1/News" }), /folder not found: acc1\/News/);
  assert.equal(deleted, false);
});

test("folders.delete turns Thunderbird's opaque IMAP failure into a named cause", async () => {
  const folders = folderStub([{ id: "acc1/x", accountId: "acc1", path: "/x" }]);
  const commands = load({
    folders: { ...folders, delete: async () => { throw new Error("folders.delete() failed for unknown reasons"); } },
  });
  await assert.rejects(() => commands.run("folders.delete", { folder_id: "acc1/x" }), /bug 2013929/);
});

test("message.update with junk mirrors the UI: marks, then moves to the junk folder", async () => {
  const calls = { updated: null, moved: [] };
  const commands = load({
    messages: {
      update: async (id, props) => { calls.updated = [id, props]; },
      get: async () => ({ id: 7, folder: { id: "acc1/INBOX", accountId: "acc1", specialUse: ["inbox"] } }),
      move: async (ids, folderId) => { calls.moved.push([ids, folderId]); },
    },
    folders: {
      query: async () => [
        { id: "acc1/INBOX", specialUse: ["inbox"] },
        { id: "acc1/Junk", specialUse: ["junk"] },
      ],
    },
  });
  const result = await commands.run("message.update", { message_id: "7", junk: true });
  assert.deepEqual(JSON.parse(JSON.stringify(calls.updated)), [7, { junk: true }]);
  assert.deepEqual(JSON.parse(JSON.stringify(calls.moved)), [[[7], "acc1/Junk"]]);
  assert.equal(result.movedToJunk, "acc1/Junk");
});

test("junk=false only un-marks (no move), and a missing junk folder degrades to mark-only", async () => {
  const calls = { updated: null, moved: [] };
  const commands = load({
    messages: {
      update: async (id, props) => { calls.updated = [id, props]; },
      get: async () => ({ id: 7, folder: { id: "acc1/INBOX", accountId: "acc1", specialUse: ["inbox"] } }),
      move: async (ids, folderId) => { calls.moved.push([ids, folderId]); },
    },
    folders: { query: async () => [{ id: "acc1/INBOX", specialUse: ["inbox"] }] },
  });
  const unmark = await commands.run("message.update", { message_id: "7", junk: false });
  assert.deepEqual(JSON.parse(JSON.stringify(unmark)), { updated: true, movedToJunk: false });
  assert.deepEqual(calls.moved, []);
  const mark = await commands.run("message.update", { message_id: "7", junk: true });
  assert.equal(mark.movedToJunk, false); // no junk folder to move to — mark-only
  assert.deepEqual(calls.moved, []);
});

test("messages.move moves the whole batch in one Thunderbird call", async () => {
  const calls = [];
  const commands = load({
    messages: { move: async (ids, folderId) => { calls.push([ids, folderId]); } },
  });
  const result = await commands.run("messages.move", { ids: ["7", "8"], to: "acc1/News" });
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [[[7, 8], "acc1/News"]]);
  assert.equal(result.moved, 2);
});

test("messages.move rejects non-numeric ids instead of guessing", async () => {
  const commands = load({ messages: { move: async () => {} } });
  await assert.rejects(() => commands.run("messages.move", { ids: ["7", "oops"], to: "f" }), /numeric/);
});

test("messages.mark hands the batch to the mailBulk experiment API", async () => {
  let details = null;
  const commands = load({
    mailBulk: { markMessages: async (d) => { details = d; return { updated: d.messageIds.length, missing: [] }; } },
  });
  const result = await commands.run("messages.mark", { ids: ["7", "8"], read: true, flagged: false });
  assert.deepEqual(JSON.parse(JSON.stringify(details)), { messageIds: [7, 8], read: true, flagged: false });
  assert.equal(result.updated, 2);
});

test("messages.mark converts ids and rejects garbage before calling the experiment", async () => {
  const commands = load({ mailBulk: { markMessages: async () => ({ updated: 1, missing: [] }) } });
  await assert.rejects(() => commands.run("messages.mark", { ids: ["not-a-number"], read: true }), /numeric/);
});

test("messages.mark turns missing ids into a readable error naming them", async () => {
  const commands = load({
    mailBulk: { markMessages: async () => ({ updated: 0, missing: [99] }) },
  });
  await assert.rejects(() => commands.run("messages.mark", { ids: ["7", "99"], read: true }), /not found.*99/);
});

test("messages.trash deletes the whole batch in one Thunderbird call", async () => {
  const calls = [];
  const commands = load({
    messages: {
      get: async (id) => ({ id, folder: { id: "acc1/INBOX", specialUse: ["inbox"] } }),
      delete: async (ids, options) => { calls.push([ids, options]); },
    },
  });
  const result = await commands.run("messages.trash", { ids: ["7", "8"] });
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [[[7, 8], { deletePermanently: false }]]);
  assert.equal(result.trashed, 2);
});

test("messages.trash refuses the whole batch if any message is already in the Trash", async () => {
  let deleted = false;
  const commands = load({
    messages: {
      get: async (id) =>
        id === 8
          ? { id, folder: { id: "acc1/[System]/Trash", specialUse: ["trash"] } }
          : { id, folder: { id: "acc1/INBOX", specialUse: ["inbox"] } },
      delete: async () => { deleted = true; },
    },
  });
  await assert.rejects(() => commands.run("messages.trash", { ids: ["7", "8"] }), /message 8.*permanently/);
  assert.equal(deleted, false);
});

test("message.delete moves to Trash and never sets deletePermanently", async () => {
  const calls = [];
  const commands = load({
    messages: {
      get: async () => ({ id: 7, folder: { id: "acc1/INBOX", specialUse: ["inbox"] } }),
      delete: async (ids, options) => { calls.push([ids, options]); },
    },
  });
  await commands.run("message.delete", { message_id: "7" });
  assert.deepEqual(JSON.parse(JSON.stringify(calls)), [[[7], { deletePermanently: false }]]);
});

test("message.delete refuses a message already in the Trash (would purge it)", async () => {
  let called = false;
  const commands = load({
    messages: {
      get: async () => ({ id: 7, folder: { id: "acc1/[System]/Trash", specialUse: ["trash"] } }),
      delete: async () => { called = true; },
    },
  });
  await assert.rejects(() => commands.run("message.delete", { message_id: "7" }), /permanently/);
  assert.equal(called, false);
});

test("message.delete fails closed when trash membership cannot be determined", async () => {
  let called = false;
  const commands = load({
    messages: {
      get: async () => ({ id: 7, folderId: "acc1/?" }), // header carries no folder info
      delete: async () => { called = true; },
    },
    folders: { query: strictFolderQuery([]) }, // resolution finds nothing either
  });
  await assert.rejects(() => commands.run("message.delete", { message_id: "7" }), /cannot tell whether the message is in the Trash/);
  assert.equal(called, false);
});

test("message.delete resolves a bare header folder via folders.query before deleting", async () => {
  let called = false;
  const seen = [];
  const commands = load({
    messages: {
      get: async () => ({ id: 7, folder: { id: "acc1/Trash" }, folderId: "acc1/Trash" }), // header folder has no specialUse yet
      delete: async () => { called = true; },
    },
    // folders.query's filter is keyed 'folderId'; the stub refuses anything
    // else, because a key Thunderbird does not define fails the lookup and
    // would leave every delete failing closed on a folder it never read.
    folders: {
      query: async (filter) => {
        seen.push(filter);
        return strictFolderQuery([{ id: "acc1/Trash", specialUse: ["trash"] }])(filter);
      },
    },
  });
  await assert.rejects(() => commands.run("message.delete", { message_id: "7" }), /permanently/);
  assert.equal(called, false);
  assert.deepEqual(JSON.parse(JSON.stringify(seen)), [{ folderId: "acc1/Trash" }]);
});
