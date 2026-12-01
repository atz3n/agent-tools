/* global ExtensionAPI, Ci */
// Experiment API parent script — runs in the chrome-privileged addon_parent
// sandbox, unlike the sandboxed background script. This is the bridge's only
// privileged code and it stays that way: one operation, built from two fixed
// folder methods, no argument reaching a general XPCOM surface. Surface and
// evidence: specs/thunderbird/thunderbird-api.md.

var mailBulk = class extends ExtensionAPI {
  getAPI(context) {
    return {
      mailBulk: {
        // Returns { updated, missing } rather than throwing: an error thrown
        // here is sanitized before it reaches the sandboxed caller, so a stale
        // id would come back unreadable.
        async markMessages(details) {
          // The extension's own message manager maps the session-scoped
          // WebExtension ids to live headers, folder included.
          const { messageManager } = context.extension;
          const byFolder = new Map();
          const missing = [];
          for (const id of details.messageIds) {
            const hdr = messageManager.get(id);
            if (!hdr) {
              missing.push(id);
              continue;
            }
            const key = hdr.folder.URL;
            if (!byFolder.has(key)) byFolder.set(key, { folder: hdr.folder, headers: [] });
            byFolder.get(key).headers.push(hdr);
          }
          // Fail closed: an unknown id means the caller's view is stale, so
          // nothing is flagged rather than a partial batch.
          if (missing.length) return { updated: 0, missing };
          for (const { folder, headers } of byFolder.values()) {
            if (details.read !== undefined) folder.markMessagesRead(headers, Boolean(details.read));
            if (details.flagged !== undefined) folder.markMessagesFlagged(headers, Boolean(details.flagged));
          }
          return { updated: details.messageIds.length, missing: [] };
        },
      },
    };
  }
};
