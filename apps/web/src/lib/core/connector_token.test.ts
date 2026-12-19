import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { CONNECTOR_TOKEN_REFUSAL, isConnectorToken } from './connector_token.js';

function jwt(payload: unknown): string {
	const enc = (o: unknown) =>
		Buffer.from(JSON.stringify(o)).toString('base64url');
	return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const FIRST_PARTY = { sub: 'u1', role: 'authenticated', session_id: 's1', exp: 2_000_000_000 };

test('a client_id or the mcp_connector role marks a connector token', () => {
	assert.equal(isConnectorToken(jwt({ ...FIRST_PARTY, client_id: 'c1' })), true);
	assert.equal(isConnectorToken(jwt({ ...FIRST_PARTY, role: 'mcp_connector' })), true);
	assert.equal(isConnectorToken(`Bearer ${jwt({ ...FIRST_PARTY, client_id: 'c1' })}`), true);
});

test('a first-party session, a key or nothing is not a connector token', () => {
	for (const t of [
		null,
		undefined,
		'',
		jwt(FIRST_PARTY),
		jwt({ ...FIRST_PARTY, client_id: '' }),
		jwt({ ...FIRST_PARTY, client_id: 7 }),
		'sb_publishable_abc123',
		'a.!!!.c',
		jwt([1, 2]),
	]) {
		assert.equal(isConnectorToken(t), false, String(t));
	}
});

const WEB = fileURLToPath(new URL('../../../', import.meta.url));
const REPO = join(WEB, '../..');

test('the refusal matches the Edge Functions\' word for word', () => {
	const deno = readFileSync(
		join(REPO, 'apps/backend/supabase/functions/_shared/connector_token.ts'),
		'utf8',
	);
	assert.ok(deno.includes(`error: '${CONNECTOR_TOKEN_REFUSAL.error}'`));
	assert.ok(deno.includes(`'${CONNECTOR_TOKEN_REFUSAL.message}'`));
});

function walk(dir: string, out: string[] = []): string[] {
	for (const name of readdirSync(dir)) {
		if (name === 'node_modules' || name.startsWith('.')) continue;
		const p = join(dir, name);
		if (statSync(p).isDirectory()) walk(p, out);
		else if (/\.(ts|js|mjs)$/.test(name) && !name.includes('.test.') && !name.endsWith('.d.ts')) out.push(p);
	}
	return out;
}

// A server handler takes a user's token when it parses the caller's bearer or
// hands one to Auth; the browser's own `auth.getUser()` takes no argument.
const TAKES_TOKEN = /\bparseAuthHeader\(|\.auth\.getUser\(\s*[A-Za-z_]/;
const DEFINES_PARSER = new Set(['src/lib/coach/limits.ts']);

test('every web server handler that reads a bearer refuses a connector token', () => {
	// Reason: the coach, route and plan endpoints spend Anthropic budget and
	// write as the caller; a connected third-party client must use the mcp
	// function, whose tools are read-only (issue #1650).
	const files = [...walk(join(WEB, 'src')), ...walk(join(WEB, 'lambda'))]
		.map((p) => relative(WEB, p))
		.filter((rel) => !DEFINES_PARSER.has(rel))
		.filter((rel) => TAKES_TOKEN.test(readFileSync(join(WEB, rel), 'utf8')));
	assert.ok(files.length >= 10, `only ${files.length} handlers found; the scan is broken`);
	const missing = files.filter(
		(rel) => !/\bisConnectorToken\(accessToken\)/.test(readFileSync(join(WEB, rel), 'utf8')),
	);
	assert.deepEqual(
		missing,
		[],
		'add `if (isConnectorToken(accessToken)) return <403 CONNECTOR_TOKEN_REFUSAL>` straight after parseAuthHeader',
	);
});
