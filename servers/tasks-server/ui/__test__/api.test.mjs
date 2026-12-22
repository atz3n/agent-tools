import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

function loadApp(fetchStub) {
  const el = () => new Proxy({}, {
    get: (t, p) => {
      if (p === 'classList') return { contains: () => false, add() {}, remove() {}, toggle() {} };
      if (p === 'value' || p === 'textContent' || p === 'innerHTML') return '';
      if (p === 'style') return {};
      if (p === 'options' || p === 'children' || p === 'files') return [];
      return () => el();
    },
    set: () => true,
  });
  const sandbox = {
    document: {
      addEventListener: () => {},
      getElementById: () => el(),
      querySelector: () => el(),
      querySelectorAll: () => [],
      createElement: () => el(),
      documentElement: el(),
      body: el(),
    },
    localStorage: { getItem: () => null, setItem: () => {}, removeItem: () => {} },
    fetch: fetchStub,
    navigator: { clipboard: { writeText: async () => {} } },
    matchMedia: () => ({ matches: false, addEventListener: () => {}, addListener: () => {} }),
    setTimeout: (fn) => globalThis.setTimeout(fn, 0),
    clearTimeout: () => {},
    console,
  };
  sandbox.window = sandbox;
  vm.runInNewContext(
    readFileSync(new URL('../js/app.js', import.meta.url), 'utf8'),
    sandbox,
  );
  return sandbox;
}

const flush = () => new Promise((resolve) => setImmediate(resolve));

const response = (status, body) => () => Promise.resolve({ status, text: async () => body });

test('api resolves a 204 empty response instead of rejecting', async () => {
  const { api } = loadApp(response(204, ''));
  await flush();
  const res = await api('admin/tokens/deadbeef', { method: 'DELETE' });
  assert.equal(res.status, 204);
  assert.equal(res.data, null);
});

test('api parses JSON bodies', async () => {
  const { api } = loadApp(response(200, '{"tokens":[]}'));
  await flush();
  const res = await api('admin/tokens');
  assert.equal(res.status, 200);
  assert.deepEqual(JSON.parse(JSON.stringify(res.data)), { tokens: [] });
});

test('api surfaces error bodies', async () => {
  const { api } = loadApp(response(409, '{"error":"token not recoverable"}'));
  await flush();
  const res = await api('admin/tokens/deadbeef/token');
  assert.equal(res.status, 409);
  assert.equal(res.data.error, 'token not recoverable');
});
