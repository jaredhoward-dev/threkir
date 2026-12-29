// connector_token.ts, and the guard that every Edge Function taking a user's
// JWT refuses a Claude connector's token at its entry point (issue #1650,
// decisions § 3039).

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  CONNECTOR_TOKEN_REFUSAL,
  isConnectorToken,
  refuseConnectorTokens,
} from './connector_token.ts';

function jwt(payload: unknown): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const FIRST_PARTY = { sub: 'u1', role: 'authenticated', session_id: 's1', exp: 2_000_000_000 };
const CONNECTOR = { ...FIRST_PARTY, client_id: 'c1' };
const CONNECTOR_ROLE = { ...FIRST_PARTY, role: 'mcp_connector' };

Deno.test('a client_id or the mcp_connector role marks a connector token', () => {
  assert(isConnectorToken(`Bearer ${jwt(CONNECTOR)}`));
  assert(isConnectorToken(`Bearer ${jwt({ ...CONNECTOR, role: 'mcp_connector' })}`));
  assert(isConnectorToken(`Bearer ${jwt(CONNECTOR_ROLE)}`), 'the role alone, should Auth ever drop client_id');
  assert(isConnectorToken(`bearer   ${jwt(CONNECTOR)}`), 'the scheme is case-insensitive');
  assert(isConnectorToken(jwt(CONNECTOR)), 'a bare token, without the scheme');
});

Deno.test('a first-party session, a key, a cron secret or nothing is not a connector token', () => {
  assertEquals(isConnectorToken(null), false);
  assertEquals(isConnectorToken(''), false);
  assertEquals(isConnectorToken(`Bearer ${jwt(FIRST_PARTY)}`), false);
  assertEquals(isConnectorToken(`Bearer ${jwt({ ...FIRST_PARTY, client_id: '' })}`), false);
  assertEquals(isConnectorToken(`Bearer ${jwt({ ...FIRST_PARTY, client_id: 7 })}`), false);
  assertEquals(isConnectorToken(`Bearer ${jwt({ role: 'anon' })}`), false);
  assertEquals(isConnectorToken('Bearer sb_publishable_abc123'), false);
  assertEquals(isConnectorToken(`Bearer ${'a'.repeat(64)}`), false);
  assertEquals(isConnectorToken('Bearer a.!!!.c'), false);
  assertEquals(isConnectorToken(`Bearer ${jwt([1, 2])}`), false);
});

Deno.test('refuseConnectorTokens answers 403 before the handler runs, and passes everything else through', async () => {
  let calls = 0;
  const wrapped = refuseConnectorTokens(() => {
    calls++;
    return new Response('ok');
  });
  const refused = await wrapped(new Request('https://x/f', {
    method: 'POST',
    headers: { Authorization: `Bearer ${jwt(CONNECTOR)}` },
  }));
  assertEquals(refused.status, 403);
  assertEquals(await refused.json(), CONNECTOR_TOKEN_REFUSAL);
  assertEquals(calls, 0);

  for (const headers of [{ Authorization: `Bearer ${jwt(FIRST_PARTY)}` }, {} as Record<string, string>]) {
    const res = await wrapped(new Request('https://x/f', { method: 'POST', headers }));
    assertEquals(await res.text(), 'ok');
  }
  assertEquals(calls, 2);
});

// ─────────────────────────────── The guard ───────────────────────────────

const FUNCTIONS_DIR = new URL('../', import.meta.url);

// The one function that exists to serve connector tokens. Each entry names
// the source text that makes the exemption true: mcp refuses every token that
// is NOT a connector's (mcp/lib.ts connectorClaims).
const EXEMPT: Record<string, { file: string; requires: string }> = {
  mcp: { file: 'handler.ts', requires: 'connectorClaims(token)' },
  'mcp-question-spike': { file: 'handler.ts', requires: 'connectorClaims(token)' },
};

function verifyJwtFalse(toml: string): Set<string> {
  const out = new Set<string>();
  for (const s of toml.split(/^\[/m)) {
    const m = s.match(/^functions\.([A-Za-z0-9_-]+)\]/);
    if (m && /^\s*verify_jwt\s*=\s*false\s*$/m.test(s)) out.add(m[1]);
  }
  return out;
}

async function sources(dir: URL): Promise<string> {
  let all = '';
  for await (const e of Deno.readDir(dir)) {
    const u = new URL(e.name + (e.isDirectory ? '/' : ''), dir);
    if (e.isDirectory) all += await sources(u);
    else if (e.name.endsWith('.ts') && !e.name.endsWith('.test.ts')) all += await Deno.readTextFile(u);
  }
  return all;
}

// A function takes a user's JWT when the gateway verifies one for it
// (verify_jwt left on) or when its own code asks Auth who the bearer is.
async function takesUserJwt(): Promise<Map<string, string>> {
  const toml = await Deno.readTextFile(new URL('../../config.toml', import.meta.url));
  const off = verifyJwtFalse(toml);
  const out = new Map<string, string>();
  for await (const e of Deno.readDir(FUNCTIONS_DIR)) {
    if (!e.isDirectory || e.name.startsWith('_')) continue;
    const dir = new URL(`${e.name}/`, FUNCTIONS_DIR);
    try {
      await Deno.stat(new URL('index.ts', dir));
    } catch {
      continue;
    }
    const src = await sources(dir);
    if (/\.auth\.getUser\(|\/auth\/v1\/user/.test(src) || !off.has(e.name)) {
      out.set(e.name, await Deno.readTextFile(new URL('index.ts', dir)));
    }
  }
  return out;
}

const ENTRY_WRAPPED = /Deno\.serve\(\s*(?:withCors\(\s*)?refuseConnectorTokens\(/;

Deno.test('every function that takes a user JWT refuses a connector token at Deno.serve', async () => {
  // Reason: these functions identify the caller and then act with the service
  // role. A connector token reaching one hands a third-party client the
  // user's full power (export everything, delete the account), which the
  // mcp_connector role cannot limit because the service role is not it.
  const fns = await takesUserJwt();
  assert(fns.size >= 15, `only ${fns.size} functions found taking a user JWT; the scan is broken`);
  const missing = [...fns.entries()]
    .filter(([name, index]) => !(name in EXEMPT) && !ENTRY_WRAPPED.test(index))
    .map(([name]) => name)
    .sort();
  assertEquals(
    missing,
    [],
    `wrap the handler: Deno.serve(withCors(refuseConnectorTokens(withSentry(...)))) — inside withCors so the 403 carries CORS headers`,
  );
});

Deno.test('the exemption list is not stale', async () => {
  const fns = await takesUserJwt();
  for (const [name, why] of Object.entries(EXEMPT)) {
    const index = fns.get(name);
    assert(index !== undefined, `${name} no longer takes a user JWT; drop it from EXEMPT`);
    assert(!ENTRY_WRAPPED.test(index), `${name} refuses connector tokens now; drop it from EXEMPT`);
    const src = await Deno.readTextFile(new URL(`${name}/${why.file}`, FUNCTIONS_DIR));
    assert(src.includes(why.requires), `${name} no longer calls ${why.requires}; the exemption has lost its reason`);
  }
});
