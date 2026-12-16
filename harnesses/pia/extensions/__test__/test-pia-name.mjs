#!/usr/bin/env node
/**
 * Unit tests for the pia-name footer extension.
 *
 *   node --test harnesses/pia/extensions/__test__/test-pia-name.mjs
 *
 * The extension imports only a type from pi, which node's type stripping
 * erases, so no resolve hook is needed — a stub pi records the handler.
 */

import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

const EXTENSION_URL = new URL("../pia-name.ts", import.meta.url).href;
const ENV = "PIA_CONTAINER_NAME";

function stubPi() {
	const handlers = {};
	return {
		pi: { on: (event, fn) => { handlers[event] = fn; } },
		handlers,
	};
}

function stubCtx({ hasUI = true } = {}) {
	const calls = [];
	return {
		calls,
		ctx: {
			hasUI,
			ui: {
				setStatus: (key, text) => calls.push([key, text]),
				theme: { fg: (color, text) => `<${color}>${text}</${color}>` },
			},
		},
	};
}

async function load() {
	const { pi, handlers } = stubPi();
	const mod = await import(EXTENSION_URL);
	mod.default(pi);
	return handlers.session_start;
}

afterEach(() => {
	delete process.env[ENV];
});

test("sets the footer status to the container name", async () => {
	process.env[ENV] = "pia-my-project";
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, [["pia", "<dim>pia-my-project</dim>"]]);
});

test("does nothing when the variable is unset", async () => {
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, []);
});

test("treats empty or whitespace as absent", async () => {
	const session_start = await load();
	for (const value of ["", "   "]) {
		process.env[ENV] = value;
		const { ctx, calls } = stubCtx();
		await session_start({}, ctx);
		assert.deepEqual(calls, [], `value '${value}' should not set a status`);
	}
});

test("does nothing without UI (print mode)", async () => {
	process.env[ENV] = "pia-my-project";
	const session_start = await load();
	const { ctx, calls } = stubCtx({ hasUI: false });
	await session_start({}, ctx);
	assert.deepEqual(calls, []);
});
