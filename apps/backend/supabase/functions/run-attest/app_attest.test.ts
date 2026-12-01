/// App Attest verification (decisions § 2671) against a generated test CA
/// chain (`testdata/gen_app_attest_fixture.py`): a real device attestation
/// cannot be produced offline. The pinned Apple root is checked on its own.
///
/// Run with `cd apps/backend && deno test supabase/functions/run-attest/`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { fixture } from './testdata/app_attest_fixture.ts';
import {
  APPLE_APP_ATTEST_ROOT_PEM,
  b64ToBytes,
  bytesToB64,
  decodeCbor,
  derSignatureToRaw,
  hexToBytes,
  isCa,
  isCanonicalKeyId,
  LEAF_EXPIRY_GRACE_MS,
  parseCertificate,
  pemToDer,
  verifyAssertion,
  verifyAttestation,
} from './app_attest.ts';

const fx = fixture;

const NOW = Date.parse('2026-11-30T12:00:00Z');
// Built per test, not at load: the vacuity guard swaps every module for a
// twin whose consts are undefined, and a throw at load would leave the tests
// unrun instead of failing (apps/backend/CLAUDE.md, edge function vacuity).
const cdh = () => hexToBytes(fx.requestHash);
const config = () => ({ appId: fx.appId, allowDevelopment: false, rootDer: pemToDer(fx.rootPem) });

Deno.test('the pinned Apple root parses as a self-signed P-384 CA valid to 2045', async () => {
  const der = pemToDer(APPLE_APP_ATTEST_ROOT_PEM);
  const root = parseCertificate(der);
  assertEquals(root.curve.name, 'P-384');
  assertEquals(root.sigHash, 'SHA-384');
  assertEquals(root.notAfter, Date.UTC(2045, 2, 15));
  assertEquals(root.issuer, root.subject);
  const fp = new Uint8Array(await crypto.subtle.digest('SHA-256', der));
  assertEquals(
    Array.from(fp, (b) => b.toString(16).padStart(2, '0')).join(''),
    '1cb9823ba28ba6ad2d33a006941de2ae4f513ef1d4e831b9f7e0fa7b6242c932',
  );
});

Deno.test('a production attestation over the request hash passes and yields the key', async () => {
  const r = await verifyAttestation(fx.production.attestation, fx.production.keyId, cdh(), config(), NOW);
  assertEquals(r.reasons, []);
  assertEquals(r.environment, 'production');
  assertEquals(r.counter, 0);
  assert(r.publicKeySpki);
  const spkiHash = parseCertificate(
    ((decodeCbor(b64ToBytes(fx.production.attestation)) as Map<string, unknown>).get('attStmt') as Map<
      string,
      Uint8Array[]
    >).get('x5c')![0],
  ).spki;
  assertEquals(r.publicKeySpki, bytesToB64(spkiHash));
});

Deno.test('the chain must reach the configured root: Apple root rejects the test chain', async () => {
  const r = await verifyAttestation(fx.production.attestation, fx.production.keyId, cdh(), {
    ...config(),
    rootDer: pemToDer(APPLE_APP_ATTEST_ROOT_PEM),
  }, NOW);
  assert(r.reasons.includes('certificate_chain'));
  assertEquals(r.publicKeySpki, null);
});

Deno.test('certificates outside their validity fail the chain', async () => {
  const r = await verifyAttestation(fx.production.attestation, fx.production.keyId, cdh(), config(), Date.UTC(2027, 5, 1));
  assertEquals(r.reasons, ['certificate_chain']);
});

Deno.test('a leaf signed by a stray key under the real intermediate fails at leaf -> intermediate', async () => {
  const r = await verifyAttestation(fx.strayLeaf.attestation, fx.strayLeaf.keyId, cdh(), config(), NOW);
  assertEquals(r.reasons, ['certificate_chain']);
  assertEquals(r.publicKeySpki, null);
  // The intermediate itself is genuine: it chains to the root.
  const x5c = ((decodeCbor(b64ToBytes(fx.strayLeaf.attestation)) as Map<string, unknown>).get('attStmt') as Map<
    string,
    Uint8Array[]
  >).get('x5c')!;
  const inter = parseCertificate(x5c[1]);
  const prod = ((decodeCbor(b64ToBytes(fx.production.attestation)) as Map<string, unknown>).get('attStmt') as Map<
    string,
    Uint8Array[]
  >).get('x5c')!;
  assertEquals(bytesToB64(inter.tbs), bytesToB64(parseCertificate(prod[1]).tbs));
});

Deno.test('a leaf that expired a day ago is accepted within the grace; long expired is not', async () => {
  const ok = await verifyAttestation(fx.expiredLeaf.attestation, fx.expiredLeaf.keyId, cdh(), config(), NOW);
  assertEquals(ok.reasons, []);
  const late = NOW + LEAF_EXPIRY_GRACE_MS;
  const far = await verifyAttestation(fx.expiredLeaf.attestation, fx.expiredLeaf.keyId, cdh(), config(), late);
  assertEquals(far.reasons, ['certificate_chain']);
  // The same instant is inside every other certificate's validity.
  const prod = await verifyAttestation(fx.production.attestation, fx.production.keyId, cdh(), config(), late);
  assertEquals(prod.reasons, []);
});

Deno.test('an intermediate without cA = TRUE does not issue a credential certificate', async () => {
  const r = await verifyAttestation(fx.intermediateNotCa.attestation, fx.intermediateNotCa.keyId, cdh(), config(), NOW);
  assertEquals(r.reasons, ['certificate_chain']);
  const x5c = ((decodeCbor(b64ToBytes(fx.intermediateNotCa.attestation)) as Map<string, unknown>).get('attStmt') as Map<
    string,
    Uint8Array[]
  >).get('x5c')!;
  assertEquals(isCa(parseCertificate(x5c[1])), false);
  assertEquals(isCa(parseCertificate(pemToDer(fx.rootPem))), true);
  assertEquals(isCa(parseCertificate(pemToDer(APPLE_APP_ATTEST_ROOT_PEM))), true);
});

Deno.test('a key id must be canonical base64 of 32 bytes', () => {
  assert(isCanonicalKeyId(fx.production.keyId));
  // Same bytes, but unused low bits set in the last character.
  const last = fx.production.keyId[42];
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const twin = fx.production.keyId.slice(0, 42) + alphabet[alphabet.indexOf(last) ^ 1] + '=';
  assertEquals(b64ToBytes(twin), b64ToBytes(fx.production.keyId));
  assertEquals(isCanonicalKeyId(twin), false);
  assertEquals(isCanonicalKeyId('AAAA'), false);
  assertEquals(isCanonicalKeyId('not base64!'), false);
});

Deno.test('an attestation whose authData counter is not 0 fails', async () => {
  const r = await verifyAttestation(fx.nonzeroCounter.attestation, fx.nonzeroCounter.keyId, cdh(), config(), NOW);
  assertEquals(r.reasons, ['counter']);
  assertEquals(r.counter, 1);
  assertEquals(r.publicKeySpki, null);
});

Deno.test('a different request hash fails the nonce', async () => {
  const other = hexToBytes('b'.repeat(64));
  const r = await verifyAttestation(fx.production.attestation, fx.production.keyId, other, config(), NOW);
  assertEquals(r.reasons, ['nonce_mismatch']);
});

Deno.test('a key id that is not the credential key fails', async () => {
  const r = await verifyAttestation(fx.production.attestation, fx.development.keyId, cdh(), config(), NOW);
  assertEquals(r.reasons, ['key_id_mismatch']);
});

Deno.test('another App ID fails the RP ID hash', async () => {
  const r = await verifyAttestation(fx.production.attestation, fx.production.keyId, cdh(), {
    ...config(),
    appId: 'OTHERTEAM1.com.threkir.app',
  }, NOW);
  assertEquals(r.reasons, ['app_id_mismatch']);
});

Deno.test('a development key fails unless development is allowed', async () => {
  const off = await verifyAttestation(fx.development.attestation, fx.development.keyId, cdh(), config(), NOW);
  assertEquals(off.reasons, ['environment']);
  assertEquals(off.environment, 'development');
  const on = await verifyAttestation(fx.development.attestation, fx.development.keyId, cdh(), {
    ...config(),
    allowDevelopment: true,
  }, NOW);
  assertEquals(on.reasons, []);
});

Deno.test('a tampered authData fails, and garbage is malformed rather than thrown', async () => {
  const raw = b64ToBytes(fx.production.attestation);
  const authData = (decodeCbor(raw) as Map<string, Uint8Array>).get('authData')!;
  raw[indexOf(raw, authData) + 40] ^= 0xff; // inside the AAGUID
  const r = await verifyAttestation(bytesToB64(raw), fx.production.keyId, cdh(), config(), NOW);
  assert(r.reasons.includes('nonce_mismatch'));
  assert(r.reasons.includes('environment'));
  assertEquals((await verifyAttestation('AAAA', fx.production.keyId, cdh(), config(), NOW)).reasons, ['malformed']);
  assertEquals((await verifyAttestation('not base64!', fx.production.keyId, cdh(), config(), NOW)).reasons, ['malformed']);
});

function indexOf(hay: Uint8Array, needle: Uint8Array): number {
  outer: for (let i = 0; i + needle.length <= hay.length; i++) {
    for (let j = 0; j < needle.length; j++) if (hay[i + j] !== needle[j]) continue outer;
    return i;
  }
  throw new Error('not found');
}

async function registeredKey(): Promise<string> {
  const r = await verifyAttestation(fx.production.attestation, fx.production.keyId, cdh(), config(), NOW);
  return r.publicKeySpki!;
}

Deno.test('an assertion by the registered key with a higher counter passes', async () => {
  const spki = await registeredKey();
  assertEquals(await verifyAssertion(fx.assertions.counter1, spki, 0, cdh(), fx.appId), { reasons: [], counter: 1 });
  assertEquals(await verifyAssertion(fx.assertions.counter2, spki, 1, cdh(), fx.appId), { reasons: [], counter: 2 });
});

Deno.test('a replayed or rewound counter fails', async () => {
  const spki = await registeredKey();
  assertEquals((await verifyAssertion(fx.assertions.counter1, spki, 1, cdh(), fx.appId)).reasons, ['counter']);
  assertEquals((await verifyAssertion(fx.assertions.counter1, spki, 2, cdh(), fx.appId)).reasons, ['counter']);
});

Deno.test('an assertion over another request hash, App ID or key fails', async () => {
  const spki = await registeredKey();
  const other = hexToBytes('c'.repeat(64));
  assertEquals((await verifyAssertion(fx.assertions.counter1, spki, 0, other, fx.appId)).reasons, ['signature']);
  assertEquals((await verifyAssertion(fx.assertions.counter1, spki, 0, cdh(), 'X.y')).reasons, ['app_id_mismatch']);
  const devSpki = (await verifyAttestation(fx.development.attestation, fx.development.keyId, cdh(), {
    ...config(),
    allowDevelopment: true,
  }, NOW)).publicKeySpki!;
  assertEquals((await verifyAssertion(fx.assertions.counter1, devSpki, 0, cdh(), fx.appId)).reasons, ['signature']);
  assertEquals((await verifyAssertion('AAAA', spki, 0, cdh(), fx.appId)).reasons, ['malformed']);
});

Deno.test('DER signatures convert to fixed-width r || s', () => {
  // r = 0x00ff (leading zero pad), s = 0x01
  const raw = derSignatureToRaw(new Uint8Array([0x30, 0x07, 0x02, 0x02, 0x00, 0xff, 0x02, 0x01, 0x01]), 4);
  assertEquals(Array.from(raw), [0, 0, 0, 0xff, 0, 0, 0, 1]);
});
