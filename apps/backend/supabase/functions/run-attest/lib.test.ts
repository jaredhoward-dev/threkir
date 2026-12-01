/// run-attest's pure pieces: the body shape, the bound hash, the Play
/// Integrity verdict decision table, and the Google calls against a faked
/// `fetch` (decisions § 2670). No network.
///
/// Run with `cd apps/backend && deno test supabase/functions/run-attest/`.

import { assert, assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  attestRequestHash,
  decodePlayIntegrityToken,
  evaluatePlayVerdict,
  GOOGLE_TOKEN_URL,
  googleAccessToken,
  MAX_TOKEN_AGE_MS,
  PACKAGE_NAME,
  attestedBy,
  parseAttestBody,
  parseServiceAccount,
  PLAY_INTEGRITY_SCOPE,
  resetAccessTokenCache,
  sha256HexOf,
} from './lib.ts';

const RUN = '5b000000-0000-4000-8000-000000000001';
const NOW = Date.parse('2026-11-30T12:00:00Z');
const HASH = 'a'.repeat(64);

function payload(over: {
  requestDetails?: unknown;
  appIntegrity?: unknown;
  deviceIntegrity?: unknown;
  accountDetails?: unknown;
} = {}): unknown {
  return {
    requestDetails: {
      requestPackageName: PACKAGE_NAME,
      requestHash: HASH,
      timestampMillis: String(NOW - 5_000),
    },
    appIntegrity: { appRecognitionVerdict: 'PLAY_RECOGNIZED', packageName: PACKAGE_NAME, versionCode: '42' },
    deviceIntegrity: { deviceRecognitionVerdict: ['MEETS_DEVICE_INTEGRITY'] },
    accountDetails: { appLicensingVerdict: 'LICENSED' },
    ...over,
  };
}

Deno.test('parseAttestBody: accepts the contract and lower-cases the id', () => {
  const r = parseAttestBody({ run_id: RUN.toUpperCase(), platform: 'play_integrity', token: 'tok' });
  assert(r.ok);
  if (r.ok) assertEquals(r.request, { runId: RUN, platform: 'play_integrity', token: 'tok', via: null });
});

const KEY_ID = btoa(String.fromCharCode(...new Uint8Array(32).fill(7)));

Deno.test('parseAttestBody: an App Attest body carries its key id and kind', () => {
  const r = parseAttestBody({ run_id: RUN, platform: 'app_attest', token: 'obj', key_id: KEY_ID, kind: 'attestation' });
  assertEquals(r, {
    ok: true,
    request: { runId: RUN, platform: 'app_attest', token: 'obj', keyId: KEY_ID, kind: 'attestation', via: null },
  });
});

Deno.test('parseAttestBody: via paired_phone is carried as a claim (decisions § 2677)', () => {
  assertEquals(parseAttestBody({ run_id: RUN, platform: 'play_integrity', token: 'tok', via: 'paired_phone' }), {
    ok: true,
    request: { runId: RUN, platform: 'play_integrity', token: 'tok', via: 'paired_phone' },
  });
  assertEquals(
    parseAttestBody({ run_id: RUN, platform: 'app_attest', token: 'o', key_id: KEY_ID, kind: 'assertion', via: 'paired_phone' }),
    {
      ok: true,
      request: { runId: RUN, platform: 'app_attest', token: 'o', keyId: KEY_ID, kind: 'assertion', via: 'paired_phone' },
    },
  );
});

Deno.test('parseAttestBody: refuses each malformed field', () => {
  assertEquals(parseAttestBody(null), { ok: false, error: 'invalid_body' });
  assertEquals(parseAttestBody([]), { ok: false, error: 'invalid_body' });
  assertEquals(parseAttestBody({ run_id: 'x', platform: 'play_integrity', token: 't' }), {
    ok: false,
    error: 'invalid_run_id',
  });
  assertEquals(parseAttestBody({ run_id: RUN, platform: 'safetynet', token: 't' }), {
    ok: false,
    error: 'invalid_platform',
  });
  assertEquals(parseAttestBody({ run_id: RUN, platform: 'app_attest', token: 't', kind: 'assertion' }), {
    ok: false,
    error: 'invalid_key_id',
  });
  // KEY_ID ends in 'c=' (low bits clear); 'd=' decodes to the same bytes.
  const twin = KEY_ID.slice(0, 42) + 'd=';
  assertEquals(parseAttestBody({ run_id: RUN, platform: 'app_attest', token: 't', key_id: twin, kind: 'assertion' }), {
    ok: false,
    error: 'invalid_key_id',
  });
  assertEquals(parseAttestBody({ run_id: RUN, platform: 'app_attest', token: 't', key_id: KEY_ID, kind: 'x' }), {
    ok: false,
    error: 'invalid_kind',
  });
  assertEquals(parseAttestBody({ run_id: RUN, platform: 'play_integrity', token: 't', via: 'watch' }), {
    ok: false,
    error: 'invalid_via',
  });
  assertEquals(parseAttestBody({ run_id: RUN, platform: 'play_integrity', token: '' }), {
    ok: false,
    error: 'invalid_token',
  });
  assertEquals(parseAttestBody({ run_id: RUN, platform: 'play_integrity', token: 'x'.repeat(13_000) }), {
    ok: false,
    error: 'invalid_token',
  });
});

Deno.test('attestedBy: derived from the source and platform, the via claim only checked (decisions § 2677)', () => {
  assertEquals(attestedBy('app', 'play_integrity', null), 'recorder');
  assertEquals(attestedBy('app', 'app_attest', null), 'recorder');
  assertEquals(attestedBy('app', 'app_attest', 'paired_phone'), null);
  assertEquals(attestedBy('app', 'play_integrity', 'paired_phone'), null);
  // App Attest on a watch run is the relaying iPhone's, claimed or not.
  assertEquals(attestedBy('watch', 'app_attest', 'paired_phone'), 'paired_phone');
  assertEquals(attestedBy('watch', 'app_attest', null), 'paired_phone');
  // No Android phone relays a Wear OS run: Play Integrity on one is the watch's own.
  assertEquals(attestedBy('watch', 'play_integrity', null), 'recorder');
  assertEquals(attestedBy('watch', 'play_integrity', 'paired_phone'), null);
  assertEquals(attestedBy('strava', 'play_integrity', null), null);
  assertEquals(attestedBy('healthkit', 'app_attest', null), null);
});

Deno.test('attestRequestHash: the documented derivation, pinned', async () => {
  const track = await sha256HexOf(new TextEncoder().encode('[]'));
  const h = await attestRequestHash(RUN, track);
  assertEquals(h, await sha256HexOf(new TextEncoder().encode(`threkir-run-attest-v1:${RUN}:${track}`)));
  assertEquals(h.length, 64);
  // The id is case-folded, so a client sending an upper-case uuid binds the same.
  assertEquals(await attestRequestHash(RUN.toUpperCase(), track), h);
});

Deno.test('evaluatePlayVerdict: a clean verdict passes and summarises', () => {
  const s = evaluatePlayVerdict(payload(), HASH, NOW);
  assertEquals(s, {
    passed: true,
    reasons: [],
    appVerdict: 'PLAY_RECOGNIZED',
    deviceVerdicts: ['MEETS_DEVICE_INTEGRITY'],
    licensingVerdict: 'LICENSED',
    tokenIssuedAt: new Date(NOW - 5_000).toISOString(),
  });
});

Deno.test('evaluatePlayVerdict: strong integrity alone passes the device row', () => {
  const s = evaluatePlayVerdict(
    payload({ deviceIntegrity: { deviceRecognitionVerdict: ['MEETS_STRONG_INTEGRITY'] } }),
    HASH,
    NOW,
  );
  assert(s.passed);
});

const table: Array<[string, unknown, string[]]> = [
  ['basic integrity only', payload({ deviceIntegrity: { deviceRecognitionVerdict: ['MEETS_BASIC_INTEGRITY'] } }), [
    'device_integrity',
  ]],
  ['no device labels', payload({ deviceIntegrity: {} }), ['device_integrity']],
  ['virtual integrity only', payload({ deviceIntegrity: { deviceRecognitionVerdict: ['MEETS_VIRTUAL_INTEGRITY'] } }), [
    'device_integrity',
  ]],
  ['unrecognised build', payload({ appIntegrity: { appRecognitionVerdict: 'UNRECOGNIZED_VERSION' } }), [
    'app_not_recognized',
  ]],
  ['app unevaluated', payload({ appIntegrity: { appRecognitionVerdict: 'UNEVALUATED' } }), ['app_not_recognized']],
  [
    'another package recognised',
    payload({ appIntegrity: { appRecognitionVerdict: 'PLAY_RECOGNIZED', packageName: 'com.example' } }),
    ['app_not_recognized'],
  ],
  ['unlicensed install', payload({ accountDetails: { appLicensingVerdict: 'UNLICENSED' } }), ['unlicensed']],
  ['licensing unevaluated', payload({ accountDetails: { appLicensingVerdict: 'UNEVALUATED' } }), ['unlicensed']],
  [
    'nonce bound to other bytes',
    payload({
      requestDetails: { requestPackageName: PACKAGE_NAME, requestHash: 'b'.repeat(64), timestampMillis: String(NOW) },
    }),
    ['request_hash_mismatch'],
  ],
  [
    'asked for by another package',
    payload({ requestDetails: { requestPackageName: 'com.example', requestHash: HASH, timestampMillis: String(NOW) } }),
    ['package_mismatch'],
  ],
  [
    'stale token',
    payload({
      requestDetails: {
        requestPackageName: PACKAGE_NAME,
        requestHash: HASH,
        timestampMillis: String(NOW - MAX_TOKEN_AGE_MS - 1),
      },
    }),
    ['stale_token'],
  ],
  [
    'token from the future',
    payload({
      requestDetails: { requestPackageName: PACKAGE_NAME, requestHash: HASH, timestampMillis: String(NOW + 120_000) },
    }),
    ['future_token'],
  ],
  [
    'timestamp not a number',
    payload({ requestDetails: { requestPackageName: PACKAGE_NAME, requestHash: HASH, timestampMillis: 'soon' } }),
    ['malformed'],
  ],
  ['no request details', payload({ requestDetails: undefined }), ['malformed']],
  [
    // What a replayed token decodes to (verdicts page): device cleared, app
    // and licensing UNEVALUATED.
    'replayed token',
    payload({
      appIntegrity: { appRecognitionVerdict: 'UNEVALUATED' },
      deviceIntegrity: {},
      accountDetails: { appLicensingVerdict: 'UNEVALUATED' },
    }),
    ['app_not_recognized', 'device_integrity', 'unlicensed'],
  ],
];

for (const [name, p, reasons] of table) {
  Deno.test(`evaluatePlayVerdict: ${name} fails with ${reasons.join(', ')}`, () => {
    const s = evaluatePlayVerdict(p, HASH, NOW);
    assertEquals(s.passed, false);
    assertEquals(s.reasons, reasons);
  });
}

Deno.test('evaluatePlayVerdict: a non-object payload fails every row', () => {
  const s = evaluatePlayVerdict('garbage', HASH, NOW);
  assertEquals(s.passed, false);
  assertEquals(s.reasons, ['malformed', 'app_not_recognized', 'device_integrity', 'unlicensed']);
});

// ─── Google calls ──────────────────────────────────────────────────────────

async function testServiceAccount(): Promise<{ sa: { client_email: string; private_key: string }; pub: CryptoKey }> {
  const pair = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  );
  const der = new Uint8Array(await crypto.subtle.exportKey('pkcs8', pair.privateKey));
  let s = '';
  for (const b of der) s += String.fromCharCode(b);
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(s).replace(/(.{64})/g, '$1\n')}\n-----END PRIVATE KEY-----\n`;
  return { sa: { client_email: 'verifier@example.iam.gserviceaccount.com', private_key: pem }, pub: pair.publicKey };
}

function b64urlDecode(s: string): Uint8Array<ArrayBuffer> {
  const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (s.length % 4)) % 4));
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

Deno.test('parseServiceAccount: needs client_email and private_key', () => {
  assertEquals(parseServiceAccount(undefined), null);
  assertEquals(parseServiceAccount('not json'), null);
  assertEquals(parseServiceAccount('{"client_email":"a"}'), null);
  assertEquals(parseServiceAccount('{"client_email":"a","private_key":"k","x":1}'), {
    client_email: 'a',
    private_key: 'k',
  });
});

Deno.test('googleAccessToken: signs a verifiable JWT-bearer assertion and caches the token', async () => {
  resetAccessTokenCache();
  const { sa, pub } = await testServiceAccount();
  let calls = 0;
  const fakeFetch = async (url: string, init?: RequestInit): Promise<Response> => {
    calls++;
    assertEquals(url, GOOGLE_TOKEN_URL);
    const form = new URLSearchParams(String(init?.body));
    assertEquals(form.get('grant_type'), 'urn:ietf:params:oauth:grant-type:jwt-bearer');
    const [h, c, sig] = form.get('assertion')!.split('.');
    const claims = JSON.parse(new TextDecoder().decode(b64urlDecode(c)));
    assertEquals(claims.iss, sa.client_email);
    assertEquals(claims.scope, PLAY_INTEGRITY_SCOPE);
    assertEquals(claims.aud, GOOGLE_TOKEN_URL);
    assert(
      await crypto.subtle.verify('RSASSA-PKCS1-v1_5', pub, b64urlDecode(sig), new TextEncoder().encode(`${h}.${c}`)),
    );
    return Response.json({ access_token: 'ya29.test', expires_in: 3600 });
  };
  assertEquals(await googleAccessToken(sa, fakeFetch, NOW), 'ya29.test');
  assertEquals(await googleAccessToken(sa, fakeFetch, NOW + 1000), 'ya29.test');
  assertEquals(calls, 1);
  resetAccessTokenCache();
});

Deno.test('googleAccessToken: a refused exchange throws', async () => {
  resetAccessTokenCache();
  const { sa } = await testServiceAccount();
  await assertRejects(() => googleAccessToken(sa, async () => new Response('no', { status: 401 }), NOW));
});

Deno.test('decodePlayIntegrityToken: posts the token to the package endpoint and returns the payload', async () => {
  const fakeFetch = async (url: string, init?: RequestInit): Promise<Response> => {
    assertEquals(url, `https://playintegrity.googleapis.com/v1/${PACKAGE_NAME}:decodeIntegrityToken`);
    assertEquals((init?.headers as Record<string, string>).Authorization, 'Bearer ya29.test');
    assertEquals(JSON.parse(String(init?.body)), { integrity_token: 'tok' });
    return Response.json({ tokenPayloadExternal: payload() });
  };
  assertEquals(await decodePlayIntegrityToken('tok', 'ya29.test', fakeFetch), payload());
});

Deno.test('decodePlayIntegrityToken: an HTTP error or a missing payload throws', async () => {
  await assertRejects(() => decodePlayIntegrityToken('tok', 'a', async () => new Response('', { status: 400 })));
  await assertRejects(() => decodePlayIntegrityToken('tok', 'a', async () => Response.json({})));
});
