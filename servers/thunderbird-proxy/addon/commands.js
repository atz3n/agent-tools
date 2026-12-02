// Command handlers executed on behalf of the thunderbird-proxy.
// The proxy only ever dispatches names from its closed command set; anything
// else is refused here too, so the wire can never drive arbitrary code.
// Upstream call shapes, the evidence behind every assumption below, and how to
// re-verify it: specs/thunderbird/thunderbird-api.md.
// Account and identity ids are strings upstream and nothing coerces them — pass
// them through exactly as received; only message ids convert.
/* global browser */

const ProxyCommands = {
  handlers: {
    async "accounts.list"() {
      // accounts.list(true) does not populate sub-folders; folder discovery is folders.query.
      const accounts = await browser.accounts.list();
      return { accounts: accounts.map(slimAccount) };
    },

    async "identities.list"(params) {
      const identities = await browser.identities.list(params.account || undefined);
      return { identities: identities.map((i) => ({ id: i.id, accountId: i.accountId, email: i.email, name: i.name })) };
    },

    async "folders.list"(params) {
      if (!params.account) throw new Error("account is required");
      const folders = await browser.folders.query({ accountId: params.account });
      return { folders: folders.map(slimFolder) };
    },

    async "folders.create"(params) {
      const parentId = await resolveFolderId(params); // parentFolderId arrives as folderId
      const folder = await browser.folders.create(parentId, params.name);
      return { folder: slimFolder(folder) };
    },

    async "folders.update"(params) {
      // Renaming onto an existing name can leave Thunderbird hanging on a
      // conflict prompt that never resolves — refuse up front instead.
      const all = await browser.folders.query({});
      const target = all.find((f) => f.id === params.folder_id);
      if (!target || !target.path) throw new Error(`folder not found: ${params.folder_id}`);
      // Slicing at the last '/' would lose the whole name of a folder whose
      // path carries no delimiter.
      const ownName = String(target.name ?? "");
      if (!ownName || !target.path.endsWith(ownName)) {
        throw new Error(`cannot tell where '${params.folder_id}' lives — refusing to rename`);
      }
      const parentPrefix = target.path.slice(0, -ownName.length);
      const wanted = `${parentPrefix}${params.name}`.toLowerCase();
      const clash = all.some(
        (f) => f.id !== target.id && accountIdOf(f) === accountIdOf(target) && String(f.path ?? "").toLowerCase() === wanted
      );
      if (clash) throw new Error(`cannot rename to "${params.name}" — a folder already exists there`);
      // folders.update only edits isFavorite — renaming is its own API.
      const folder = await browser.folders.rename(params.folder_id, params.name);
      return { folder: slimFolder(folder) };
    },

    async "folders.markRead"(params) {
      // The only native set-level flag; a selection of ids has none, so that
      // goes through messages.mark.
      const folderId = await resolveFolderId(params);
      await browser.folders.markAsRead(folderId);
      return { markedRead: true, folderId };
    },

    async "folders.delete"(params) {
      // Deleting a folder deletes its whole subtree, so the subtree is derived
      // from paths, never from a tree walk: a shrunken subtree would let nested
      // mail be deleted.
      const all = await browser.folders.query({});
      const target = all.find((f) => f.id === params.folder_id);
      // A path-less target would compute a "/" prefix and match every folder.
      if (!target || !target.path) throw new Error(`folder not found: ${params.folder_id}`);
      const targetAccount = accountIdOf(target);
      const prefix = `${target.path.toLowerCase()}/`;
      const inSubtree = (f) =>
        f.id === params.folder_id ||
        (accountIdOf(f) === targetAccount && String(f.path ?? "").toLowerCase().startsWith(prefix));
      const nonEmpty = await browser.folders.query({ hasMessages: true });
      if (nonEmpty.some(inSubtree)) {
        throw new Error("folder is not empty — move or trash its messages first");
      }
      try {
        await browser.folders.delete(params.folder_id);
      } catch (error) {
        if (/unknown reasons/.test(error.message)) {
          throw new Error(`folder not deleted: Thunderbird could not delete it on the server (IMAP folder deletion is broken in current Thunderbird builds, bug 2013929)`);
        }
        throw error;
      }
      return { deleted: true };
    },

    async "messages.list"(params) {
      const folderId = await resolveFolderId(params);
      const limit = clampCount(params.limit, 25, 200);
      const offset = clampCount(params.offset, 0, 100000);
      // No maxCount option: page with continueList until the list id turns null.
      let page = await browser.messages.list(folderId, { sortType: "date", sortOrder: "descending" });
      let messages = page.messages;
      while (messages.length < offset + limit && page.id != null) {
        page = await browser.messages.continueList(page.id);
        messages = messages.concat(page.messages);
      }
      if (page.id != null) await browser.messages.abortList(page.id);
      return { messages: messages.slice(offset, offset + limit).map(slimMessage) };
    },

    async "messages.search"(params) {
      const queryInfo = {};
      for (const key of ["subject", "body", "author"]) {
        if (params[key]) queryInfo[key] = params[key];
      }
      if (params.to) queryInfo.recipients = params.to;
      if (params.folderId || params.folder) {
        queryInfo.folderId = await resolveFolderId(params);
      } else if (params.account) {
        queryInfo.accountId = params.account;
      }
      // The read-state filter property is named differently across builds;
      // try whichever the running schema accepts.
      const flagVariants =
        params.unread === undefined
          ? [{}]
          : [
              { read: String(params.unread) === "false" },
              { unread: String(params.unread) !== "false" },
            ];
      if (!Object.keys(queryInfo).length && flagVariants.length === 1) {
        throw new Error("at least one of subject, body, author, to, unread, account/folder is required");
      }
      let page = null;
      let lastError = new Error("messages.query failed");
      for (const flag of flagVariants) {
        try {
          page = await browser.messages.query({ ...queryInfo, ...flag });
          break;
        } catch (error) {
          lastError = error;
        }
      }
      if (!page) throw lastError;
      let messages = page.messages;
      while (page.id != null && messages.length < 500) {
        page = await browser.messages.continueList(page.id);
        messages = messages.concat(page.messages);
      }
      if (page.id != null) await browser.messages.abortList(page.id);
      return { messages: messages.slice(0, 500).map(slimMessage) };
    },

    async "message.get"(params) {
      const id = messageKey(params.message_id);
      const header = await browser.messages.get(id);
      const full = await browser.messages.getFull(id, { decodeContent: true });
      // The manifest is additive — a failing listAttachments (an uncached
      // message, an odd folder) must not cost the caller the read they asked for.
      let attachments = [];
      try {
        attachments = await browser.messages.listAttachments(id);
      } catch {
        attachments = [];
      }
      return {
        header: slimMessage(header),
        parts: full.parts,
        attachments: attachments.map((a) => ({ name: a.name, size: a.size, contentType: a.contentType, partName: a.partName })),
      };
    },

    async "message.attachment"(params) {
      const id = messageKey(params.message_id);
      const attachments = await browser.messages.listAttachments(id);
      const entry = attachments.find((a) => a.partName === params.part_name);
      if (!entry) throw new Error(`attachment not found: part ${params.part_name} of message ${id}`);
      // The cap rides in the command params (the proxy owns the number); the
      // manifest size is checked before fetching so oversized bytes never
      // enter the queue and the failure needs no timeout to surface.
      const cap = Number(params.maxBytes);
      if (Number.isFinite(cap) && entry.size > cap) {
        throw new Error(`attachment '${entry.name}' is ${entry.size} bytes, over the ${cap}-byte ATTACHMENT_MAX_BYTES cap`);
      }
      const file = await browser.messages.getAttachmentFile(id, params.part_name);
      return { contentType: entry.contentType || "application/octet-stream", data: await fileToBase64(file) };
    },

    async "message.send"(params) {
      if (typeof browser.messages.sendMessage === "function") {
        const result = await browser.messages.sendMessage(buildOutgoing(params), { mode: "sendNow" });
        return { sent: true, message: slimMessage(firstMessage(result)) };
      }
      // messages.sendMessage is silently stripped when its permission is
      // missing — and on some builds even when declared — so a missing function
      // is not an error: fall back to the always-allowed compose window.
      const tab = await browser.compose.beginNew(undefined, buildComposeDetails(params));
      await browser.compose.sendMessage(tab.id, { mode: "sendNow" });
      return { sent: true, message: {} };
    },

    async "message.draft"(params) {
      const result = await browser.messages.saveMessage(buildOutgoing(params));
      return { draft: true, message: slimMessage(firstMessage(result)) };
    },

    async "message.update"(params) {
      const id = messageKey(params.message_id);
      const properties = {};
      for (const key of ["read", "flagged", "tags"]) {
        if (params[key] !== undefined) properties[key] = params[key];
      }
      if (params.junk === undefined) {
        if (Object.keys(properties).length) await browser.messages.update(id, properties);
        if (params.moveTo) await browser.messages.move([id], params.moveTo);
        return { updated: true };
      }
      // Junk marks and then files the message away: Thunderbird only sets the
      // junk score, so the move is what trains folder-classifying providers.
      // Mark-only when no junk folder resolves; the response says which happened.
      await browser.messages.update(id, { ...properties, junk: Boolean(params.junk) });
      let movedToJunk = false;
      if (params.junk) {
        const header = await browser.messages.get(id);
        const accountId = accountIdOf(header.folder);
        const folders = await browser.folders.query(accountId ? { accountId } : {});
        const junkFolder = folders.find((f) => hasSpecialUse(f, "junk"));
        if (junkFolder) {
          await browser.messages.move([id], junkFolder.id);
          movedToJunk = junkFolder.id;
        }
      }
      return { updated: true, movedToJunk };
    },

    async "messages.move"(params) {
      // One Thunderbird call for the whole selection, not one round-trip per
      // message (the per-message version is what hammers IMAP rate limits).
      const ids = params.ids.map(messageKey);
      await browser.messages.move(ids, params.to);
      return { moved: ids.length, folderId: params.to };
    },

    async "messages.mark"(params) {
      // No set-level update for a selection upstream — hence mailBulk.
      const details = { messageIds: params.ids.map(messageKey) };
      if (params.read !== undefined) details.read = params.read;
      if (params.flagged !== undefined) details.flagged = params.flagged;
      const result = await browser.mailBulk.markMessages(details);
      // The experiment never flags a partial batch; surface the stale ids as
      // a real error (a throw from here reaches the agent verbatim).
      if (result.missing.length) {
        throw new Error(`messages not found (ids are per-session — re-list them): ${result.missing.join(", ")}`);
      }
      return { updated: result.updated };
    },

    async "messages.trash"(params) {
      // Same never-destroy rule as a single delete, checked for every id
      // before anything is touched: one already-trashed message refuses the
      // whole batch rather than purging it silently.
      const ids = params.ids.map(messageKey);
      const headers = await Promise.all(ids.map((id) => browser.messages.get(id)));
      for (const [i, header] of headers.entries()) {
        try {
          await assertTrashSafe(header);
        } catch (error) {
          throw new Error(`message ${ids[i]}: ${error.message}`);
        }
      }
      await browser.messages.delete(ids, { deletePermanently: false });
      return { trashed: ids.length };
    },

    async "message.delete"(params) {
      const id = messageKey(params.message_id);
      // Deletion means "move to Trash", never purge.
      await assertTrashSafe(await browser.messages.get(id));
      await browser.messages.delete([id], { deletePermanently: false });
      return { deleted: true };
    },
  },

  run(name, params) {
    // Own-property, not truthiness: `this.handlers[name]` also resolves
    // inherited Object.prototype members (constructor, toString).
    if (!Object.hasOwn(this.handlers, name)) throw new Error(`unknown command: ${name}`);
    return this.handlers[name](params);
  },
};

// -- helpers -----------------------------------------------------------------

function slimAccount(account) {
  return {
    id: account.id,
    name: account.name,
    type: account.type,
  };
}

function accountIdOf(folder) {
  return folder.accountId;
}

function trashDeterminable(folder) {
  return Boolean(folder) && Array.isArray(folder.specialUse);
}

function hasSpecialUse(folder, use) {
  return (folder.specialUse || []).includes(use);
}

function inTrash(folder) {
  return hasSpecialUse(folder, "trash");
}

// Refuses a delete that would purge mail: a message already in a trash folder
// is deleted for good by another delete. Fails closed — when trash membership
// cannot be established, even after resolving the folder, the delete is refused.
async function assertTrashSafe(header) {
  let folder = header.folder || null;
  if (!trashDeterminable(folder) && header.folderId) {
    // Unreached on the tested baseline, kept on purpose: a header without a
    // folder record must still resolve trash membership or refuse.
    const resolved = await browser.folders.query({ folderId: header.folderId });
    if (resolved.length) folder = resolved[0];
  }
  if (trashDeterminable(folder) && inTrash(folder)) {
    throw new Error("message is already in the Trash — the proxy never deletes mail permanently");
  }
  if (!trashDeterminable(folder)) {
    throw new Error("cannot tell whether the message is in the Trash — refusing to delete");
  }
}

function slimFolder(folder) {
  return {
    id: folder.id,
    accountId: accountIdOf(folder),
    name: folder.name,
    path: folder.path,
    specialUse: folder.specialUse,
  };
}

function slimMessage(message) {
  if (!message) return null;
  return {
    id: message.id,
    subject: message.subject,
    author: message.author,
    date: message.date,
    read: message.read,
    starred: message.flagged,
    new: message.new,
    folder: message.folder.name,
    folderId: message.folder.id,
    accountId: accountIdOf(message.folder),
    size: message.size,
  };
}

// MessageId is an integer in the WebExtension API, while the REST path
// hands it over as a string — convert, and fail loudly on garbage.
function messageKey(raw) {
  const id = Number(raw);
  if (!Number.isInteger(id)) throw new Error(`message id must be numeric, got: ${raw}`);
  return id;
}

function buildOutgoing(params) {
  const details = copyRecipients({ subject: params.subject }, params);
  if (params.identityId) details.identityId = params.identityId;
  if (params.isPlainText === false) {
    details.body = params.body;
    details.isPlainText = false;
  } else {
    details.plainTextBody = params.plainTextBody ?? params.body;
    details.isPlainText = true;
  }
  const attachments = buildAttachments(params);
  if (attachments.length) details.attachments = attachments;
  return details;
}

function buildComposeDetails(params) {
  const details = copyRecipients({ subject: params.subject, identityId: params.identityId }, params);
  // The runtime schema takes a plain string here, not the documented object.
  details.body = String(params.plainTextBody ?? params.body ?? "");
  const attachments = buildAttachments(params);
  if (attachments.length) details.attachments = attachments;
  return details;
}

// Outgoing attachments ride the wire as {name, contentType?, data (base64)};
// upstream takes DOM File objects (compose.FileAttachment = {file, name}) on
// both the NewMessageDetails and the ComposeDetails path — the data-URL shape
// is gone on current builds.
function buildAttachments(params) {
  if (!params.attachments || !params.attachments.length) return [];
  return params.attachments.map((a) => ({ file: base64ToFile(a.data, a.name, a.contentType), name: a.name }));
}

function base64ToFile(b64, name, contentType) {
  const binary = atob(b64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return new File([bytes], name, { type: contentType || "application/octet-stream" });
}

// Chunked so String.fromCharCode never gets more than 32 KiB of arguments.
async function fileToBase64(file) {
  const bytes = new Uint8Array(await file.arrayBuffer());
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  }
  return btoa(binary);
}

// sendMessage/saveMessage resolve to { messages: [...], ... }, not a bare header.
function firstMessage(result) {
  return result && result.messages ? result.messages[0] : result;
}

// The proxy legalizes empty cc/bcc arrays (only `to` must be non-empty); how
// Thunderbird treats details.cc = [] is unspecified, so empty stays absent.
function copyRecipients(details, params) {
  for (const key of ["to", "cc", "bcc"]) {
    if (params[key] && params[key].length) details[key] = params[key];
  }
  return details;
}

function clampCount(raw, fallback, max) {
  const value = Number.parseInt(raw, 10);
  if (Number.isNaN(value) || value < 0) return fallback;
  return Math.min(value, max);
}

async function resolveFolderId(params) {
  if (params.folderId) return params.folderId;
  if (!params.folder) {
    if (params.account) throw new Error("folder is required when account is given");
    throw new Error("folderId (or account + folder) is required");
  }
  if (!params.account) return params.folder; // raw folder id in `folder`
  const folders = await browser.folders.query({ accountId: params.account });
  // Exact name/path wins; otherwise the first case-insensitive hit — a provider
  // may display "Inbox" while its folder path reads "/INBOX", and callers guess.
  const wanted = String(params.folder).toLowerCase();
  const match =
    folders.find((f) => f.name === params.folder || f.path === params.folder) ||
    folders.find((f) => String(f.name ?? "").toLowerCase() === wanted || String(f.path ?? "").toLowerCase() === wanted);
  if (!match) throw new Error(`folder not found: ${params.folder}`);
  return match.id;
}
