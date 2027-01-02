import { createClient } from 'npm:@supabase/supabase-js@2.121.0';
import type { Database, DbClient } from '../_shared/database.ts';
import { refundRateLimitSlot, spendRateLimitSlot } from '../_shared/rate_limit.ts';
import { readJsonWithLimit } from '../_shared/body_limit.ts';
import { withSentry } from '../_shared/sentry.ts';
import { withCors } from '../_shared/cors.ts';
import {
  type DeletionAuditResult,
  FCM_BATCH_REMOVE_URL,
  type OAuthTokenLookup,
  STRAVA_DEAUTHORIZE_URL,
  type ThirdPartyOutcome,
  type ThirdPartyOutcomes,
  accountDeletionReceiptJobPayload,
  fcmBatchRemoveBody,
  formatDeletedCounts,
  hashUserIdForAudit,
  isDeletedAccountToken,
  refundsDeleteAttempt,
  revenueCatCustomerUrl,
  stravaRevokeLookup,
  stripeAccountUrl,
} from './lib.ts';
import { ownStravaGrantRevocable } from '../_shared/strava_disconnect.ts';
import { publishableKey, secretKey } from '../_shared/api_keys.ts';
import { appleKeyConfigFromEnv, revokeAppleToken } from '../_shared/apple_auth.ts';
import { refuseConnectorTokens } from '../_shared/connector_token.ts';

const PAGE = 1000;
const DELETE_BUCKET = 'delete-account';

// Recursively delete every blob under `prefix` in `bucket`. Supabase
// Storage's `list` returns subdirectory pseudo-entries (id = null)
// alongside files; bulk-removing those entries is a no-op against
// flat object keys, so we filter them out and recurse explicitly.
// Without this, `${user.id}/exports/<ts>.{csv,zip}` blobs survive
// account deletion even though the parent prefix is "drained" — a
// privacy-deletion failure mode that audit/storage pass 3 caught.
//
// Throws on any list / remove error so the caller can abort before
// dropping the auth user. A partial Storage drain followed by the
// auth-row cascade orphans blobs with no row to point at them — a
// privacy-deletion silent failure that the user can't observe and
// can't retry (their auth row is already gone).
//
// Returns the number of objects removed so the caller can record a
// per-bucket count in the deletion audit trail.
async function deletePrefix(
  client: DbClient,
  bucket: string,
  prefix: string,
): Promise<number> {
  let removed = 0;
  while (true) {
    const { data: entries, error: listErr } = await client.storage
      .from(bucket)
      .list(prefix, { limit: PAGE });
    if (listErr) {
      throw new Error(`list ${bucket}/${prefix} failed: ${listErr.message}`);
    }
    if (!entries || entries.length === 0) break;

    const files = entries.filter((e) => e.id !== null);
    const folders = entries.filter((e) => e.id === null);

    if (files.length > 0) {
      const { error: rmErr } = await client.storage
        .from(bucket)
        .remove(files.map((f) => `${prefix}/${f.name}`));
      if (rmErr) {
        throw new Error(`remove in ${bucket}/${prefix} failed: ${rmErr.message}`);
      }
      removed += files.length;
    }
    for (const folder of folders) {
      removed += await deletePrefix(client, bucket, `${prefix}/${folder.name}`);
    }

    if (entries.length < PAGE) break;
  }
  return removed;
}

// Best-effort third-party cleanup. Each helper logs + swallows on
// failure — none of these are allowed to abort the deletion (we
// can't strand a user mid-erasure if a third party is down), but
// every failure shows up in Sentry / function logs so an operator
// can replay the cleanup later if needed.

// Look up the user's decrypted OAuth access token for `provider`. Split
// from the revoke because the two must run at opposite ends of the
// handler: the token lives in Vault, which the mandatory
// cleanupVaultSecrets step erases, while the revoke is irreversible and
// so runs last, after every abortable step. The handler reads the token
// up front (read-only, harmless if the delete then aborts) and holds it
// in memory until the revoke.
//
// Self-audit (May 2026): an earlier pass tried to read vault via
// `adminClient.schema('vault').from('decrypted_secrets')`, which fails
// with PGRST106 — PostgREST only exposes `public` + `graphql_public`
// schemas. Use the get_integration_tokens SECURITY DEFINER RPC
// (20260603_001), which returns the decrypted tokens to a service_role
// caller for any user_id.
// OAuthTokenLookup lives in ./lib.ts with stravaRevokeLookup, which gates it.

async function lookupOAuthToken(
  adminClient: DbClient,
  userId: string,
  provider: 'strava' | 'garmin',
): Promise<OAuthTokenLookup> {
  try {
    const { data, error } = await adminClient.rpc('get_integration_tokens', {
      p_user_id: userId,
      p_provider: provider,
    });
    if (error) {
      console.error(
        `delete-account: ${provider} token lookup failed:`,
        error.message,
      );
      return { failed: true };
    }
    // get_integration_tokens returns a setof; take the first row.
    const row = Array.isArray(data) ? data[0] : data;
    return { failed: false, accessToken: row?.access_token ?? null };
  } catch (e) {
    console.error(
      `delete-account: ${provider} token lookup failed:`,
      e instanceof Error ? e.message : String(e),
    );
    return { failed: true };
  }
}

// Call `provider`'s revocation endpoint with a token read earlier by
// lookupOAuthToken. Returns 'skipped' when there was no token (the
// provider isn't connected). Shared by Strava + Garmin.
async function deauthorizeOAuthProvider(
  provider: 'strava' | 'garmin',
  lookup: OAuthTokenLookup,
  revoke: (accessToken: string) => Promise<Response>,
): Promise<ThirdPartyOutcome> {
  if (lookup.failed) return 'failed';
  if (!lookup.accessToken) return 'skipped';
  try {
    const r = await revoke(lookup.accessToken);
    return r.ok ? 'ok' : 'failed';
  } catch (e) {
    console.error(
      `delete-account: ${provider} deauthorize failed:`,
      e instanceof Error ? e.message : String(e),
    );
    return 'failed';
  }
}

function deauthorizeStrava(lookup: OAuthTokenLookup): Promise<ThirdPartyOutcome> {
  return deauthorizeOAuthProvider('strava', lookup, (accessToken) =>
    fetch(STRAVA_DEAUTHORIZE_URL, {
      method: 'POST',
      headers: { Authorization: `Bearer ${accessToken}` },
    }),
  );
}

// Garmin live OAuth is deferred (bulk-.fit-import only today — no Garmin
// OAuth tokens are ever stored; see docs/features/integrations.md
// § Garmin Connect, Phase 3). This is wired into the deletion sweep so
// the path explicitly accounts for Garmin and can't silently forget it
// once OAuth lands (audit-findings 2026-05-30 High: "only Strava is
// revoked"). Today the token lookup returns nothing → 'skipped'.
//
// We deliberately do NOT POST to a guessed revoke endpoint: Garmin's
// grant-revocation API can't be confirmed until the OAuth program is
// approved, and shipping a plausible-but-wrong URL would silently fail
// to revoke exactly when it matters (deletion). So the revoke callback
// fails closed — if a future OAuth integration ever stores a Garmin
// token without also wiring the real revoke endpoint, deletion records
// `garmin_deauth: 'failed'` (visible in the audit log) instead of a
// false success. The endpoint must be supplied with that integration.
function deauthorizeGarmin(lookup: OAuthTokenLookup): Promise<ThirdPartyOutcome> {
  return deauthorizeOAuthProvider('garmin', lookup, () => {
    throw new Error(
      'Garmin OAuth grant revocation is not implemented — wire the verified ' +
        'revoke endpoint with the Garmin OAuth integration ' +
        '(docs/features/integrations.md § Garmin Connect, Phase 3)',
    );
  });
}

// App Store Guideline 5.1.1(v): deleting an account that signed in with
// Apple must revoke its Apple tokens. apple-token-exchange stored the refresh
// token at sign-in. This reads it without consuming it and runs last, just
// before admin.deleteUser: a deletion that aborts earlier keeps the token for
// the retry, and the auth.users cascade removes the row and its Vault secret
// only once the account is actually gone. A token on file with the Apple key
// unset is 'failed', not 'skipped' — the Stripe Connect posture below.
async function revokeAppleSignIn(
  adminClient: DbClient,
  userId: string,
): Promise<ThirdPartyOutcome> {
  let stored: { client_id: string; refresh_token: string } | undefined;
  try {
    const { data, error } = await adminClient.rpc('get_apple_refresh_token', {
      p_user_id: userId,
    });
    if (error) {
      console.error('delete-account: apple token lookup failed:', error.message);
      return 'failed';
    }
    stored = data?.[0];
  } catch (e) {
    console.error(
      'delete-account: apple token lookup failed:',
      e instanceof Error ? e.message : String(e),
    );
    return 'failed';
  }
  if (!stored) return 'skipped';
  const cfg = appleKeyConfigFromEnv();
  if (!cfg) {
    console.error('delete-account: apple revoke impossible — APPLE_TEAM_ID / APPLE_KEY_ID / APPLE_PRIVATE_KEY unset');
    return 'failed';
  }
  try {
    return (await revokeAppleToken({ cfg, clientId: stored.client_id, token: stored.refresh_token }))
      ? 'ok'
      : 'failed';
  } catch (e) {
    console.error(
      'delete-account: apple revoke failed:',
      e instanceof Error ? e.message : String(e),
    );
    return 'failed';
  }
}

async function deleteRevenueCatSubscriber(userId: string): Promise<ThirdPartyOutcome> {
  const apiKey = Deno.env.get('REVENUECAT_SECRET_API_KEY');
  if (!apiKey) return 'skipped';
  try {
    const r = await fetch(revenueCatCustomerUrl(userId), {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${apiKey}` },
    });
    // RevenueCat returns 200 once the delete is queued, 404 if the customer never
    // existed (treated as a successful no-op for Art 17(2) purposes —
    // there's no recipient to notify).
    await r.body?.cancel();
    if (r.ok || r.status === 404) return 'ok';
    console.error('delete-account: revenuecat delete refused:', r.status);
    return 'failed';
  } catch (e) {
    console.error(
      'delete-account: revenuecat delete failed:',
      e instanceof Error ? e.message : String(e),
    );
    return 'failed';
  }
}

// The instructor_payout_accounts row cascades away with the auth user,
// but the live Stripe Express account (KYC identity, bank details,
// payout history) would survive on Stripe's side with our mapping to
// it gone — no way to fulfil a later Stripe-side erasure request.
// DELETE /v1/accounts/{id} closes the connected account. Must run
// before admin.deleteUser while the row still holds the account id.
//
// A configured-but-unset STRIPE_SECRET_KEY while an account exists is
// 'failed', not 'skipped' — same fail-closed posture as the Garmin
// placeholder: never record "nothing to clean" when a live third-party
// account is known to exist. Stripe rejects the delete while the
// account holds a balance; that also lands as 'failed' in the audit
// trail (with the account id in the logs) so an operator can replay
// once the balance settles.
async function deleteStripeConnectAccount(
  adminClient: DbClient,
  userId: string,
): Promise<ThirdPartyOutcome> {
  let accountId: string | null = null;
  try {
    const { data, error } = await adminClient
      .from('instructor_payout_accounts')
      .select('stripe_connect_account_id')
      .eq('user_id', userId)
      .maybeSingle();
    if (error) {
      console.error(
        'delete-account: payout account lookup failed:',
        error.message,
      );
      return 'failed';
    }
    accountId = data?.stripe_connect_account_id ?? null;
  } catch (e) {
    console.error(
      'delete-account: payout account lookup failed:',
      e instanceof Error ? e.message : String(e),
    );
    return 'failed';
  }
  if (!accountId) return 'skipped';
  const secretKey = Deno.env.get('STRIPE_SECRET_KEY');
  if (!secretKey) {
    console.error(
      `delete-account: stripe connect delete for ${accountId} impossible — STRIPE_SECRET_KEY unset`,
    );
    return 'failed';
  }
  try {
    const r = await fetch(stripeAccountUrl(accountId), {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${secretKey}` },
    });
    // 404 = the account no longer exists at Stripe (already closed) —
    // a successful no-op for Art 17(2) purposes, like RevenueCat.
    if (r.ok || r.status === 404) return 'ok';
    console.error(
      `delete-account: stripe connect delete for ${accountId} failed: ${r.status}`,
    );
    return 'failed';
  } catch (e) {
    console.error(
      `delete-account: stripe connect delete for ${accountId} failed:`,
      e instanceof Error ? e.message : String(e),
    );
    return 'failed';
  }
}

async function invalidatePushTokens(
  adminClient: DbClient,
  userId: string,
): Promise<ThirdPartyOutcome> {
  // Enumerate every platform's tokens. The DB cascade from
  // auth.users → device_tokens removes the rows when admin.deleteUser
  // runs at the end of this handler, so we don't have to delete
  // explicitly here. The provider-side cleanup is best-effort:
  //
  //   * Android (FCM): we POST to FCM's batchRemove which marks the
  //     tokens as invalidated on Google's routing tables.
  //   * iOS (APNs):  Apple does NOT publish a provider-side "unregister"
  //                  endpoint. Tokens become "Unregistered" only when
  //                  the device app explicitly calls
  //                  `unregisterForRemoteNotifications()` or when
  //                  Apple's own routing observes a 410 Gone via a
  //                  subsequent push attempt. Because we stop sending
  //                  the moment device_tokens cascades away, Apple's
  //                  routing observes the gap naturally; the audit-
  //                  flagged concern ("APNs continues to accept push
  //                  attempts") is moot when we are the only sender.
  //                  We still enumerate + log the count so an operator
  //                  reading the deletion_audit_log can correlate.
  //                  Per audit/account-deletion-completeness (2026-05-25).
  let androidTokens: string[] = [];
  let iosCount = 0;
  try {
    const { data, error } = await adminClient
      .from('device_tokens')
      .select('token, platform')
      .eq('user_id', userId);
    if (error) {
      console.error('delete-account: device_tokens lookup failed (code):', error.code ?? 'unknown');
      return 'failed';
    }
    for (const row of (data ?? []) as { token: string; platform: string }[]) {
      if (row.platform === 'android') androidTokens.push(row.token);
      else if (row.platform === 'ios') iosCount++;
    }
  } catch (e) {
    console.error(
      'delete-account: device_tokens lookup failed:',
      e instanceof Error ? e.message : String(e),
    );
    return 'failed';
  }
  if (iosCount > 0) {
    console.error(
      `delete-account: ${iosCount} iOS push token(s) removed via DB ` +
        'cascade — APNs publishes no provider-side unregister API.',
    );
  }
  const fcmServerKey = Deno.env.get('FCM_SERVER_KEY');
  if (!fcmServerKey || androidTokens.length === 0) {
    // No Android tokens OR no FCM key — there's nothing to notify.
    // Treat as `skipped`, distinct from `failed` so the audit trail
    // distinguishes "no recipient" from "recipient errored".
    return 'skipped';
  }
  try {
    const r = await fetch(FCM_BATCH_REMOVE_URL, {
      method: 'POST',
      headers: {
        Authorization: `key=${fcmServerKey}`,
        'content-type': 'application/json',
      },
      body: fcmBatchRemoveBody(androidTokens),
    });
    return r.ok ? 'ok' : 'failed';
  } catch (e) {
    console.error(
      'delete-account: fcm batchRemove failed:',
      e instanceof Error ? e.message : String(e),
    );
    return 'failed';
  }
}

// `jobs` (20260609_001) is a service-role-only queue with `payload`
// holding the user's UUID inside a jsonb. No FK to auth.users, so
// the cascade leaves a user's terminal jobs in the table forever.
// audit/account-deletion-completeness High: drain pre-cascade.
// Mandatory — failure aborts the delete so the user can retry.
//
// A queued bulk job (map_match, an import's run_climb ...) names a run, not
// a user, and carries the runner in `jobs.owner` (20280324100000) until it
// is claimed. Those rows go too: the run they name is about to cascade away,
// so the worker could only fail them. A photo job (photo_process,
// route_photo_process, club_photo_process) names its owner as `owner_id`, in
// every status, and the photo cascades away with the account.
//
// Jobs the cascade itself queues (route_photo_orphan_sweep /
// dm_image_orphan_sweep, `{"paths": ["<uid>/..."]}`) and the receipt
// enqueued below are NOT drained: they are what erases the bytes and
// confirms the erasure, so they must run. The jobs_scrub_terminal_payload
// trigger (migration 20280108121455) strips their paths / address when they
// finish, so the 30-day terminal retention keeps neither.
//
// A safety alert the user was the CONTACT of (safety_email / safety_sms) is
// not drained either: it is about the runner, who may be overdue. A trigger on
// auth.users takes the user out of it (migration 20280716100000), and takes
// their confirmed address off other runners' safety contacts (20280725100000).
// The alerts the user raised as the RUNNER are left for the same reason, and
// cleared the same way (migrations 20280722100000 and 20280725100100).
async function drainUserJobs(
  adminClient: DbClient,
  userId: string,
): Promise<{ ok: true; count: number } | { ok: false; reason: string }> {
  try {
    const { error, count } = await adminClient
      .from('jobs')
      .delete({ count: 'exact' })
      .or(
        `payload->>user_id.eq.${userId},payload->>owner_id.eq.${userId},owner.eq.${userId}`,
      );
    if (error) return { ok: false, reason: error.message };
    return { ok: true, count: count ?? 0 };
  } catch (e) {
    return { ok: false, reason: e instanceof Error ? e.message : String(e) };
  }
}

// `rate_limits.user_id` is NOT FK-cascaded to auth.users — the
// table also stores synthetic UUIDs from `ipBucketKey()` for anon
// webhook paths, which a FK would silently reject (see migration
// 20261003_001 for the rollback rationale). Explicit drain here
// closes the audit/gdpr High #1 "deleted UUID survives 24h" gap
// at deletion time; the hourly cron is the long-tail sweep.
async function drainUserRateLimits(
  adminClient: DbClient,
  userId: string,
): Promise<{ ok: true; count: number } | { ok: false; reason: string }> {
  try {
    const { error, count } = await adminClient
      .from('rate_limits')
      .delete({ count: 'exact' })
      .eq('user_id', userId);
    if (error) return { ok: false, reason: error.message };
    return { ok: true, count: count ?? 0 };
  } catch (e) {
    return { ok: false, reason: e instanceof Error ? e.message : String(e) };
  }
}

// `segments.author_id` (20260526_001) is `on delete set null`, so
// segments the user authored survive deletion as orphan rows. The
// segment NAME may carry PII (a toponym derived from the author's
// activity). audit/account-deletion-completeness Medium: anonymise
// pre-cascade — clear the name + null the FK so the leaderboard
// row keeps working but the author identity is unrecoverable.
// Mandatory — failure aborts the delete.
async function anonymiseAuthoredSegments(
  adminClient: DbClient,
  userId: string,
): Promise<{ ok: true; count: number } | { ok: false; reason: string }> {
  try {
    const { error, count } = await adminClient
      .from('segments')
      .update({ name: 'Anonymous segment', author_id: null }, { count: 'exact' })
      .eq('author_id', userId);
    if (error) return { ok: false, reason: error.message };
    return { ok: true, count: count ?? 0 };
  } catch (e) {
    return { ok: false, reason: e instanceof Error ? e.message : String(e) };
  }
}

// Vault holds Strava access + refresh tokens (20260603_001). The
// integrations row's FK to vault.secrets is `on delete set null`, so
// the cascade from auth.users -> integrations leaves the secrets
// orphaned. Explicit cleanup before the cascade.
//
// Self-audit (May 2026): the prior pass tried to delete via
// `adminClient.schema('vault').from('secrets').delete()`, which
// fails with PGRST106 — PostgREST only exposes `public` +
// `graphql_public`. Migration 20260918_001 adds a SECURITY DEFINER
// RPC `delete_user_integration_secrets(p_user_id uuid)` that does
// the vault.secrets DELETE on behalf of the service-role caller.
async function cleanupVaultSecrets(
  adminClient: DbClient,
  userId: string,
): Promise<{ ok: true } | { ok: false; reason: string }> {
  try {
    const { error } = await adminClient.rpc('delete_user_integration_secrets', {
      p_user_id: userId,
    });
    if (error) return { ok: false, reason: error.message };
    return { ok: true };
  } catch (e) {
    return { ok: false, reason: e instanceof Error ? e.message : String(e) };
  }
}

// `reports.target_id` is polymorphic (UUID with no FK because the
// target can be a user / club / route). When target_kind = 'user',
// the row stores the deleted user's id indefinitely — no cascade.
// Delete those rows explicitly before the auth-row cascade so the
// UUID doesn't outlive the user — except a report under legal hold,
// which a moderator placed so the reported person could not erase it
// by leaving (Art 17(3)(e), decisions § 2231).
async function deleteUserReports(
  adminClient: DbClient,
  userId: string,
): Promise<{ ok: true; count: number } | { ok: false; reason: string }> {
  try {
    const { error, count } = await adminClient
      .from('reports')
      .delete({ count: 'exact' })
      .eq('target_kind', 'user')
      .eq('target_id', userId)
      .eq('legal_hold', false);
    if (error) return { ok: false, reason: error.message };
    return { ok: true, count: count ?? 0 };
  } catch (e) {
    return { ok: false, reason: e instanceof Error ? e.message : String(e) };
  }
}

async function recordAudit(
  adminClient: DbClient,
  userId: string,
  result: DeletionAuditResult,
  notes: string | null = null,
  thirdPartyOutcomes: ThirdPartyOutcomes | null = null,
): Promise<void> {
  try {
    const hashed = await hashUserIdForAudit(userId);
    await adminClient
      .from('deletion_audit_log')
      .insert({
        hashed_user_id: hashed,
        result,
        notes,
        third_party_outcomes: thirdPartyOutcomes,
      });
  } catch (e) {
    // Best-effort. The audit log is a regulator-evidence trail; if
    // the write itself fails we still want the delete to complete.
    console.error(
      'delete-account: audit log write failed:',
      e instanceof Error ? e.message : String(e),
    );
  }
}

Deno.serve(withCors(refuseConnectorTokens(withSentry('delete-account', async (req: Request) => {
  if (req.method !== 'POST') {
    return new Response('Method not allowed', { status: 405 });
  }

  // delete-account takes no body — clamp tightly. The streamed reader
  // closes the chunked-transfer-encoding bypass that the bare header
  // check left open.
  const guarded = await readJsonWithLimit(req, 256);
  if ('tooLarge' in guarded) return guarded.tooLarge;

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) {
    return Response.json({ error: 'unauthorized' }, { status: 401 });
  }
  const userClient = createClient<Database>(
    Deno.env.get('SUPABASE_URL')!,
    publishableKey(),
    { global: { headers: { Authorization: authHeader } } },
  );

  const { data: { user }, error: userError } = await userClient.auth.getUser();
  if (!user) {
    // The first answer can be lost on the way back, and by then the account
    // is gone (decisions § 3186).
    if (isDeletedAccountToken(userError)) return Response.json({ ok: true });
    return Response.json({ error: 'unauthorized' }, { status: 401 });
  }

  // 3/hour. Destructive endpoint, but we want a typo or double-tap
  // to fail fast rather than panic-spam-cancelling. Once a delete
  // succeeds the user's auth row is gone, so a repeat is answered above.
  // Fail-closed: if the rate-limit RPC errors we 503 rather than
  // letting unbounded delete attempts through (the throttle is the
  // only thing between a stolen JWT and account-destruction spam).
  //
  // The slot is spent with a refund ticket: an attempt that ends in a 5xx
  // (a transient Vault / Storage / auth error, or a throw) gives it back, so
  // three server-side failures cannot lock the user out of erasure for an
  // hour. A 4xx or a success keeps it. The ticket never leaves this process.
  const { denied, spendId } = await spendRateLimitSlot(
    userClient,
    user.id,
    DELETE_BUCKET,
    3,
    3600,
    { failClosed: true },
  );
  if (denied) return denied;

  let res: Response;
  try {
    res = await eraseAccount({ id: user.id, email: user.email });
  } catch (e) {
    await refundRateLimitSlot(userClient, user.id, DELETE_BUCKET, spendId, 'threw');
    throw e;
  }
  if (refundsDeleteAttempt(res.status)) {
    await refundRateLimitSlot(userClient, user.id, DELETE_BUCKET, spendId, `status ${res.status}`);
  }
  return res;
}))));

// Everything after the rate-limit spend. Returns the handler's response; the
// caller refunds the spend on a 5xx. The rate_limits drain below deletes the
// bucket row itself, so a failure after that step finds no ticket to refund
// and the user's window is already fresh.
async function eraseAccount(user: { id: string; email?: string }): Promise<Response> {
  const adminClient = createClient<Database>(
    Deno.env.get('SUPABASE_URL')!,
    secretKey(),
  );

  // ─── Third-party cleanup outcomes ───
  // The third-party calls (Strava / Garmin deauthorize, RevenueCat
  // subscriber DELETE, FCM batchRemove, Stripe Connect account DELETE,
  // Sign in with Apple revoke) are irreversible, so they run LAST —
  // after every mandatory, abortable cleanup below and immediately
  // before admin.deleteUser. Run earlier, a transient Storage or DB
  // error would abort the delete and leave a live Threkir account whose
  // Stripe / RevenueCat records are already gone, and the retry would
  // see 404-as-ok. Each starts 'not_reached' so an audit row from an
  // abort records that none of them ran.
  //
  // Each call is best-effort: it can fail without aborting the delete (a
  // stale Strava token, an offline RevenueCat, FCM down — none of these
  // should strand a user mid-erasure). Errors are logged but swallowed.
  // Each helper returns 'ok' | 'skipped' | 'failed' which we surface to
  // the deletion_audit_log as the per-recipient Art 17(2) evidence trail.
  // All run before the auth-row cascade so the integrations /
  // device_tokens / instructor_payout_accounts rows still exist for the
  // lookups.
  //
  // Sentry (audit-findings 2026-05-30 High): no per-user purge call is
  // made — and none is required. Neither the web hooks
  // (apps/web/src/hooks.{client,server}.ts) nor the EF wrapper
  // (functions/_shared/sentry.ts) ever calls `Sentry.setUser`, and
  // `sendDefaultPii` is left at its `false` default, so error events are
  // NOT keyed on the user's UUID. Any UUID that incidentally lands in an
  // error message is covered by the existing `beforeSend` redaction +
  // Sentry's DPA retention window (the audit's stated accepted
  // alternative to a per-user purge). APNs likewise has no provider-side
  // unregister API — passive revocation is handled + documented in
  // invalidatePushTokens above.
  const thirdPartyOutcomes: ThirdPartyOutcomes = {
    strava_deauth: 'not_reached',
    garmin_deauth: 'not_reached',
    revenuecat_delete: 'not_reached',
    fcm_remove: 'not_reached',
    stripe_connect_delete: 'not_reached',
    apple_revoke: 'not_reached',
  };

  // The Strava / Garmin access tokens live in Vault, which the mandatory
  // cleanupVaultSecrets step below erases. Read them now (read-only — an
  // abort leaves them in place for the retry) and revoke at the end.
  // A Strava deauthorize revokes the athlete's whole grant, so it is
  // skipped when another live account holds the same athlete (a duplicate
  // that predates the unique index, decisions § 2622): the audit records
  // `skipped` (nothing of this user's alone to revoke) or, when the holder
  // lookup failed, `failed` (the grant may still be live). Read now, while
  // this user's integrations row still exists; the cascade removes it.
  const stravaToken = stravaRevokeLookup(
    await lookupOAuthToken(adminClient, user.id, 'strava'),
    await ownStravaGrantRevocable(adminClient, user.id),
  );
  const garminToken = await lookupOAuthToken(adminClient, user.id, 'garmin');

  // Per-table deleted-row counts for the audit trail. Only the tables
  // the EF drains / anonymises explicitly are countable here — the rows
  // that vanish inside admin.deleteUser's FK cascade are not visible to
  // the handler. Written to deletion_audit_log.notes on the `ok` path
  // (see formatDeletedCounts).
  const deletedCounts: Record<string, number> = {};

  // Capture the address + locale for the deletion-receipt email BEFORE the
  // cascade — both are unreadable afterwards (the worker can't resolve the
  // address post-deletion: GoTrue 404s, and user_settings cascades away). The
  // receipt is enqueued AFTER admin.deleteUser succeeds, so a failed delete
  // never sends a premature "your account was deleted". decisions §121.
  const receiptEmail = user.email ?? '';
  let receiptLocale = 'en';
  try {
    const { data: settings } = await adminClient
      .from('user_settings')
      .select('prefs')
      .eq('user_id', user.id)
      .maybeSingle();
    const prefs = (settings?.prefs ?? {}) as Record<string, unknown>;
    if (typeof prefs.locale === 'string') receiptLocale = prefs.locale;
  } catch (e) {
    // Locale is best-effort — fall back to English rather than fail the
    // delete over a non-critical detail.
    console.error(
      'delete-account: locale read failed (defaulting en):',
      e instanceof Error ? e.message : String(e),
    );
  }

  // ─── Mandatory cleanups before the cascade ───
  // These leak personal data past the auth-row cascade, so failure
  // must abort + leave the auth row intact (the user can retry).

  // reports.target_id (polymorphic, no FK). Stores the user's id
  // when target_kind = 'user'; orphans the UUID indefinitely if
  // we don't delete first.
  const reports = await deleteUserReports(adminClient, user.id);
  if (!reports.ok) {
    console.error('delete-account: reports cleanup failed:', reports.reason);
    await recordAudit(
      adminClient,
      user.id,
      'reports_cleanup_failed',
      reports.reason.slice(0, 200),
      thirdPartyOutcomes,
    );
    return Response.json({ error: 'reports cleanup failed' }, { status: 500 });
  }
  deletedCounts.reports = reports.count;

  // jobs queue (20260609_001, audit/account-deletion-completeness
  // High May 2026). No FK to auth.users, no cascade — the user's
  // UUID survives in `payload` forever if we don't drain first.
  const jobsDrain = await drainUserJobs(adminClient, user.id);
  if (!jobsDrain.ok) {
    console.error('delete-account: jobs drain failed:', jobsDrain.reason);
    await recordAudit(
      adminClient,
      user.id,
      'jobs_drain_failed',
      `jobs drain: ${jobsDrain.reason}`.slice(0, 200),
      thirdPartyOutcomes,
    );
    return Response.json({ error: 'jobs drain failed' }, { status: 500 });
  }
  deletedCounts.jobs = jobsDrain.count;

  // rate_limits drain — audit/gdpr High #1. The FK was rolled back
  // in 20261003_001 to keep the anon-path callers working; the
  // explicit drain here closes the same "deleted UUID survives"
  // gap without breaking strava-webhook + clip-public-track.
  const rl = await drainUserRateLimits(adminClient, user.id);
  if (!rl.ok) {
    console.error('[coach] rate_limits drain failed:', rl.reason);
    await recordAudit(
      adminClient,
      user.id,
      'rate_limits_drain_failed',
      `rate_limits drain: ${rl.reason}`.slice(0, 200),
      thirdPartyOutcomes,
    );
    return Response.json({ error: 'rate_limits drain failed' }, { status: 500 });
  }
  deletedCounts.rate_limits = rl.count;

  // segments.author_id (20260526_001, audit/account-deletion-
  // completeness Medium May 2026). `on delete set null` would leave
  // the segment name behind — anonymise the row pre-cascade so the
  // leaderboard keeps working without surfacing the author identity.
  const segs = await anonymiseAuthoredSegments(adminClient, user.id);
  if (!segs.ok) {
    console.error('delete-account: segments anonymise failed:', segs.reason);
    await recordAudit(
      adminClient,
      user.id,
      'segments_anonymise_failed',
      `segments anonymise: ${segs.reason}`.slice(0, 200),
      thirdPartyOutcomes,
    );
    return Response.json({ error: 'segments anonymise failed' }, { status: 500 });
  }
  deletedCounts.segments_anonymised = segs.count;

  // Delete Storage files. The `runs` bucket holds gzipped tracks + the
  // LEGACY per-user export blobs at `{user.id}/exports/<ts>.{csv,zip}`
  // (new ones land in `exports`, migration `20270602_001`); the
  // photo buckets hold user-uploaded imagery, all keyed under the
  // owner's `{user.id}/` prefix (each bucket's path-shape CHECK or
  // policy enforces it). The route-photos / club-photos rows cascade
  // with the auth user, so without this drain the bytes would sit
  // unreadable-but-retained forever — a GDPR Art 17 erasure gap
  // (audit/storage 2026-07). deletePrefix recurses through
  // pseudo-folders so exports/ + thumbnail subprefixes are fully
  // drained. A partial drain followed by the auth-row cascade orphans
  // blobs with no row to point at them, so we abort before deleting
  // the auth user — the user can retry once Storage recovers.
  //
  // `dm-images` is deliberately NOT prefix-drained: a direct-message photo
  // a report holds is moderation evidence that must outlive its sender's
  // account (issue #1216, decisions § 2231), and a prefix drain cannot tell
  // it apart without a check-then-delete race against a report filed
  // meanwhile. Erasure is row-driven instead: the auth-user cascade
  // deletes the sender's messages, which detaches and deletes every image
  // row no report names (migration 20271213121604), each delete queues a
  // dm_image_orphan_sweep job for its two objects, and the worker erases
  // them; dm_image_orphan_paths never returns an object a row still
  // names, and the nightly backstop sweeps anything left over.
  //
  // `avatars` (migration 20260927_001) is a PUBLIC bucket keyed under
  // `{user.id}/`, so a surviving object is a face photo anyone can still
  // fetch by URL after erasure. Its drain is mandatory like the others.
  try {
    for (
      const bucket of ['runs', 'exports', 'run-photos', 'route-photos', 'club-photos', 'avatars']
    ) {
      deletedCounts[`storage_${bucket}`] = await deletePrefix(
        adminClient,
        bucket,
        user.id,
      );
    }
  } catch (err) {
    console.error(
      'delete-account: Storage drain failed:',
      err instanceof Error ? err.message : String(err),
    );
    await recordAudit(
      adminClient,
      user.id,
      'storage_drain_failed',
      (err instanceof Error ? err.message : String(err)).slice(0, 200),
      thirdPartyOutcomes,
    );
    return Response.json(
      { error: 'storage drain failed' },
      { status: 500, headers: { 'content-type': 'application/json' } },
    );
  }

  // vault.secrets — Strava access + refresh tokens stored via
  // 20260603_001. Last of the abortable steps: an abort after it would leave
  // the retry no token to revoke, and the grant would outlive the account
  // with `strava_deauth: 'skipped'` on record. The integrations FK is
  // `on delete set null`, not cascade, so the cascade orphans the secrets.
  const vault = await cleanupVaultSecrets(adminClient, user.id);
  if (!vault.ok) {
    console.error('delete-account: vault cleanup failed:', vault.reason);
    await recordAudit(
      adminClient,
      user.id,
      'vault_cleanup_failed',
      vault.reason.slice(0, 200),
      thirdPartyOutcomes,
    );
    return Response.json({ error: 'vault cleanup failed' }, { status: 500 });
  }

  // Row data cascades from auth.users via ON DELETE CASCADE on every
  // table that references it. Migration 20260728_001 closed the gap
  // where eight tables had `references auth.users` without
  // `on delete cascade`, which used to make this admin.deleteUser
  // call 23503 for any user with even a user_profiles row.

  // ─── Irreversible third-party calls ───
  // Every abortable step above has passed; nothing from here to
  // admin.deleteUser may return early. Apple runs last of all.
  thirdPartyOutcomes.strava_deauth = await deauthorizeStrava(stravaToken);
  thirdPartyOutcomes.garmin_deauth = await deauthorizeGarmin(garminToken);
  thirdPartyOutcomes.revenuecat_delete = await deleteRevenueCatSubscriber(user.id);
  thirdPartyOutcomes.fcm_remove = await invalidatePushTokens(adminClient, user.id);
  thirdPartyOutcomes.stripe_connect_delete = await deleteStripeConnectAccount(
    adminClient,
    user.id,
  );
  thirdPartyOutcomes.apple_revoke = await revokeAppleSignIn(adminClient, user.id);

  const { error } = await adminClient.auth.admin.deleteUser(user.id);
  if (error) {
    console.error(
      'delete-account: admin.deleteUser failed:',
      error?.message ?? String(error),
    );
    await recordAudit(
      adminClient,
      user.id,
      'auth_delete_failed',
      (error?.message ?? String(error)).slice(0, 200),
      thirdPartyOutcomes,
    );
    return Response.json(
      { error: 'delete failed' },
      { status: 500, headers: { 'content-type': 'application/json' } },
    );
  }

  // Enqueue the account-deletion receipt — AFTER the cascade (so we never
  // send a premature receipt for a delete that failed) and AFTER the job
  // drain (the drained jobs all carried this user_id; this one deliberately
  // does NOT, so it isn't swept). The address + locale ride in the payload
  // because the worker can't resolve them now that the user is gone; the
  // worker dedups on a hash of the address via the non-cascading
  // account_deletion_receipts table, and the address leaves jobs.payload when
  // the job finishes (jobs_scrub_terminal_payload). Best-effort: a failure here cannot undo
  // the (already-completed) erasure, so log + continue. decisions §121.
  if (receiptEmail !== '') {
    try {
      const job = accountDeletionReceiptJobPayload(receiptEmail, receiptLocale);
      const { error: enqueueErr } = await adminClient.from('jobs').insert(job);
      if (enqueueErr) {
        console.error(
          'delete-account: receipt enqueue failed:',
          enqueueErr.message,
        );
      }
    } catch (e) {
      console.error(
        'delete-account: receipt enqueue failed:',
        e instanceof Error ? e.message : String(e),
      );
    }
  }

  await recordAudit(
    adminClient,
    user.id,
    'ok',
    formatDeletedCounts(deletedCounts),
    thirdPartyOutcomes,
  );
  return Response.json({ ok: true });
}
