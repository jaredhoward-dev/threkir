import { assertEquals, assertThrows } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  connectorClaims,
  EXCLUDED_RUN_SOURCES,
  isProtectedResourceMetadataPath,
  originAllowed,
  parseAllowedOrigins,
  protectedResourceMetadata,
  protectedResourceMetadataUrl,
  resourceUrl,
  runEntry,
  sessionCheckFromStatus,
  summarizeRun,
  quoted,
} from './lib.ts';
import { localDateTime } from './local_time.ts';

function jwt(payload: Record<string, unknown>): string {
  const enc = (o: unknown) => btoa(JSON.stringify(o)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${enc({ alg: 'ES256', typ: 'JWT' })}.${enc(payload)}.sig`;
}

const OAUTH = { sub: 'u1', client_id: 'c1', exp: 2_000_000_000, role: 'mcp_connector' };

Deno.test('health-platform, Strava and Garmin runs are excluded; the app\'s own, parkrun and race runs are not', () => {
  assertEquals([...EXCLUDED_RUN_SOURCES].sort(), ['garmin', 'healthconnect', 'healthkit', 'strava']);
  for (const kept of ['app', 'watch', 'parkrun', 'race']) {
    assertEquals((EXCLUDED_RUN_SOURCES as readonly string[]).includes(kept), false, kept);
  }
});

Deno.test('the database hides the same sources: private.mcp_source_hidden', async () => {
  const sql = await Deno.readTextFile(new URL('../../migrations/20280302100000_mcp_run_reads.sql', import.meta.url));
  const body = sql.slice(sql.indexOf('function private.mcp_source_hidden'));
  const list = body.match(/p_source in \(([^)]*)\)/)?.[1] ?? '';
  assertEquals([...list.matchAll(/'([a-z]+)'/g)].map((m) => m[1]).sort(), [...EXCLUDED_RUN_SOURCES].sort());
});

Deno.test('a run\'s entry: typed in wins over its source, an official result is imported', () => {
  assertEquals(runEntry('app', true), 'by_hand');
  assertEquals(runEntry('race', true), 'by_hand');
  assertEquals(['app', 'watch', 'parkrun', 'race'].map((s) => runEntry(s, false)), ['recorded', 'recorded', 'imported', 'imported']);
});

Deno.test('localDateTime reads the wall clock of the zone, midnight as 00:00, across a clock change', () => {
  assertEquals(localDateTime(Date.parse('2026-12-18T03:30:00Z'), 'America/New_York'), { date: '2026-12-17', time: '22:30' });
  assertEquals(localDateTime(Date.parse('2026-12-18T05:00:00Z'), 'America/New_York'), { date: '2026-12-18', time: '00:00' });
  assertEquals(localDateTime(Date.parse('2026-11-01T06:30:00Z'), 'America/New_York'), { date: '2026-11-01', time: '01:30' });
});

Deno.test('resourceUrl appends the function path once, whatever the trailing slash', () => {
  assertEquals(resourceUrl('https://ref.supabase.co'), 'https://ref.supabase.co/functions/v1/mcp');
  assertEquals(resourceUrl('http://127.0.0.1:24321/'), 'http://127.0.0.1:24321/functions/v1/mcp');
});

Deno.test('protected resource metadata names this project\'s Auth as the only authorization server', () => {
  const r = 'https://ref.supabase.co/functions/v1/mcp';
  assertEquals(protectedResourceMetadata(r), {
    resource: r,
    authorization_servers: ['https://ref.supabase.co/auth/v1'],
    bearer_methods_supported: ['header'],
    resource_name: 'Threkir',
  });
  assertEquals(protectedResourceMetadataUrl(r), `${r}/.well-known/oauth-protected-resource`);
  assertEquals(isProtectedResourceMetadataPath('/mcp/.well-known/oauth-protected-resource'), true);
  assertEquals(isProtectedResourceMetadataPath('/mcp'), false);
});

Deno.test('connectorClaims accepts an OAuth client token', () => {
  assertEquals(connectorClaims(jwt(OAUTH)), { userId: 'u1', clientId: 'c1', expiresAt: 2_000_000_000 });
});

Deno.test('connectorClaims refuses a first-party app session (no client_id)', () => {
  const { client_id: _drop, ...session } = OAUTH;
  assertEquals(connectorClaims(jwt(session)), null);
  assertEquals(connectorClaims(jwt({ ...OAUTH, client_id: '' })), null);
});

Deno.test('connectorClaims refuses anon / service roles, missing sub or exp, and garbage', () => {
  assertEquals(connectorClaims(jwt({ ...OAUTH, role: 'anon' })), null);
  assertEquals(connectorClaims(jwt({ ...OAUTH, role: 'service_role' })), null);
  // A client token the hook did not rewrite (hook off): full user power, refused.
  assertEquals(connectorClaims(jwt({ ...OAUTH, role: 'authenticated' })), null);
  assertEquals(connectorClaims(jwt({ ...OAUTH, sub: undefined })), null);
  assertEquals(connectorClaims(jwt({ ...OAUTH, exp: '2000000000' })), null);
  assertEquals(connectorClaims('not-a-jwt'), null);
  assertEquals(connectorClaims('a.%%%.c'), null);
});

Deno.test('parseAllowedOrigins: unset keeps the defaults, set replaces them, empty allows none', () => {
  const defaults = ['https://claude.ai'];
  assertEquals(parseAllowedOrigins(undefined, defaults), defaults);
  assertEquals(parseAllowedOrigins(' https://a.example , https://b.example,', defaults), ['https://a.example', 'https://b.example']);
  assertEquals(parseAllowedOrigins('', defaults), []);
});

Deno.test('originAllowed: no Origin passes, a listed one passes, any other fails', () => {
  assertEquals(originAllowed(null, ['https://claude.ai']), true);
  assertEquals(originAllowed('https://claude.ai', ['https://claude.ai']), true);
  assertEquals(originAllowed('https://evil.example', ['https://claude.ai']), false);
});

Deno.test('summarizeRun returns rounded summary fields only', () => {
  const s = summarizeRun({
    id: 'r1',
    started_at: '2026-12-10T07:00:00Z',
    activity_type: 'run',
    distance_m: 10_123,
    duration_s: 3000,
    elevation_gain_m: 87.6,
    is_dnf: false,
    source: 'app',
  }, 'UTC', false);
  assertEquals(s, {
    run_id: 'r1',
    started_at: '2026-12-10T07:00:00Z',
    local_date: '2026-12-10',
    local_time: '07:00',
    activity_type: 'run',
    distance_km: 10.12,
    duration_s: 3000,
    pace_s_per_km: 296,
    elevation_gain_m: 88,
    did_not_finish: false,
    source: 'app',
    entry: 'recorded',
  });
});

Deno.test('summarizeRun has no pace for a zero-distance activity', () => {
  const s = summarizeRun({
    id: 'r2',
    started_at: '2026-12-10T07:00:00Z',
    activity_type: 'yoga',
    distance_m: 0,
    duration_s: 1800,
    elevation_gain_m: null,
    is_dnf: false,
    source: 'app',
  }, 'UTC', false);
  assertEquals(s.pace_s_per_km, null);
  assertEquals(s.elevation_gain_m, null);
});

Deno.test('summarizeRun gives a repaired 864000 s run no duration and no pace', () => {
  const s = summarizeRun({
    id: 'r3',
    started_at: '2026-12-10T07:00:00Z',
    activity_type: 'run',
    distance_m: 5000,
    duration_s: 864_000,
    elevation_gain_m: null,
    is_dnf: false,
    source: 'app',
  }, 'UTC', false);
  assertEquals([s.duration_s, s.pace_s_per_km], [null, null]);
});

Deno.test('sessionCheckFromStatus: 200 is live, 401/403 (revoked or bad) invalid, anything else throws', () => {
  assertEquals(sessionCheckFromStatus(200), 'live');
  assertEquals(sessionCheckFromStatus(401), 'invalid');
  assertEquals(sessionCheckFromStatus(403), 'invalid');
  for (const s of [400, 429, 500, 502, 504]) assertThrows(() => sessionCheckFromStatus(s), Error, `auth_user_check_failed:${s}`);
});

Deno.test('quoted keeps a name on one line with no hidden or direction-changing character', () => {
  assertEquals(quoted('Cut"\n\u202Enow\u200B \u{E0041}\u061Cdelete'), '"Cut\' now delete"');
});
