// Helpers for the delete-account Edge Function. Audit/account-
// deletion-completeness (May 2026) expanded the handler from
// "drain Storage + admin.deleteUser" to a full third-party cleanup
// sweep. The pure parts of that expansion live here so they can be
// unit-tested without a Supabase / OAuth / RevenueCat / FCM stack.

// ─── third-party endpoints ───

export const STRAVA_DEAUTHORIZE_URL =
	'https://www.strava.com/oauth/deauthorize';

export function revenueCatSubscriberUrl(userId: string): string {
	// RevenueCat REST API: DELETE /v1/subscribers/{app_user_id}.
	// userId is a Supabase UUID — URL-safe but encode defensively in
	// case a future scheme uses non-URL chars.
	return `https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(userId)}`;
}

export function stripeAccountUrl(accountId: string): string {
	// Stripe REST API: DELETE /v1/accounts/{id} closes an Express
	// connected account the platform controls. accountId is a Stripe
	// acct_… id — URL-safe, but encode defensively like the RevenueCat
	// helper above.
	return `https://api.stripe.com/v1/accounts/${encodeURIComponent(accountId)}`;
}

export const FCM_BATCH_REMOVE_URL =
	'https://iid.googleapis.com/iid/v1:batchRemove';

export function fcmBatchRemoveBody(tokens: string[]): string {
	// Defensive cap: 1000 tokens is FCM's documented batch maximum.
	// The deletion path should never hit this in practice (a user
	// rarely has more than a handful of devices), but truncate
	// silently rather than 400 on a freak case.
	// Empties and repeats are dropped BEFORE the cap: filtered after it, a
	// list padded with blanks or duplicates spent the 1000 slots on them and
	// a real device token past that point was never unregistered.
	const capped = [...new Set(tokens.filter((t) => t.length > 0))].slice(0, 1000);
	return JSON.stringify({ registration_tokens: capped });
}

// ─── audit-log key derivation ───

/**
 * Pseudonymous hash of the user id, written to deletion_audit_log
 * so the table isn't itself a directory of deleted accounts.
 *
 * Two modes (keyed by whether `DELETION_AUDIT_KEY` is set):
 *
 *   * **Keyed (recommended)**: HMAC-SHA256(key, userId). An adversary
 *     who has a UUID and wants to test "was this user deleted?"
 *     cannot reproduce the hash without the key — the audit log
 *     becomes meaningfully pseudonymous. Set the env var to any
 *     ≥ 32-byte secret (operator task; see deployment.md).
 *
 *   * **Unkeyed (legacy)**: SHA-256(salt || userId). Same scheme as
 *     the original 20260917_001 audit log. Acceptable in the short
 *     term because the table is service-role only, but a holder of
 *     the UUID can reconstruct the hash and confirm deletion. The
 *     `audit/account-deletion-completeness` finding documents this.
 *
 * The mode is chosen per-call: existing rows under the legacy salt
 * are still resolvable by passing no key; new rows written after
 * the operator sets the env var use HMAC. Hex output either way.
 */
export async function hashUserIdForAudit(
	userId: string,
	options: { key?: string | undefined; salt?: string } = {},
): Promise<string> {
	const key = options.key ?? Deno.env.get('DELETION_AUDIT_KEY') ?? '';
	const enc = new TextEncoder();
	let digest: ArrayBuffer;
	if (key.length > 0) {
		const cryptoKey = await crypto.subtle.importKey(
			'raw',
			enc.encode(key),
			{ name: 'HMAC', hash: 'SHA-256' },
			false,
			['sign'],
		);
		digest = await crypto.subtle.sign('HMAC', cryptoKey, enc.encode(userId));
	} else {
		const salt = options.salt ?? 'threkir-deletion-audit-v1';
		digest = await crypto.subtle.digest('SHA-256', enc.encode(`${salt}:${userId}`));
	}
	const bytes = new Uint8Array(digest);
	let hex = '';
	for (const b of bytes) hex += b.toString(16).padStart(2, '0');
	return hex;
}

// ─── per-table deleted-row counts ───

/**
 * Compact JSON encoding of the per-table row counts the delete-account
 * saga removed (or anonymised) before the auth-row cascade, written to
 * `deletion_audit_log.notes` on a successful erasure. It is the Art
 * 5(2) accountability counterpart to `third_party_outcomes`: a
 * structured "we deleted N jobs, M rate-limit rows, K reports, …" so a
 * regulator's "what did you actually erase for user X?" has an answer
 * beyond a bare `ok`.
 *
 * It rides in `notes` (rather than a dedicated column) because the
 * audit row's `result` already disambiguates: `result='ok'` → notes is
 * this counts JSON; a `*_failed` result → notes is the failure reason.
 * Only the tables the EF drains explicitly are counted — the rows that
 * vanish inside `auth.admin.deleteUser`'s FK cascade are not
 * individually visible to the handler.
 *
 * Returns null for an empty map (nothing was drained). Stays inside the
 * column's 200-char CHECK: the key set is small + bounded, but if a
 * freak total ever overruns we emit a still-valid-JSON summary rather
 * than risk a 23514 that would lose the whole audit row.
 */
export function formatDeletedCounts(
	counts: Record<string, number>,
): string | null {
	const keys = Object.keys(counts);
	if (keys.length === 0) return null;
	const json = JSON.stringify(counts);
	if (json.length <= 200) return json;
	const total = keys.reduce((sum, k) => sum + (counts[k] ?? 0), 0);
	return JSON.stringify({ tables: keys.length, total_rows: total });
}

// ─── result codes (mirror the deletion_audit_log CHECK) ───

// Keep in lockstep with the deletion_audit_log result CHECK
// (20260917_001 + 20261111_001). Each saga step that can fail before the
// auth-row cascade has its own code so the Art 17(2) trail says which step
// failed (audit-findings 2026-05-30 Medium).
export type DeletionAuditResult =
	| 'ok'
	| 'storage_drain_failed'
	| 'auth_delete_failed'
	| 'reports_cleanup_failed'
	| 'vault_cleanup_failed'
	| 'jobs_drain_failed'
	| 'rate_limits_drain_failed'
	| 'segments_anonymise_failed';

// ─── per-third-party outcome record (lands in deletion_audit_log.third_party_outcomes) ───

/**
 * GDPR Art 17(2) recipient-notification evidence trail. The
 * delete-account EF calls third parties as best-effort; this
 * record makes the outcome of each call auditable post-fact.
 *
 *   * `ok`       — the call succeeded.
 *   * `skipped`  — there was nothing to clean (no token / no
 *                  Android device / RevenueCat key unset). Distinct
 *                  from `failed` because no recipient notification
 *                  was required.
 *   * `failed`   — the call raised. Operator can replay, except
 *                  `apple_revoke`: its token goes with the account.
 */
export type ThirdPartyOutcome = 'ok' | 'skipped' | 'failed';

/// The token delete-account carries from the up-front Vault read to the
/// revoke at the end. `accessToken: null` revokes nothing and reads as
/// `skipped`; `failed: true` reads as `failed`.
export type OAuthTokenLookup =
	| { failed: true }
	| { failed: false; accessToken: string | null };

/// Gate the Strava token on whether the grant is this user's alone
/// (`ownStravaGrantRevocable`, decisions § 2622). A Strava deauthorize
/// revokes the athlete's whole grant to this app, so with another live link
/// on the same athlete the revoke would cut that account off: the token is
/// dropped and the audit says `skipped`, the existing value for "no revoke
/// was owed" (the grant is still in use by someone who has not asked to
/// leave). A failed holder lookup drops it too, as `failed`: no revoke
/// happened and the grant may still be live, which is what an operator
/// reading the audit needs to know. A failed token read stays `failed`.
export function stravaRevokeLookup(
	lookup: OAuthTokenLookup,
	grant: 'revoke' | 'shared' | 'lookup_failed',
): OAuthTokenLookup {
	if (lookup.failed || grant === 'revoke') return lookup;
	if (grant === 'shared') return { failed: false, accessToken: null };
	return { failed: true };
}

/// A type alias rather than an interface, and that is load-bearing: this
/// record is written straight into the `deletion_audit_log.third_party_outcomes`
/// jsonb column, and TypeScript gives an object-literal type alias an implicit
/// index signature while an interface gets none — so as an interface it is not
/// assignable to `Json` and the audit write does not typecheck.
export type ThirdPartyOutcomes = {
	strava_deauth: ThirdPartyOutcome | 'not_reached';
	garmin_deauth: ThirdPartyOutcome | 'not_reached';
	revenuecat_delete: ThirdPartyOutcome | 'not_reached';
	fcm_remove: ThirdPartyOutcome | 'not_reached';
	stripe_connect_delete: ThirdPartyOutcome | 'not_reached';
	// 'not_reached' only on an audit row from a deletion that aborted before
	// the third-party calls, which all run last (Apple last of all) so that
	// an abort leaves every third-party record intact for the retry.
	apple_revoke: ThirdPartyOutcome | 'not_reached';
};

// ─── account-deletion receipt enqueue ───

// RECEIPT_EXACT / RECEIPT_BASE mirror emailExact / emailBase in the worker's
// email_i18n.go, which in turn mirror EXACT / BASE_TO_LOCALE in the web
// negotiator (apps/web/src/lib/i18n/locale.ts). The three tables are the same
// table; the copies exist because these are three deployment units (a Deno
// Edge Function, a Go binary, a browser bundle) with no shared module between
// them, and `RECEIPT_LOCALES` below is what a drift test can compare.
//
// The Portuguese rows are why this is a table and not a `switch`: `pt-BR`
// reaches Brazilian by its own tag — Android, iOS and every browser report
// the region — while the bare `pt` and the other European-orthography regions
// (`pt-AO`, `pt-MZ`, `pt-CV`) have nowhere else to land and resolve to
// European. This was `startsWith('pt')` → `pt-BR`, so the receipt confirming
// a Lisbon reader's account erasure — the last mail we ever send them —
// arrived in Brazilian Portuguese (decisions § 761).
const RECEIPT_EXACT: Record<string, string> = {
	en: 'en',
	de: 'de',
	fr: 'fr',
	es: 'es',
	ja: 'ja',
	'pt-br': 'pt-BR',
	'pt-pt': 'pt-PT',
};

const RECEIPT_BASE: Record<string, string> = {
	en: 'en',
	de: 'de',
	fr: 'fr',
	es: 'es',
	ja: 'ja',
	pt: 'pt-PT',
};

// The locales the worker's account_deleted copy exists in. Derived from the
// exact table so adding a row there is the whole edit — a hand-kept second
// list is what let the worker's own set drift out of reach of its guards.
export const RECEIPT_LOCALES: readonly string[] = Object.values(RECEIPT_EXACT)
	.filter((v, i, a) => a.indexOf(v) === i)
	.sort();

// normalizeReceiptLocale mirrors the worker's normalizeEmailLocale
// (apps/job_worker/internal/email_i18n.go): map an arbitrary BCP-47-ish
// `user_settings.prefs.locale` to one of the supported email locales, else
// 'en'. Doing it here keeps a junk pref value out of the job payload; the
// worker normalizes again defensively.
export function normalizeReceiptLocale(tag: unknown): string {
	if (typeof tag !== 'string') return 'en';
	const t = tag.trim().toLowerCase().replaceAll('_', '-');
	if (t === '') return 'en';
	const exact = RECEIPT_EXACT[t];
	if (exact) return exact;
	const sep = t.indexOf('-');
	const base = sep >= 0 ? t.slice(0, sep) : t;
	return RECEIPT_BASE[base] ?? 'en';
}

// accountDeletionReceiptJobPayload builds the `lifecycle_email` job the
// delete-account handler enqueues AFTER the auth-row cascade, carrying the
// address + locale INLINE (the user is gone — the worker can't look the
// address up via GoTrue). Crucially it carries NO `user_id`: the handler's
// job-drain filters on `payload->>user_id`, so a payload without that key is
// naturally exempt and won't be swept by a concurrent re-run. The worker
// dedups on a hash of the address (account_deletion_receipts), not the
// now-gone user id. decisions §121.
export function accountDeletionReceiptJobPayload(
	email: string,
	locale: string,
): { kind: string; payload: Record<string, string> } {
	return {
		kind: 'lifecycle_email',
		payload: {
			template: 'account_deleted',
			email,
			locale: normalizeReceiptLocale(locale),
		},
	};
}

// Whether a finished delete attempt gives its rate-limit slot back. Only a
// server-side failure does: a transient Vault / Storage / auth error is not
// the caller's doing, and with a 3/hour budget three of them would otherwise
// lock the user out of erasure for an hour. A 4xx (bad request, a 429 that
// spent nothing) or a success keeps the slot, so the budget still bounds a
// stolen JWT hammering the endpoint.
export function refundsDeleteAttempt(status: number): boolean {
  return status >= 500 && status <= 599;
}

// ─── a repeated request, after the account is gone ───

/// Whether `auth.getUser()` failed because the token is good and its user no
/// longer exists. Auth's `/user` checks the signature (whichever key signed
/// it) and the expiry first and answers `bad_jwt` to a forged or expired
/// token, so `user_not_found` proves both halves. A live account whose session
/// was revoked is `session_not_found` and a banned one `user_banned`.
///
/// The phone erases its only copy on a yes, so this names the one answer that
/// is a yes; every other error, an unreachable Auth included, is a no.
export function isDeletedAccountToken(error: unknown): boolean {
	if (!error || typeof error !== 'object') return false;
	const { name, status, code } = error as { name?: unknown; status?: unknown; code?: unknown };
	return name === 'AuthApiError' && status === 403 && code === 'user_not_found';
}
