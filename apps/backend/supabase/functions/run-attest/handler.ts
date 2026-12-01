/// Request handler for run-attest, factored out of index.ts behind injected
/// deps so `handler.test.ts` drives every path with no stack and no network.
///
/// Order: the method, the body under its cap, the shape (all free, so a
/// malformed request spends nothing); then the caller's JWT; then the gate —
/// off, nothing else runs and nothing reaches Google; then the per-user rate
/// limit (fail closed); then the run, which must be the caller's own, recorded
/// live by the phone or a watch (a watch run attested by the phone that
/// relayed it, § 2677), with its track uploaded; then the track bytes, whose hash the
/// token must be bound to; then Google (Play Integrity) or the App Attest
/// check against the caller's registered key (§ 2671); then the summary is
/// stored. The raw
/// token is never stored or logged, and the caller learns only that a verdict
/// was recorded, not which check failed.

import { readJsonWithLimit } from '../_shared/body_limit.ts';
import {
  type AppAttestConfig,
  type AppAttestEnvironment,
  type AppAttestFailReason,
  hexToBytes,
  verifyAssertion,
  verifyAttestation,
} from './app_attest.ts';
import {
  attestRequestHash,
  type AttestRequest,
  evaluatePlayVerdict,
  MAX_BODY_BYTES,
  parseAttestBody,
  sha256HexOf,
  VERIFIER_VERSION,
  type VerdictSummary,
} from './lib.ts';

export interface RunAttestSource {
  user_id: string;
  source: string;
  track_url: string | null;
  track_version: string | null;
}

export interface RunAttestDeps {
  /// The caller's user id from a valid user JWT, else null.
  resolveUser: (req: Request) => Promise<string | null>;
  /// The `park_course_attestation` gate. Throws on a failed read.
  attestationEnabled: () => Promise<boolean>;
  /// Null to proceed, or the 429 / 503 to return.
  limitUser: (userId: string) => Promise<Response | null>;
  /// Null for an unknown run. Throws on a failed read.
  runSource: (runId: string) => Promise<RunAttestSource | null>;
  /// The inflated track bytes, or null when they cannot be read as a track.
  /// Throws on a transient Storage failure.
  trackBytes: (trackUrl: string) => Promise<Uint8Array<ArrayBuffer> | null>;
  /// Null when the service-account secret is unset or unreadable.
  decodeToken: ((token: string) => Promise<unknown>) | null;
  record: (
    request: AttestRequest,
    trackVersion: string,
    summary: VerdictSummary,
    verifierVersion: number,
  ) => Promise<'recorded' | 'stale' | 'missing' | 'not_relayed'>;
  /// iOS App Attest (decisions § 2671). Null when APP_ATTEST_APP_ID is unset.
  appAttest: AppAttestDeps | null;
  now: () => number;
}

export interface AppAttestDeps {
  config: AppAttestConfig;
  /// The caller's registered key, or null when this user registered none by that id.
  key: (
    keyId: string,
    userId: string,
  ) => Promise<{ publicKey: string; counter: number; environment: AppAttestEnvironment } | null>;
  /// 'taken' when another user already registered this key id.
  registerKey: (
    keyId: string,
    userId: string,
    publicKey: string,
    environment: AppAttestEnvironment,
  ) => Promise<'registered' | 'taken'>;
  /// Moves the stored counter up to `counter`; false when it was already there or past it.
  advanceCounter: (keyId: string, userId: string, counter: number) => Promise<boolean>;
}

function appAttestSummary(
  reasons: AppAttestFailReason[],
  kind: 'attestation' | 'assertion',
  environment: AppAttestEnvironment | null,
): VerdictSummary {
  return {
    passed: reasons.length === 0,
    reasons: [...new Set(reasons)],
    appVerdict: environment,
    deviceVerdicts: [kind],
    licensingVerdict: null,
    tokenIssuedAt: null,
  };
}

/// The App Attest verdict for one request, or 'unknown_key' for an assertion
/// by a key this user never registered (no verdict: the client re-attests).
/// Throws on a failed key-store read or write.
export async function appAttestVerdict(
  deps: AppAttestDeps,
  request: Extract<AttestRequest, { platform: 'app_attest' }>,
  userId: string,
  expectedRequestHash: string,
  nowMs: number,
): Promise<VerdictSummary | 'unknown_key'> {
  const clientDataHash = hexToBytes(expectedRequestHash);
  if (request.kind === 'attestation') {
    const r = await verifyAttestation(request.token, request.keyId, clientDataHash, deps.config, nowMs);
    const reasons = [...r.reasons];
    if (reasons.length === 0 && r.publicKeySpki && r.environment) {
      const reg = await deps.registerKey(request.keyId, userId, r.publicKeySpki, r.environment);
      if (reg === 'taken') reasons.push('key_taken');
    }
    return appAttestSummary(reasons, 'attestation', r.environment);
  }
  const key = await deps.key(request.keyId, userId);
  if (!key) return 'unknown_key';
  const r = await verifyAssertion(request.token, key.publicKey, key.counter, clientDataHash, deps.config.appId);
  const reasons = [...r.reasons];
  // A key registered while development keys were allowed stops counting once
  // they are not.
  if (key.environment === 'development' && !deps.config.allowDevelopment) reasons.push('environment');
  if (reasons.length === 0 && !(await deps.advanceCounter(request.keyId, userId, r.counter))) reasons.push('counter');
  return appAttestSummary(reasons, 'assertion', key.environment);
}

const json = (body: unknown, status: number) => Response.json(body, { status });

export function makeRunAttestHandler(deps: RunAttestDeps): (req: Request) => Promise<Response> {
  return async (req: Request) => {
    if (req.method !== 'POST') {
      return Response.json({ error: 'method_not_allowed' }, { status: 405, headers: { Allow: 'POST' } });
    }
    const guarded = await readJsonWithLimit<unknown>(req, MAX_BODY_BYTES);
    if ('tooLarge' in guarded) return guarded.tooLarge;
    const parsed = parseAttestBody(guarded.body);
    if (!parsed.ok) return json({ error: parsed.error }, 400);
    const request = parsed.request;

    const userId = await deps.resolveUser(req);
    if (!userId) return json({ error: 'unauthorized' }, 401);

    let enabled: boolean;
    try {
      enabled = await deps.attestationEnabled();
    } catch {
      return json({ error: 'unavailable' }, 503);
    }
    if (!enabled) return json({ error: 'attestation_disabled' }, 409);

    const denied = await deps.limitUser(userId);
    if (denied) return denied;

    let src: RunAttestSource | null;
    try {
      src = await deps.runSource(request.runId);
    } catch {
      return json({ error: 'unavailable' }, 503);
    }
    // Someone else's run answers as a missing one, so ids cannot be probed.
    if (!src || src.user_id !== userId) return json({ error: 'not_found' }, 404);
    // A run the phone or a watch recorded live. A watch run relayed through
    // the phone is attested by the phone (`via: paired_phone`, § 2677); a
    // phone's own run cannot claim a relay.
    if (src.source !== 'app' && src.source !== 'watch') return json({ error: 'not_attestable' }, 422);
    if (request.attestedBy === 'paired_phone' && src.source !== 'watch') {
      return json({ error: 'not_attestable' }, 422);
    }
    if (!src.track_url || !src.track_version) return json({ error: 'track_not_uploaded' }, 409);

    if (request.platform === 'play_integrity' ? !deps.decodeToken : !deps.appAttest) {
      console.error(`run-attest: ${request.platform} verifier not configured`);
      return json({ error: 'not_configured' }, 503);
    }

    let bytes: Uint8Array<ArrayBuffer> | null;
    try {
      bytes = await deps.trackBytes(src.track_url);
    } catch {
      return json({ error: 'unavailable' }, 503);
    }
    if (!bytes) return json({ error: 'track_unreadable' }, 422);
    const expected = await attestRequestHash(request.runId, await sha256HexOf(bytes));

    let summary: VerdictSummary;
    if (request.platform === 'app_attest') {
      let v: VerdictSummary | 'unknown_key';
      try {
        v = await appAttestVerdict(deps.appAttest!, request, userId, expected, deps.now());
      } catch {
        return json({ error: 'unavailable' }, 503);
      }
      if (v === 'unknown_key') return json({ error: 'unknown_key' }, 409);
      summary = v;
    } else {
      let payload: unknown;
      try {
        payload = await deps.decodeToken!(request.token);
      } catch (e) {
        console.error('run-attest: decode failed:', e instanceof Error ? e.message : 'unknown');
        return json({ error: 'verifier_unavailable' }, 502);
      }
      summary = evaluatePlayVerdict(payload, expected, deps.now());
    }

    let outcome: 'recorded' | 'stale' | 'missing' | 'not_relayed';
    try {
      outcome = await deps.record(request, src.track_version, summary, VERIFIER_VERSION);
    } catch {
      return json({ error: 'unavailable' }, 503);
    }
    if (outcome === 'missing') return json({ error: 'not_found' }, 404);
    if (outcome === 'stale') return json({ error: 'stale' }, 409);
    // The run's source moved off 'watch' between the read and the write.
    if (outcome === 'not_relayed') return json({ error: 'not_attestable' }, 422);
    return json({ ok: true }, 200);
  };
}
