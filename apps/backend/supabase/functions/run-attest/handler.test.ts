/// run-attest's handler against injected deps: the gate, ownership, the hash
/// the token must be bound to (recomputed from the stored bytes), and what is
/// stored (decisions § 2670). No stack, no network.
///
/// Run with `cd apps/backend && deno test supabase/functions/run-attest/`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fixture } from './testdata/app_attest_fixture.ts';
import { type AppAttestDeps, makeRunAttestHandler, type RunAttestDeps, type RunAttestSource } from './handler.ts';
import { pemToDer } from './app_attest.ts';
import { attestedBy, attestRequestHash, PACKAGE_NAME, sha256HexOf, type VerdictSummary } from './lib.ts';

const RUN = '5b000000-0000-4000-8000-000000000001';
const OWNER = '5a000000-0000-4000-8000-0000000000a1';
const NOW = Date.parse('2026-11-30T12:00:00Z');
const TRACK = new TextEncoder().encode('[{"lat":37.5,"lng":-77.5}]');

async function boundHash(bytes: Uint8Array<ArrayBuffer> = TRACK): Promise<string> {
  return attestRequestHash(RUN, await sha256HexOf(bytes));
}

function verdict(requestHash: string): unknown {
  return {
    requestDetails: { requestPackageName: PACKAGE_NAME, requestHash, timestampMillis: String(NOW - 1000) },
    appIntegrity: { appRecognitionVerdict: 'PLAY_RECOGNIZED', packageName: PACKAGE_NAME },
    deviceIntegrity: { deviceRecognitionVerdict: ['MEETS_DEVICE_INTEGRITY'] },
    accountDetails: { appLicensingVerdict: 'LICENSED' },
  };
}

interface Harness {
  deps: RunAttestDeps;
  recorded: Array<{ trackVersion: string; summary: VerdictSummary }>;
  decoded: string[];
}

function harness(over: Partial<RunAttestDeps> & { payload?: unknown; src?: RunAttestSource | null } = {}): Harness {
  const recorded: Harness['recorded'] = [];
  const decoded: string[] = [];
  const src: RunAttestSource | null = over.src === undefined
    ? { user_id: OWNER, source: 'app', track_url: `${OWNER}/${RUN}.json.gz`, track_version: 'v1' }
    : over.src;
  const deps: RunAttestDeps = {
    resolveUser: async () => OWNER,
    attestationEnabled: async () => true,
    limitUser: async () => null,
    runSource: async () => src,
    trackBytes: async () => TRACK,
    decodeToken: async (token) => {
      decoded.push(token);
      return over.payload ?? verdict(await boundHash());
    },
    record: async (_r, trackVersion, summary) => {
      recorded.push({ trackVersion, summary });
      return 'recorded';
    },
    appAttest: null,
    now: () => NOW,
    ...over,
  };
  return { deps, recorded, decoded };
}

function post(body: unknown): Request {
  return new Request('http://x/run-attest', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: 'Bearer user.jwt' },
    body: JSON.stringify(body),
  });
}

const BODY = { run_id: RUN, platform: 'play_integrity', token: 'integrity.token' };

Deno.test('a bound, clean verdict is recorded as passed against the hashed version', async () => {
  const h = harness();
  const res = await makeRunAttestHandler(h.deps)(post(BODY));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true });
  assertEquals(h.decoded, ['integrity.token']);
  assertEquals(h.recorded.length, 1);
  assertEquals(h.recorded[0].trackVersion, 'v1');
  assert(h.recorded[0].summary.passed);
});

Deno.test('flag off: 409 and Google is never called', async () => {
  const h = harness({ attestationEnabled: async () => false });
  const res = await makeRunAttestHandler(h.deps)(post(BODY));
  assertEquals(res.status, 409);
  assertEquals(await res.json(), { error: 'attestation_disabled' });
  assertEquals(h.decoded, []);
  assertEquals(h.recorded, []);
});

Deno.test('a token bound to other bytes is recorded as failed, and the caller is not told why', async () => {
  const h = harness({ payload: verdict(await boundHash(new TextEncoder().encode('[]'))) });
  const res = await makeRunAttestHandler(h.deps)(post(BODY));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true });
  assertEquals(h.recorded[0].summary.passed, false);
  assertEquals(h.recorded[0].summary.reasons, ['request_hash_mismatch']);
});

Deno.test('another user\'s run answers as missing, before any Google call', async () => {
  const h = harness({ src: { user_id: 'someone-else', source: 'app', track_url: 'p', track_version: 'v1' } });
  const res = await makeRunAttestHandler(h.deps)(post(BODY));
  assertEquals(res.status, 404);
  assertEquals(h.decoded, []);
});

Deno.test('an unknown run answers as missing', async () => {
  const h = harness({ src: null });
  assertEquals((await makeRunAttestHandler(h.deps)(post(BODY))).status, 404);
});

Deno.test('only runs the phone or a watch recorded live are attestable', async () => {
  const h = harness({ src: { user_id: OWNER, source: 'strava', track_url: 'p', track_version: 'v1' } });
  const res = await makeRunAttestHandler(h.deps)(post(BODY));
  assertEquals(res.status, 422);
  assertEquals(h.decoded, []);
});

// Decisions § 2677: an Apple Watch run reaches the server only through the
// paired iPhone, which attests the bytes it uploaded.
const WATCH_SRC: RunAttestSource = { user_id: OWNER, source: 'watch', track_url: `${OWNER}/${RUN}.json.gz`, track_version: 'v1' };

Deno.test('a Play Integrity relay claim on a watch run is refused: no Android phone relays one', async () => {
  const h = harness({ src: WATCH_SRC });
  const res = await makeRunAttestHandler(h.deps)(post({ ...BODY, via: 'paired_phone' }));
  assertEquals(res.status, 422);
  assertEquals(await res.json(), { error: 'not_attestable' });
  assertEquals(h.decoded, []);
  assertEquals(h.recorded, []);
});

Deno.test('a Play Integrity token on a watch run with no relay claim is the watch\'s own and is recorded', async () => {
  const h = harness({ src: WATCH_SRC });
  assertEquals((await makeRunAttestHandler(h.deps)(post(BODY))).status, 200);
  assert(h.recorded[0].summary.passed);
});

// Decisions § 2682: a Wear OS watch uploads its own run and attests it with
// Play Integrity on the watch, so the body carries no `via` and the derived
// attester is the recorder.
Deno.test('a Wear OS run the watch attested itself reaches the database with no relay claim', async () => {
  const seen: unknown[] = [];
  const h = harness({ src: WATCH_SRC, record: async (r) => (seen.push(r), 'recorded') });
  assertEquals((await makeRunAttestHandler(h.deps)(post(BODY))).status, 200);
  assertEquals(seen.length, 1);
  assertEquals((seen[0] as { platform: string; via: unknown }).platform, 'play_integrity');
  assertEquals((seen[0] as { platform: string; via: unknown }).via, null);
  assertEquals(attestedBy('watch', 'play_integrity', null), 'recorder');
});

Deno.test('a phone\'s own run cannot claim a relay: 422 before Google', async () => {
  const h = harness();
  const res = await makeRunAttestHandler(h.deps)(post({ ...BODY, via: 'paired_phone' }));
  assertEquals(res.status, 422);
  assertEquals(await res.json(), { error: 'not_attestable' });
  assertEquals(h.decoded, []);
  assertEquals(h.recorded, []);
});

Deno.test('an unknown via value is 400 invalid_via before anything runs', async () => {
  const h = harness({ src: WATCH_SRC });
  const res = await makeRunAttestHandler(h.deps)(post({ ...BODY, via: 'watch' }));
  assertEquals(res.status, 400);
  assertEquals(await res.json(), { error: 'invalid_via' });
  assertEquals(h.recorded, []);
});

Deno.test('a run whose track is not uploaded yet answers 409', async () => {
  const h = harness({ src: { user_id: OWNER, source: 'app', track_url: 'p', track_version: null } });
  assertEquals((await makeRunAttestHandler(h.deps)(post(BODY))).status, 409);
});

Deno.test('unconfigured credentials: 503 not_configured', async () => {
  const h = harness({ decodeToken: null });
  const res = await makeRunAttestHandler(h.deps)(post(BODY));
  assertEquals(res.status, 503);
  assertEquals(await res.json(), { error: 'not_configured' });
});

Deno.test('a Google failure records nothing and answers 502', async () => {
  const h = harness({
    decodeToken: async () => {
      throw new Error('decodeIntegrityToken 500');
    },
  });
  assertEquals((await makeRunAttestHandler(h.deps)(post(BODY))).status, 502);
  assertEquals(h.recorded, []);
});

Deno.test('bytes changed under the check: 409 stale', async () => {
  const h = harness({ record: async () => 'stale' });
  const res = await makeRunAttestHandler(h.deps)(post(BODY));
  assertEquals(res.status, 409);
  assertEquals(await res.json(), { error: 'stale' });
});

Deno.test('signed out: 401 before the gate is read', async () => {
  let gateRead = false;
  const h = harness({
    resolveUser: async () => null,
    attestationEnabled: async () => {
      gateRead = true;
      return true;
    },
  });
  assertEquals((await makeRunAttestHandler(h.deps)(post(BODY))).status, 401);
  assertEquals(gateRead, false);
});

Deno.test('the rate limit answers for itself', async () => {
  const h = harness({ limitUser: async () => Response.json({ error: 'rate_limited' }, { status: 429 }) });
  assertEquals((await makeRunAttestHandler(h.deps)(post(BODY))).status, 429);
  assertEquals(h.decoded, []);
});

Deno.test('a malformed body and a wrong method are refused before anything runs', async () => {
  const h = harness({ resolveUser: async () => { throw new Error('must not run'); } });
  const handler = makeRunAttestHandler(h.deps);
  assertEquals((await handler(post({ run_id: 'x', platform: 'play_integrity', token: 't' }))).status, 400);
  assertEquals((await handler(new Request('http://x/run-attest'))).status, 405);
});

Deno.test('unreadable stored bytes: 422, nothing decoded', async () => {
  const h = harness({ trackBytes: async () => null });
  assertEquals((await makeRunAttestHandler(h.deps)(post(BODY))).status, 422);
  assertEquals(h.decoded, []);
});

// ─── iOS App Attest (decisions § 2671) ────────────────────────────────────
// The fixture's request hash is boundHash() for TRACK, under a generated test
// CA (testdata/gen_app_attest_fixture.py).

const fx = fixture;

function keyStore(taken = false, allowDevelopment = false) {
  const keys = new Map<
    string,
    { userId: string; publicKey: string; counter: number; environment: 'production' | 'development' }
  >();
  const deps: AppAttestDeps = {
    config: { appId: fx.appId, allowDevelopment, rootDer: pemToDer(fx.rootPem) },
    key: async (keyId, userId) => {
      const k = keys.get(keyId);
      return k && k.userId === userId
        ? { publicKey: k.publicKey, counter: k.counter, environment: k.environment }
        : null;
    },
    registerKey: async (keyId, userId, publicKey, environment) => {
      if (taken) return 'taken';
      if (!keys.has(keyId)) keys.set(keyId, { userId, publicKey, counter: 0, environment });
      return 'registered';
    },
    advanceCounter: async (keyId, userId, counter) => {
      const k = keys.get(keyId);
      if (!k || k.userId !== userId || k.counter >= counter) return false;
      k.counter = counter;
      return true;
    },
  };
  return { deps, keys };
}

const attestBody = (kind: 'attestation' | 'assertion', token: string) => ({
  run_id: RUN,
  platform: 'app_attest',
  token,
  key_id: fx.production.keyId,
  kind,
});

Deno.test('the fixture is bound to this run and track', async () => {
  assertEquals(fx.requestHash, await boundHash());
});

Deno.test('app_attest: attestation registers the key, then assertions pass once each', async () => {
  const store = keyStore();
  const h = harness({ appAttest: store.deps });
  const handler = makeRunAttestHandler(h.deps);
  assertEquals((await handler(post(attestBody('attestation', fx.production.attestation)))).status, 200);
  assertEquals(h.recorded[0].summary, {
    passed: true,
    reasons: [],
    appVerdict: 'production',
    deviceVerdicts: ['attestation'],
    licensingVerdict: null,
    tokenIssuedAt: null,
  });
  assertEquals(store.keys.get(fx.production.keyId)?.userId, OWNER);
  assertEquals((await handler(post(attestBody('assertion', fx.assertions.counter1)))).status, 200);
  assert(h.recorded[1].summary.passed);
  assertEquals(h.recorded[1].summary.deviceVerdicts, ['assertion']);
  assertEquals(h.recorded[1].summary.appVerdict, 'production');
  // The same assertion again is a replay: recorded, failed on the counter.
  assertEquals((await handler(post(attestBody('assertion', fx.assertions.counter1)))).status, 200);
  assertEquals(h.recorded[2].summary.reasons, ['counter']);
  assertEquals(h.decoded, []);
});

Deno.test('app_attest: the iPhone attests a relayed Apple Watch run with its own key', async () => {
  const store = keyStore();
  const h = harness({ appAttest: store.deps, src: WATCH_SRC });
  const res = await makeRunAttestHandler(h.deps)(
    post({ ...attestBody('attestation', fx.production.attestation), via: 'paired_phone' }),
  );
  assertEquals(res.status, 200);
  assert(h.recorded[0].summary.passed);
  assertEquals(store.keys.get(fx.production.keyId)?.userId, OWNER);
});

Deno.test('app_attest: a watch run without a via claim is still accepted (the attester is derived)', async () => {
  const store = keyStore();
  const h = harness({ appAttest: store.deps, src: WATCH_SRC });
  const res = await makeRunAttestHandler(h.deps)(post(attestBody('attestation', fx.production.attestation)));
  assertEquals(res.status, 200);
  assert(h.recorded[0].summary.passed);
});

Deno.test('app_attest: bytes other than the attested ones fail the nonce', async () => {
  const store = keyStore();
  const h = harness({ appAttest: store.deps, trackBytes: async () => new TextEncoder().encode('[]') });
  assertEquals((await makeRunAttestHandler(h.deps)(post(attestBody('attestation', fx.production.attestation)))).status, 200);
  assertEquals(h.recorded[0].summary.reasons, ['nonce_mismatch']);
  assertEquals(store.keys.size, 0);
});

Deno.test('app_attest: a key another account registered is not taken over', async () => {
  const h = harness({ appAttest: keyStore(true).deps });
  await makeRunAttestHandler(h.deps)(post(attestBody('attestation', fx.production.attestation)));
  assertEquals(h.recorded[0].summary.reasons, ['key_taken']);
});

Deno.test('app_attest: an assertion by an unregistered key is 409 unknown_key, nothing recorded', async () => {
  const h = harness({ appAttest: keyStore().deps });
  const res = await makeRunAttestHandler(h.deps)(post(attestBody('assertion', fx.assertions.counter1)));
  assertEquals(res.status, 409);
  assertEquals(await res.json(), { error: 'unknown_key' });
  assertEquals(h.recorded, []);
});

Deno.test('app_attest: no App ID configured is 503 before the track is read', async () => {
  let read = false;
  const h = harness({
    trackBytes: async () => {
      read = true;
      return TRACK;
    },
  });
  const res = await makeRunAttestHandler(h.deps)(post(attestBody('attestation', fx.production.attestation)));
  assertEquals(res.status, 503);
  assertEquals(await res.json(), { error: 'not_configured' });
  assertEquals(read, false);
});

Deno.test('app_attest: a key-store failure is 503 and records nothing', async () => {
  const store = keyStore();
  const h = harness({ appAttest: { ...store.deps, key: () => Promise.reject(new Error('db')) } });
  const res = await makeRunAttestHandler(h.deps)(post(attestBody('assertion', fx.assertions.counter1)));
  assertEquals(res.status, 503);
  assertEquals(h.recorded, []);
});

Deno.test('app_attest: a development key asserts only while development keys are allowed', async () => {
  const store = keyStore();
  const h = harness({ appAttest: store.deps });
  const handler = makeRunAttestHandler(h.deps);
  await handler(post(attestBody('attestation', fx.production.attestation)));
  // As if registered under APP_ATTEST_ALLOW_DEVELOPMENT=true, since turned off.
  store.keys.get(fx.production.keyId)!.environment = 'development';
  await handler(post(attestBody('assertion', fx.assertions.counter1)));
  assertEquals(h.recorded[1].summary.passed, false);
  assertEquals(h.recorded[1].summary.reasons, ['environment']);
  assertEquals(h.recorded[1].summary.appVerdict, 'development');
  assertEquals(store.keys.get(fx.production.keyId)!.counter, 0);

  const allowed = keyStore(false, true);
  const h2 = harness({ appAttest: allowed.deps });
  const handler2 = makeRunAttestHandler(h2.deps);
  await handler2(post(attestBody('attestation', fx.production.attestation)));
  allowed.keys.get(fx.production.keyId)!.environment = 'development';
  await handler2(post(attestBody('assertion', fx.assertions.counter1)));
  assert(h2.recorded[1].summary.passed);
  assertEquals(h2.recorded[1].summary.appVerdict, 'development');
});
