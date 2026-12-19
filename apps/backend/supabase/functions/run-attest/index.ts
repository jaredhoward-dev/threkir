/// Verify an app attestation for an uploaded run (issue #1455, decisions
/// § 2670):
///   POST /functions/v1/run-attest
///   { run_id, platform: 'play_integrity', token }
///   { run_id, platform: 'app_attest', token, key_id, kind }   (§ 2671)
///
/// Called by the Android app right after it uploads a run it recorded, with a
/// Play Integrity Standard API token whose requestHash is bound to the run's
/// track bytes (lib.ts states the contract), and by the iPhone app with an App
/// Attest attestation (a key's first run) or assertion over the same hash
/// (app_attest.ts). Gated on `park_course_attestation`
/// (private.feature_flags, seeded off): off, the function answers 409 and
/// never calls Google. `verify_jwt` stays on: only a signed-in owner attests.
/// See handler.ts for the order of checks.

import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import type { Database, DbClient } from '../_shared/database.ts';
import { publishableKey, secretKey } from '../_shared/api_keys.ts';
import { checkRateLimit } from '../_shared/rate_limit.ts';
import { gunzipCapped } from '../_shared/gunzip_capped.ts';
import { withSentry } from '../_shared/sentry.ts';
import { ALLOW_DEVELOPMENT_ENV, APP_ID_ENV, APPLE_APP_ATTEST_ROOT_PEM, pemToDer } from './app_attest.ts';
import { type AppAttestDeps, makeRunAttestHandler } from './handler.ts';
import {
  decodePlayIntegrityToken,
  googleAccessToken,
  parseServiceAccount,
  SERVICE_ACCOUNT_ENV,
} from './lib.ts';
import { refuseConnectorTokens } from '../_shared/connector_token.ts';

/// A sync drains a backlog of runs in one go; each is one attestation.
export const RUN_ATTEST_PER_HOUR = 120;
const MAX_TRACK_GZ_BYTES = 5 * 1024 * 1024;

let admin: DbClient | null = null;

function adminClient(): DbClient {
  if (!admin) admin = createClient<Database>(Deno.env.get('SUPABASE_URL')!, secretKey());
  return admin;
}

const serviceAccount = parseServiceAccount(Deno.env.get(SERVICE_ACCOUNT_ENV));
const appAttestAppId = Deno.env.get(APP_ID_ENV)?.trim();

const appAttest: AppAttestDeps | null = appAttestAppId
  ? {
    config: {
      appId: appAttestAppId,
      allowDevelopment: Deno.env.get(ALLOW_DEVELOPMENT_ENV) === 'true',
      rootDer: pemToDer(APPLE_APP_ATTEST_ROOT_PEM),
    },
    key: async (keyId, userId) => {
      const { data, error } = await adminClient().rpc('app_attest_key', { p_key_id: keyId, p_user_id: userId });
      if (error) throw new Error(error.code ?? 'unknown');
      const row = Array.isArray(data) && data.length > 0 ? data[0] : null;
      return row
        ? {
          publicKey: row.public_key,
          counter: Number(row.sign_count),
          environment: row.environment === 'development' ? 'development' : 'production',
        }
        : null;
    },
    registerKey: async (keyId, userId, publicKey, environment) => {
      const { data, error } = await adminClient().rpc('register_app_attest_key', {
        p_key_id: keyId,
        p_user_id: userId,
        p_public_key: publicKey,
        p_environment: environment,
      });
      if (error) throw new Error(error.code ?? 'unknown');
      return data === 'taken' ? 'taken' : 'registered';
    },
    advanceCounter: async (keyId, userId, counter) => {
      const { data, error } = await adminClient().rpc('advance_app_attest_counter', {
        p_key_id: keyId,
        p_user_id: userId,
        p_sign_count: counter,
      });
      if (error) throw new Error(error.code ?? 'unknown');
      return data === true;
    },
  }
  : null;

const handler = makeRunAttestHandler({
  resolveUser: async (req) => {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) return null;
    const caller = createClient<Database>(Deno.env.get('SUPABASE_URL')!, publishableKey(), {
      global: { headers: { Authorization: authHeader } },
    });
    try {
      const { data: { user } } = await caller.auth.getUser();
      return user?.id ?? null;
    } catch {
      return null;
    }
  },
  attestationEnabled: async () => {
    const { data, error } = await adminClient().rpc('run_attestation_enabled');
    if (error) throw new Error(error.code ?? 'unknown');
    return data === true;
  },
  limitUser: (userId) =>
    checkRateLimit(adminClient(), userId, 'run-attest', RUN_ATTEST_PER_HOUR, 3600, { failClosed: true }),
  runSource: async (runId) => {
    const { data, error } = await adminClient().rpc('run_attestation_source', { p_run_id: runId });
    if (error) throw new Error(error.code ?? 'unknown');
    return Array.isArray(data) && data.length > 0 ? data[0] : null;
  },
  trackBytes: async (trackUrl) => {
    const { data: blob, error } = await adminClient().storage.from('runs').download(trackUrl);
    if (error || !blob) throw new Error('track download failed');
    const gz = new Uint8Array(await blob.arrayBuffer());
    if (gz.byteLength > MAX_TRACK_GZ_BYTES) return null;
    try {
      return await gunzipCapped(gz);
    } catch {
      return null;
    }
  },
  decodeToken: serviceAccount
    ? async (token) =>
      decodePlayIntegrityToken(token, await googleAccessToken(serviceAccount, fetch, Date.now()), fetch)
    : null,
  record: async (request, trackVersion, s, verifierVersion) => {
    const { data, error } = await adminClient().rpc('record_run_attestation', {
      p_run_id: request.runId,
      p_track_version: trackVersion,
      p_platform: request.platform,
      p_passed: s.passed,
      p_reasons: s.reasons,
      p_device_verdicts: s.deviceVerdicts,
      p_verifier_version: verifierVersion,
      // Omitted rather than null: the generated Args type has no null, and
      // the SQL default for each is null.
      p_app_verdict: s.appVerdict ?? undefined,
      p_licensing_verdict: s.licensingVerdict ?? undefined,
      p_token_issued_at: s.tokenIssuedAt ?? undefined,
    });
    if (error) throw new Error(error.code ?? 'unknown');
    return data === 'stale' || data === 'missing' ? data : 'recorded';
  },
  appAttest,
  now: () => Date.now(),
});

Deno.serve(refuseConnectorTokens(withSentry('run-attest', handler)));
