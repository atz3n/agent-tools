const DEFAULTS = { proxyUrl: "http://127.0.0.1:8090", token: "", responseSecret: "", commandTimeoutSec: 60 };

const TIMEOUT_LIMITS = { min: 5, max: 60, fallback: 60 };

function commandDeadlineMs() {
  const raw = Number(settings.commandTimeoutSec);
  const sec = Number.isFinite(raw) ? Math.min(Math.max(raw, TIMEOUT_LIMITS.min), TIMEOUT_LIMITS.max) : TIMEOUT_LIMITS.fallback;
  return sec * 1000;
}

async function withDeadline(name, promise) {
  let timer;
  const ms = commandDeadlineMs();
  try {
    return await Promise.race([
      promise,
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error(`${name} did not complete within ${ms / 1000}s`)), ms);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}

let settings = { ...DEFAULTS };
let backoffMs = 1000;
let restartRequested = false;

async function loadSettings() {
  settings = { ...DEFAULTS, ...(await browser.storage.local.get(DEFAULTS)) };
}

async function api(path, options = {}) {
  const nonce = randomNonce();
  const res = await fetch(settings.proxyUrl + path, {
    ...options,
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${settings.token}`,
      "X-Addon-Nonce": nonce,
      ...(options.headers || {}),
    },
  });
  const body = await res.arrayBuffer();
  const text = new TextDecoder().decode(body);
  if (!settings.responseSecret) throw new Error("no response secret configured (options page)");
  if (!(await proofValid(settings.responseSecret, nonce, text, res.headers.get("X-Proxy-Proof") || ""))) {
    throw new Error("proxy response signature invalid — refusing to trust the service on this port");
  }
  return { res, json: () => JSON.parse(text) };
}

function setBadge(connected) {
  browser.browserAction.setBadgeText({ text: connected ? "on" : "off" });
  browser.browserAction.setBadgeBackgroundColor({ color: connected ? "#2e7d32" : "#c62828" });
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function sleepBackoff(ms) {
  for (let waited = 0; waited < ms; waited += 500) {
    if (restartRequested) return;
    await sleep(Math.min(500, ms - waited));
  }
}

async function register() {
  const info = { addonVersion: browser.runtime.getManifest().version };
  try {
    info.thunderbird = (await browser.runtime.getBrowserInfo()).version;
  } catch {
  }
  const { res } = await api("/addon/hello", { method: "POST", body: JSON.stringify(info) });
  if (!res.ok) throw new Error(`hello failed: ${res.status}`);
}

async function execute(command) {
  const result = { id: command.id, ok: true };
  try {
    result.data = await withDeadline(command.command, ProxyCommands.run(command.command, command.params || {}));
  } catch (error) {
    result.ok = false;
    result.error = String((error && error.message) || error);
  }
  const { res } = await api("/addon/result", { method: "POST", body: JSON.stringify(result) });
  if (!res.ok) console.warn(`result for ${command.id} rejected: ${res.status}`);
}

async function pollLoop() {
  for (;;) {
    try {
      await loadSettings();
      restartRequested = false;
      if (!settings.token) throw new Error("no token configured (options page)");
      await register();
      backoffMs = 1000;
      setBadge(true);
      for (;;) {
        if (restartRequested) break;
        const { res, json } = await api("/addon/poll");
        if (res.status === 204) continue;
        if (!res.ok) throw new Error(`poll failed: ${res.status}`);
        await execute(json());
      }
    } catch (error) {
      setBadge(false);
      console.warn(`proxy bridge offline: ${error.message}; retrying in ${backoffMs}ms`);
      await sleepBackoff(backoffMs);
      backoffMs = Math.min(backoffMs * 2, 30000);
    }
  }
}

browser.storage.onChanged.addListener(() => {
  restartRequested = true;
  backoffMs = 1000;
});

pollLoop();
