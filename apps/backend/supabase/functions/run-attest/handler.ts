/// Request handler for run-attest, factored out of index.ts behind injected
/// deps so `handler.test.ts` drives every path with no stack and no network.
///
/// Order: the method, the body under its cap, the shape (all free, so a
/// malformed request spends nothing); then the caller's JWT; then the gate —
/// off, nothing else runs and nothing reaches Google; then the per-user rate
/// limit (fail closed); then the run, which must be the caller's own, recorded
/// by the app, with its track uploaded; then the track bytes, whose hash the
/// token must be bound to; then Google; then the summary is stored. The raw
/// token is never stored or logged, and the caller learns only that a verdict
/// was recorded, not which check failed.

import { readJsonWithLimit } from '../_shared/body_limit.ts';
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
  ) => Promise<'recorded' | 'stale' | 'missing'>;
  now: () => number;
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
    if (src.source !== 'app') return json({ error: 'not_attestable' }, 422);
    if (!src.track_url || !src.track_version) return json({ error: 'track_not_uploaded' }, 409);

    if (!deps.decodeToken) {
      console.error('run-attest: service account not configured');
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

    let payload: unknown;
    try {
      payload = await deps.decodeToken(request.token);
    } catch (e) {
      console.error('run-attest: decode failed:', e instanceof Error ? e.message : 'unknown');
      return json({ error: 'verifier_unavailable' }, 502);
    }
    const summary = evaluatePlayVerdict(payload, expected, deps.now());

    let outcome: 'recorded' | 'stale' | 'missing';
    try {
      outcome = await deps.record(request, src.track_version, summary, VERIFIER_VERSION);
    } catch {
      return json({ error: 'unavailable' }, 503);
    }
    if (outcome === 'missing') return json({ error: 'not_found' }, 404);
    if (outcome === 'stale') return json({ error: 'stale' }, 409);
    return json({ ok: true }, 200);
  };
}
