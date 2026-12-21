#!/usr/bin/env node
/**
 * Unit tests for the pia-footer extension (container name + run flags).
 *
 *   node --test harnesses/pia/extensions/__test__/test-pia-footer.mjs
 *
 * The extension imports only a type from pi, which node's type stripping
 * erases, so no resolve hook is needed — a stub pi records the handler.
 */

import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

const EXTENSION_URL = new URL("../pia-footer.ts", import.meta.url).href;
const NAME_ENV = "PIA_CONTAINER_NAME";
const FLAGS_ENV = "PIA_CONTAINER_FLAGS";
const PORTS_ENV = "PIA_CONTAINER_PORTS";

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
	delete process.env[NAME_ENV];
	delete process.env[FLAGS_ENV];
	delete process.env[PORTS_ENV];
});

// the suite is often run from inside a live pia session, which exports both
delete process.env[NAME_ENV];
delete process.env[FLAGS_ENV];
delete process.env[PORTS_ENV];

test("sets the footer status to the container name", async () => {
	process.env[NAME_ENV] = "pia-my-project";
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, [["pia", "<dim>pia-my-project</dim>"]]);
});

test("does nothing when both variables are unset", async () => {
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, []);
});

test("treats empty or whitespace name as absent", async () => {
	const session_start = await load();
	for (const value of ["", "   "]) {
		process.env[NAME_ENV] = value;
		const { ctx, calls } = stubCtx();
		await session_start({}, ctx);
		assert.deepEqual(calls, [], `value '${value}' should not set a status`);
	}
});

test("does nothing without UI (print mode)", async () => {
	process.env[NAME_ENV] = "pia-my-project";
	process.env[FLAGS_ENV] = "mount,ssh";
	const session_start = await load();
	const { ctx, calls } = stubCtx({ hasUI: false });
	await session_start({}, ctx);
	assert.deepEqual(calls, []);
});

test("composes name and flags with a separator, commas rendered as spaces", async () => {
	process.env[NAME_ENV] = "pia-x";
	process.env[FLAGS_ENV] = "mount,ssh,docker-host";
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, [["pia", "<dim>pia-x • mount ssh docker-host</dim>"]]);
});

test("renders a space-separated flags value as-is", async () => {
	process.env[NAME_ENV] = "pia-x";
	process.env[FLAGS_ENV] = "mount ssh docker-host";
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, [["pia", "<dim>pia-x • mount ssh docker-host</dim>"]]);
});

test("shows flags alone when the name is absent", async () => {
	process.env[FLAGS_ENV] = "mount,ssh";
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, [["pia", "<dim>mount ssh</dim>"]]);
});

test("empty or whitespace flags leave the name-only footer untouched", async () => {
	process.env[NAME_ENV] = "pia-my-project";
	const session_start = await load();
	for (const value of ["", "   ", ",", " , "]) {
		process.env[FLAGS_ENV] = value;
		const { ctx, calls } = stubCtx();
		await session_start({}, ctx);
		assert.deepEqual(calls, [["pia", "<dim>pia-my-project</dim>"]], `flags '${value}' should render name-only`);
	}
});

test("renders the published ports after the flags, each with a colon", async () => {
	process.env[NAME_ENV] = "pia-x";
	process.env[FLAGS_ENV] = "mount";
	process.env[PORTS_ENV] = "3000,8081";
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, [["pia", "<dim>pia-x • mount • :3000 :8081</dim>"]]);
});

test("shows ports alone when name and flags are absent", async () => {
	process.env[PORTS_ENV] = "3000";
	const session_start = await load();
	const { ctx, calls } = stubCtx();
	await session_start({}, ctx);
	assert.deepEqual(calls, [["pia", "<dim>:3000</dim>"]]);
});

test("empty or whitespace ports leave the footer untouched", async () => {
	process.env[NAME_ENV] = "pia-x";
	process.env[FLAGS_ENV] = "ssh";
	const session_start = await load();
	for (const value of ["", "   ", ",", " , "]) {
		process.env[PORTS_ENV] = value;
		const { ctx, calls } = stubCtx();
		await session_start({}, ctx);
		assert.deepEqual(calls, [["pia", "<dim>pia-x • ssh</dim>"]], `ports '${value}' should add nothing`);
	}
});
