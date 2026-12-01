/// Pure pieces of `run-attest` (issue #1455, decisions § 2670): the request
/// shape, the hash a token must be bound to, the Play Integrity verdict policy,
/// and the Google calls behind injected `fetch`, so `lib.test.ts` drives every
/// branch with no network.
///
/// Contract, shared with every client that attests (Android by Play
/// Integrity, iOS by App Attest — `app_attest.ts`, § 2671 — and a watch's
/// run by the paired phone that uploads it, § 2677):
///
///   requestHash = hex(SHA-256(UTF-8("threkir-run-attest-v1:" + run_id + ":" + trackSha256)))
///
/// where `trackSha256` is the lower-case hex SHA-256 of the INFLATED track
/// blob stored at `runs/{user_id}/{run_id}.json.gz` — the same fingerprint the
/// smoothed sidecar names (`ApiClient.localTrackSha256`). The token therefore
/// proves this app instance vouched for these exact bytes of this run; the
/// server recomputes the hash from the bytes it holds, never from the client.
///
/// Play Integrity references (primary):
///   https://developer.android.com/google/play/integrity/standard
///   https://developer.android.com/google/play/integrity/verdicts

import { type AppAttestFailReason, isCanonicalKeyId } from './app_attest.ts';

export const PACKAGE_NAME = 'com.threkir.app';
export const ATTEST_HASH_PREFIX = 'threkir-run-attest-v1';
/// Stamped on every stored summary, so a policy change can tell rows apart.
export const VERIFIER_VERSION = 1;
/// The token is requested right after the upload it vouches for, so ten
/// minutes covers a slow network and clock skew. Google names no window
/// ("ALLOWED_WINDOW_MILLIS"); this is ours.
export const MAX_TOKEN_AGE_MS = 10 * 60 * 1000;
/// A token issued in the future past this skew is refused.
export const MAX_FUTURE_SKEW_MS = 60 * 1000;
/// A Standard API token is a few kilobytes; 16 KiB bounds the body.
export const MAX_BODY_BYTES = 16 * 1024;
export const MAX_TOKEN_CHARS = 12 * 1024;
export const PLAY_INTEGRITY_SCOPE = 'https://www.googleapis.com/auth/playintegrity';
export const GOOGLE_TOKEN_URL = 'https://oauth2.googleapis.com/token';
/// Secret name only: the value is a Google Cloud service-account key JSON
/// with the Play Integrity API enabled on the project the Play app is linked
/// to. Unset, the function answers 503 not_configured.
export const SERVICE_ACCOUNT_ENV = 'PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON';

export type AttestPlatform = 'play_integrity' | 'app_attest';

/// Who made the token: the device that recorded the run, or (decisions
/// § 2677) the paired iPhone that relayed an Apple Watch run and uploaded it.
/// Derived by `attestedBy` from the run's source and the platform; the body's
/// optional `via: 'paired_phone'` is a claim that is checked, never trusted.
export type AttestedBy = 'recorder' | 'paired_phone';

/// The attester for a run's declared `source` and a token's `platform`, or
/// null when the pair cannot be attested. App Attest keys are bound to the
/// iPhone app's App ID, so an App Attest token on a watch run is the relaying
/// iPhone's. A Wear OS watch uploads its own runs, so no Android phone relays
/// one: a Play Integrity token on a watch run is the watch's own, and a relay
/// claim with it is refused. A phone's own run can claim no relay.
/// `record_run_attestation` derives the stored value the same way.
export function attestedBy(
  source: string,
  platform: AttestPlatform,
  via: 'paired_phone' | null,
): AttestedBy | null {
  if (source === 'app') return via === null ? 'recorder' : null;
  if (source !== 'watch') return null;
  if (platform === 'app_attest') return 'paired_phone';
  return via === null ? 'recorder' : null;
}

export type AttestRequest =
  | { runId: string; platform: 'play_integrity'; token: string; via: 'paired_phone' | null }
  /// iOS App Attest (decisions § 2671): `token` is the base64 CBOR attestation
  /// object (`kind: 'attestation'`, the key's first run) or assertion.
  | {
    runId: string;
    platform: 'app_attest';
    token: string;
    keyId: string;
    kind: 'attestation' | 'assertion';
    via: 'paired_phone' | null;
  };

/// A key id is the base64 SHA-256 of the key's public point.
const KEY_ID = /^[A-Za-z0-9+/]{43}=$/;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function parseAttestBody(
  body: unknown,
): { ok: true; request: AttestRequest } | { ok: false; error: string } {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'invalid_body' };
  const b = body as Record<string, unknown>;
  if (typeof b.run_id !== 'string' || !UUID.test(b.run_id)) return { ok: false, error: 'invalid_run_id' };
  if (b.platform !== 'play_integrity' && b.platform !== 'app_attest') return { ok: false, error: 'invalid_platform' };
  if (typeof b.token !== 'string' || b.token.length === 0 || b.token.length > MAX_TOKEN_CHARS) {
    return { ok: false, error: 'invalid_token' };
  }
  if (b.via !== undefined && b.via !== 'paired_phone') return { ok: false, error: 'invalid_via' };
  const via = b.via === 'paired_phone' ? 'paired_phone' : null;
  const runId = b.run_id.toLowerCase();
  if (b.platform === 'play_integrity') {
    return { ok: true, request: { runId, platform: 'play_integrity', token: b.token, via } };
  }
  if (typeof b.key_id !== 'string' || !KEY_ID.test(b.key_id) || !isCanonicalKeyId(b.key_id)) {
    return { ok: false, error: 'invalid_key_id' };
  }
  if (b.kind !== 'attestation' && b.kind !== 'assertion') return { ok: false, error: 'invalid_kind' };
  return { ok: true, request: { runId, platform: 'app_attest', token: b.token, keyId: b.key_id, kind: b.kind, via } };
}

export async function sha256HexOf(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0')).join('');
}

export function attestRequestHash(runId: string, trackSha256: string): Promise<string> {
  return sha256HexOf(new TextEncoder().encode(`${ATTEST_HASH_PREFIX}:${runId.toLowerCase()}:${trackSha256}`));
}

/// Why a verdict did not pass. Stored on the row; never returned to the caller.
export type FailReason =
  | AppAttestFailReason
  | 'malformed'
  | 'package_mismatch'
  | 'request_hash_mismatch'
  | 'stale_token'
  | 'future_token'
  | 'app_not_recognized'
  | 'device_integrity'
  | 'unlicensed';

export interface VerdictSummary {
  passed: boolean;
  reasons: FailReason[];
  appVerdict: string | null;
  deviceVerdicts: string[];
  licensingVerdict: string | null;
  tokenIssuedAt: string | null;
}

function str(v: unknown): string | null {
  return typeof v === 'string' ? v : null;
}

/// The policy. A pass needs every one of: the token was asked for by this
/// package, bound to this run's bytes, issued in the last MAX_TOKEN_AGE_MS,
/// for a build Play recognises, on a device that meets device integrity (a
/// strong verdict implies it), from a Play-licensed install. A replayed token
/// decodes with the device verdict cleared and the app and licensing verdicts
/// UNEVALUATED (verdicts page), so a replay fails on those rows.
export function evaluatePlayVerdict(
  payload: unknown,
  expectedRequestHash: string,
  nowMs: number,
): VerdictSummary {
  const p = (payload && typeof payload === 'object' ? payload : {}) as Record<string, unknown>;
  const rd = (p.requestDetails ?? null) as Record<string, unknown> | null;
  const ai = (p.appIntegrity ?? {}) as Record<string, unknown>;
  const di = (p.deviceIntegrity ?? {}) as Record<string, unknown>;
  const ad = (p.accountDetails ?? {}) as Record<string, unknown>;

  const appVerdict = str(ai.appRecognitionVerdict);
  const rawDevice = di.deviceRecognitionVerdict;
  const deviceVerdicts = Array.isArray(rawDevice) ? rawDevice.filter((v): v is string => typeof v === 'string') : [];
  const licensingVerdict = str(ad.appLicensingVerdict);
  const issuedMs = rd ? Number(rd.timestampMillis) : NaN;
  const tokenIssuedAt = Number.isFinite(issuedMs) && issuedMs > 0 ? new Date(issuedMs).toISOString() : null;

  const reasons: FailReason[] = [];
  if (!rd || typeof rd !== 'object') {
    reasons.push('malformed');
  } else {
    if (rd.requestPackageName !== PACKAGE_NAME) reasons.push('package_mismatch');
    if (rd.requestHash !== expectedRequestHash) reasons.push('request_hash_mismatch');
    if (!Number.isFinite(issuedMs)) reasons.push('malformed');
    else if (issuedMs > nowMs + MAX_FUTURE_SKEW_MS) reasons.push('future_token');
    else if (nowMs - issuedMs > MAX_TOKEN_AGE_MS) reasons.push('stale_token');
  }
  if (appVerdict !== 'PLAY_RECOGNIZED' || (ai.packageName !== undefined && ai.packageName !== PACKAGE_NAME)) {
    reasons.push('app_not_recognized');
  }
  if (!deviceVerdicts.includes('MEETS_DEVICE_INTEGRITY') && !deviceVerdicts.includes('MEETS_STRONG_INTEGRITY')) {
    reasons.push('device_integrity');
  }
  if (licensingVerdict !== 'LICENSED') reasons.push('unlicensed');

  return {
    passed: reasons.length === 0,
    reasons: [...new Set(reasons)],
    appVerdict,
    deviceVerdicts,
    licensingVerdict,
    tokenIssuedAt,
  };
}

// ─── Google calls ──────────────────────────────────────────────────────────

export interface ServiceAccount {
  client_email: string;
  private_key: string;
}

export function parseServiceAccount(raw: string | undefined): ServiceAccount | null {
  if (!raw) return null;
  try {
    const j = JSON.parse(raw) as Record<string, unknown>;
    if (typeof j.client_email !== 'string' || typeof j.private_key !== 'string') return null;
    return { client_email: j.client_email, private_key: j.private_key };
  } catch {
    return null;
  }
}

function b64url(bytes: Uint8Array): string {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function pemToDer(pem: string): Uint8Array<ArrayBuffer> {
  const body = pem.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, '').replace(/\s+/g, '');
  const bin = atob(body);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

/// The OAuth 2.0 JWT-bearer assertion a service account signs (RFC 7523).
export async function signServiceAccountAssertion(sa: ServiceAccount, nowSec: number): Promise<string> {
  const enc = new TextEncoder();
  const header = b64url(enc.encode(JSON.stringify({ alg: 'RS256', typ: 'JWT' })));
  const claims = b64url(enc.encode(JSON.stringify({
    iss: sa.client_email,
    scope: PLAY_INTEGRITY_SCOPE,
    aud: GOOGLE_TOKEN_URL,
    iat: nowSec,
    exp: nowSec + 3600,
  })));
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemToDer(sa.private_key),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, enc.encode(`${header}.${claims}`));
  return `${header}.${claims}.${b64url(new Uint8Array(sig))}`;
}

export type Fetch = (input: string, init?: RequestInit) => Promise<Response>;

let cachedToken: { value: string; expiresAtMs: number } | null = null;

export function resetAccessTokenCache(): void {
  cachedToken = null;
}

export async function googleAccessToken(sa: ServiceAccount, fetchFn: Fetch, nowMs: number): Promise<string> {
  if (cachedToken && cachedToken.expiresAtMs - 60_000 > nowMs) return cachedToken.value;
  const assertion = await signServiceAccountAssertion(sa, Math.floor(nowMs / 1000));
  const res = await fetchFn(GOOGLE_TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }).toString(),
  });
  if (!res.ok) throw new Error(`google token ${res.status}`);
  const j = await res.json() as { access_token?: unknown; expires_in?: unknown };
  if (typeof j.access_token !== 'string') throw new Error('google token: no access_token');
  const ttl = typeof j.expires_in === 'number' ? j.expires_in : 3600;
  cachedToken = { value: j.access_token, expiresAtMs: nowMs + ttl * 1000 };
  return j.access_token;
}

/// POST v1/{packageName}:decodeIntegrityToken. Returns the decoded payload
/// (`tokenPayloadExternal`). Throws on any transport or HTTP failure.
export async function decodePlayIntegrityToken(
  token: string,
  accessToken: string,
  fetchFn: Fetch,
): Promise<unknown> {
  const res = await fetchFn(
    `https://playintegrity.googleapis.com/v1/${PACKAGE_NAME}:decodeIntegrityToken`,
    {
      method: 'POST',
      headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ integrity_token: token }),
    },
  );
  if (!res.ok) throw new Error(`decodeIntegrityToken ${res.status}`);
  const j = await res.json() as { tokenPayloadExternal?: unknown };
  if (!j.tokenPayloadExternal) throw new Error('decodeIntegrityToken: no tokenPayloadExternal');
  return j.tokenPayloadExternal;
}
