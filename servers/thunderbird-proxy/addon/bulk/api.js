var mailBulk = class extends ExtensionAPI {
  getAPI(context) {
    return {
      mailBulk: {
        async markMessages(details) {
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
