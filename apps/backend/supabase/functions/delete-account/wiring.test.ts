// Source-grep architecture guards for the delete-account handler.
//
// The handler itself is hard to unit test in Deno (it needs a live
// Supabase + the actual auth.users / vault / Storage state). The
// audit/account-deletion-completeness (May 2026) fixes are
// behavioural — third-party cleanups, vault drain, reports
// cleanup, audit log — and would silently regress if a future
// refactor moves them around or drops them. These guards pin the
// call sites in source.
//
// Mirrors the source-grep pattern in apps/watch_wear/.../*WiringTest.kt.

import { assert } from 'https://deno.land/std@0.224.0/assert/mod.ts';

const SRC = await Deno.readTextFile(
	new URL('./index.ts', import.meta.url),
);

Deno.test('handler calls deauthorizeStrava before admin.deleteUser', () => {
	const deauth = SRC.indexOf('deauthorizeStrava(stravaToken)');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(
		deauth !== -1,
		'handler must call deauthorizeStrava — otherwise Strava keeps the ' +
			"deleted user's token live (audit/gdpr Art 17)",
	);
	assert(
		del !== -1,
		'handler must call adminClient.auth.admin.deleteUser',
	);
	assert(
		deauth < del,
		'deauthorizeStrava must run BEFORE admin.deleteUser',
	);
});

Deno.test('handler calls deauthorizeGarmin before admin.deleteUser', () => {
	// Garmin OAuth is deferred (no tokens today → deauthorizeGarmin
	// no-ops to 'skipped'), but the call is wired + ordered like Strava
	// so deletion revokes the grant the moment OAuth lands rather than
	// silently forgetting Garmin (audit-findings 2026-05-30 High).
	// Reason: the integrations row is needed for the token lookup, so it
	// must run before the auth-row cascade — same constraint as Strava.
	const deauth = SRC.indexOf('deauthorizeGarmin(garminToken)');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(
		deauth !== -1,
		'handler must call deauthorizeGarmin so the deletion sweep accounts ' +
			'for Garmin OAuth once it ships (audit/gdpr Art 17)',
	);
	assert(
		deauth < del,
		'deauthorizeGarmin must run BEFORE admin.deleteUser',
	);
});

Deno.test('handler calls deleteRevenueCatSubscriber before admin.deleteUser', () => {
	const rc = SRC.indexOf('deleteRevenueCatSubscriber(user.id)');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(rc !== -1, 'handler must call deleteRevenueCatSubscriber');
	assert(
		rc < del,
		'deleteRevenueCatSubscriber must run before admin.deleteUser',
	);
});

Deno.test('handler calls invalidatePushTokens before admin.deleteUser', () => {
	const push = SRC.indexOf('invalidatePushTokens(adminClient, user.id)');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(push !== -1, 'handler must call invalidatePushTokens');
	assert(
		push < del,
		'invalidatePushTokens must run before admin.deleteUser — the ' +
			'device_tokens rows cascade away with the auth user',
	);
});

Deno.test('invalidatePushTokens enumerates iOS tokens alongside Android', () => {
	// Reason: audit/account-deletion-completeness (2026-05-25). The
	// pre-fix function filtered .eq('platform', 'android'), missing
	// iOS tokens entirely. The current shape selects token + platform
	// and branches inside the loop so the iOS count is logged and
	// the audit trail can correlate.
	const helperBody = SRC.match(/async function invalidatePushTokens[\s\S]*?\n\}/);
	assert(helperBody, 'invalidatePushTokens must exist in delete-account/index.ts');
	const body = helperBody![0];
	assert(
		!body.includes(".eq('platform', 'android')"),
		'invalidatePushTokens must NOT filter on platform=android — that ' +
			'was the pre-fix shape that silently ignored every iOS token',
	);
	assert(
		body.includes("select('token, platform')"),
		'invalidatePushTokens must read the platform column so iOS tokens ' +
			'are enumerated alongside Android',
	);
});

Deno.test('handler calls deleteStripeConnectAccount before admin.deleteUser', () => {
	// instructor_payout_accounts.user_id cascades with the auth user, so
	// the Stripe Express account id is only readable pre-cascade. Without
	// this call the live Connect account (KYC data, bank details) survives
	// erasure on Stripe's side with our mapping to it destroyed
	// (audit/account-deletion-completeness 2026-07 High).
	const stripe = SRC.search(/deleteStripeConnectAccount\(\s*adminClient,\s*user\.id,?\s*\)/);
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(stripe !== -1, 'handler must call deleteStripeConnectAccount');
	assert(
		stripe < del,
		'deleteStripeConnectAccount must run BEFORE admin.deleteUser — the ' +
			'instructor_payout_accounts row holding the account id cascades away',
	);
});

Deno.test('handler calls cleanupVaultSecrets before admin.deleteUser', () => {
	const vault = SRC.indexOf('cleanupVaultSecrets(adminClient, user.id)');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(vault !== -1, 'handler must call cleanupVaultSecrets');
	assert(
		vault < del,
		'cleanupVaultSecrets must run before admin.deleteUser — ' +
			"integrations FK is `on delete set null` so the cascade orphans " +
			'vault.secrets rows otherwise',
	);
});

Deno.test('handler calls deleteUserReports before admin.deleteUser', () => {
	const reports = SRC.indexOf('deleteUserReports(adminClient, user.id)');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(reports !== -1, 'handler must call deleteUserReports');
	assert(
		reports < del,
		'deleteUserReports must run before admin.deleteUser — ' +
			"reports.target_id is polymorphic with no FK, so cascade " +
			'leaves the deleted user uuid in place forever otherwise',
	);
});

Deno.test('deleteUserReports keeps a report under legal hold', () => {
	// A moderator's hold exists so the reported person cannot erase the
	// report by deleting their account (decisions § 2231). The purge honours
	// it in SQL; this sweep is the other delete path that must.
	const start = SRC.indexOf('async function deleteUserReports(');
	const end = SRC.indexOf('\n}\n', start);
	assert(start !== -1 && end !== -1, 'deleteUserReports is no longer where this test looks');
	assert(
		SRC.slice(start, end).includes(".eq('legal_hold', false)"),
		'deleteUserReports must filter legal_hold = false',
	);
});

Deno.test('handler walks every user-content bucket in the mandatory drain', () => {
	// All six drains are mandatory: a failure aborts before the auth-row
	// cascade. route-photos + club-photos rows cascade with the auth
	// user, so dropping either bucket from this loop retains the photo
	// bytes forever — the GDPR Art 17 gap audit/storage 2026-07 found.
	// `exports` joined the loop with migration `20270602_001`, which moved
	// the Art 20 artifacts off the `runs` bucket and its 25 MB object cap
	// (decisions §703); omitting it would retain a full copy of the
	// subject's history after erasure — the worst possible Art 17 gap.
	assert(
		/const\s+bucket\s+of\s+\['runs',\s*'exports',\s*'run-photos',\s*'route-photos',\s*'club-photos',\s*'avatars'\]/
			.test(SRC),
		'handler must iterate runs + exports + run-photos + route-photos + ' +
			'club-photos + avatars in the mandatory bucket-drain loop',
	);
});

Deno.test('the avatars drain is mandatory, not best-effort', () => {
	// `avatars` (migration 20260927_001) is a PUBLIC bucket: an object that
	// survives erasure is a face photo anyone can still fetch by URL. It
	// used to be drained outside the mandatory try/catch with every error
	// swallowed (on the stale premise that the bucket did not exist yet).
	// It must ride the mandatory loop, so a failure aborts with
	// storage_drain_failed and its object count lands in deletedCounts.
	assert(
		!/deletePrefix\(adminClient,\s*'avatars'/.test(SRC),
		'avatars must be drained by the mandatory bucket loop, not a separate best-effort call',
	);
	assert(
		!/Bucket not found/.test(SRC),
		'no drain may swallow a bucket-not-found error: every bucket the handler drains exists',
	);
	const loop = SRC.indexOf("'club-photos', 'avatars']");
	const tryAt = SRC.lastIndexOf('try {', loop);
	const catchAt = SRC.indexOf('} catch (err) {', loop);
	const abort = SRC.indexOf("'storage_drain_failed'", catchAt);
	const ret = SRC.indexOf("{ error: 'storage drain failed' }", catchAt);
	assert(loop !== -1 && tryAt !== -1 && catchAt !== -1, 'the bucket loop must sit in a try/catch');
	assert(
		abort !== -1 && ret !== -1 && ret < SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)'),
		'a failing bucket drain (avatars included) must record storage_drain_failed and return 500',
	);
});

Deno.test('dm-images is erased row-driven, never prefix-drained', () => {
	// A direct-message photo a report holds is moderation evidence that
	// outlives the sender's account (issue #1216). The rows go by cascade and
	// the worker's dm_image_orphan_sweep erases exactly the objects no row
	// names; a prefix drain here would erase the held evidence too.
	assert(
		!/deletePrefix\([^)]*'dm-images'/.test(SRC) && !/\[[^\]]*'dm-images'[^\]]*\]/.test(SRC),
		'dm-images must not be prefix-drained: it would delete report-held evidence',
	);
	assert(
		/`dm-images` is deliberately NOT prefix-drained/.test(SRC),
		'the handler must say why dm-images is absent from the drain',
	);
});

Deno.test('handler writes an audit row on every path that can succeed or fail', () => {
	// Seven recordAudit call sites after the May 2026 closeouts:
	// ok + vault + reports + jobs + segments + storage + auth.
	const matches = SRC.match(/recordAudit\(/g) ?? [];
	assert(
		matches.length >= 7,
		`handler must call recordAudit on every outcome (ok + vault + ` +
			`reports + jobs + segments + storage + auth); found ` +
			`${matches.length} call sites`,
	);
});

Deno.test('handler drains user jobs pre-cascade (audit/account-deletion-completeness High)', () => {
	// jobs.payload->>'user_id' is the user's UUID embedded in a jsonb
	// queue payload. No FK to auth.users — the cascade leaves it
	// behind forever if we don't delete first.
	const drain = SRC.indexOf('drainUserJobs(adminClient, user.id)');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(drain !== -1, 'handler must call drainUserJobs');
	assert(drain < del, 'drainUserJobs must run before admin.deleteUser');
});

Deno.test('the jobs drain also removes the photo jobs and the queued bulk jobs that name the user', () => {
	// A bulk job's payload names a run, not a user; the runner is in
	// jobs.owner until the claim clears it. A photo job names them as
	// owner_id and keeps it when it finishes. One delete covers all three so deletedCounts.jobs stays one exact count.
	const start = SRC.indexOf('async function drainUserJobs(');
	const body = SRC.slice(start, SRC.indexOf('\n}\n', start));
	assert(start !== -1, 'drainUserJobs must exist');
	assert(
		body.includes(
			'`payload->>user_id.eq.${userId},payload->>owner_id.eq.${userId},owner.eq.${userId}`',
		),
		'drainUserJobs must match payload->>user_id, payload->>owner_id OR owner',
	);
	assert(
		(body.match(/\.delete\(\{ count: 'exact' \}\)/g) ?? []).length === 1,
		'one delete, so the count is not split across two calls',
	);
});

Deno.test('handler anonymises authored segments pre-cascade (audit/account-deletion-completeness Medium)', () => {
	// segments.author_id FK is `on delete set null`. Without an
	// explicit anonymise, the deleted user's contributed segments
	// survive with their (potentially PII-bearing) names.
	const anon = SRC.indexOf('anonymiseAuthoredSegments(adminClient, user.id)');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(anon !== -1, 'handler must call anonymiseAuthoredSegments');
	assert(anon < del, 'anonymiseAuthoredSegments must run before admin.deleteUser');
});

Deno.test('handler builds a third_party_outcomes record from the best-effort calls', () => {
	// GDPR Art 17(2) evidence trail — each call's outcome must land
	// in deletion_audit_log.third_party_outcomes via recordAudit's
	// fifth argument. garmin_deauth is wired even though Garmin OAuth is
	// deferred (it no-ops to 'skipped' today) so the deletion path can't
	// silently forget Garmin once OAuth lands — audit-findings 2026-05-30.
	const built = /const\s+thirdPartyOutcomes\s*:\s*ThirdPartyOutcomes\s*=\s*\{[^}]*strava_deauth:\s*'not_reached'[^}]*garmin_deauth:\s*'not_reached'[^}]*revenuecat_delete:\s*'not_reached'[^}]*fcm_remove:\s*'not_reached'[^}]*stripe_connect_delete:\s*'not_reached'[^}]*apple_revoke:\s*'not_reached'[^}]*\}/m
		.test(SRC);
	assert(
		built,
		'handler must start every ThirdPartyOutcomes key at not_reached, so an ' +
			'audit row from an abort records that no third-party call ran',
	);
	for (
		const fill of [
			'thirdPartyOutcomes.strava_deauth = await deauthorizeStrava(',
			'thirdPartyOutcomes.garmin_deauth = await deauthorizeGarmin(',
			'thirdPartyOutcomes.revenuecat_delete = await deleteRevenueCatSubscriber(',
			'thirdPartyOutcomes.fcm_remove = await invalidatePushTokens(',
			'thirdPartyOutcomes.stripe_connect_delete = await deleteStripeConnectAccount(',
			'thirdPartyOutcomes.apple_revoke = await revokeAppleSignIn(',
		]
	) {
		assert(SRC.includes(fill), `handler must record ${fill.split(' =')[0]} from its call`);
	}
	// And recordAudit must receive it on every call site. Count the
	// argument uses (`thirdPartyOutcomes` immediately followed by `,` or
	// `)`) rather than matching a specific indentation — the ok-path call
	// is multi-line now that it also threads the deleted-counts note.
	const argUses = SRC.match(/thirdPartyOutcomes[,)]/g) ?? [];
	const callSites = SRC.match(/recordAudit\(/g) ?? [];
	assert(
		argUses.length >= callSites.length - 1,
		`every recordAudit call must thread thirdPartyOutcomes as its final ` +
			`argument; found ${argUses.length} arg uses for ${callSites.length - 1} ` +
			`call sites (one recordAudit match is the function definition)`,
	);
});

Deno.test('handler records per-table deleted-row counts on the ok path', () => {
	// audit/account-deletion-completeness — the bare `ok` result code
	// said nothing about WHAT was erased. The handler now accumulates a
	// deletedCounts map (jobs / rate_limits / reports / segments / each
	// drained Storage bucket) and threads it through formatDeletedCounts
	// into the audit row so the Art 5(2) accountability trail is
	// quantitative. A refactor that drops the accumulation would silently
	// regress the evidence trail.
	assert(
		/const\s+deletedCounts\s*:\s*Record<string,\s*number>\s*=\s*\{\}/.test(SRC),
		'handler must declare a deletedCounts accumulator',
	);
	for (const key of [
		'deletedCounts.reports',
		'deletedCounts.jobs',
		'deletedCounts.rate_limits',
		'deletedCounts.segments_anonymised',
	]) {
		assert(
			SRC.includes(`${key} =`),
			`handler must record ${key} after the matching drain succeeds`,
		);
	}
	assert(
		/deletedCounts\[`storage_\$\{bucket\}`\]\s*=\s*await\s+deletePrefix/.test(SRC),
		'handler must record a per-bucket Storage object count from deletePrefix',
	);
	const okAudit = SRC.match(
		/recordAudit\(\s*adminClient,\s*user\.id,\s*'ok',\s*formatDeletedCounts\(deletedCounts\),/m,
	);
	assert(
		okAudit,
		"the ok-path recordAudit must pass formatDeletedCounts(deletedCounts) as its notes argument",
	);
});

Deno.test('count-returning drains request an exact row count', () => {
	// The per-table counts are only meaningful if the delete/update
	// calls actually ask PostgREST for the affected-row count. A
	// refactor that drops `{ count: 'exact' }` would silently report 0
	// for every table.
	for (const helper of ['jobs', 'rate_limits']) {
		assert(
			SRC.includes(`.from('${helper}')`),
			`expected a drain against ${helper}`,
		);
	}
	const exactDeletes = SRC.match(/\.delete\(\{ count: 'exact' \}\)/g) ?? [];
	assert(
		exactDeletes.length >= 3,
		`jobs + rate_limits + reports drains must use .delete({ count: 'exact' }); ` +
			`found ${exactDeletes.length}`,
	);
	assert(
		/\.update\(\s*\{[^}]*\},\s*\{ count: 'exact' \}\s*\)/.test(SRC),
		"segments anonymise must use .update(values, { count: 'exact' }) to report its row count",
	);
});

Deno.test('handler uses the shared lib.ts helpers (no duplicated URL constants)', () => {
	// If the URL constants are inlined here, a future audit pass
	// will silently miss a URL-string change in lib.ts.
	//
	// Each `!` below is also satisfied by a handler that no longer calls the
	// third party at all, which is the more likely regression of the two — so
	// the positive is asserted first: the shared helper is actually used.
	for (
		const helper of [
			'STRAVA_DEAUTHORIZE_URL',
			'revenueCatCustomerUrl(',
			'stripeAccountUrl(',
			'FCM_BATCH_REMOVE_URL',
		]
	) {
		assert(SRC.includes(helper), `the handler no longer uses ${helper} from ./lib.ts`);
	}
	assert(
		!/['"]https:\/\/www\.strava\.com\/oauth\/deauthorize['"]/.test(SRC),
		'handler must use STRAVA_DEAUTHORIZE_URL from ./lib.ts, not an inline string',
	);
	assert(
		!/['"]https:\/\/api\.revenuecat\.com/.test(SRC),
		'handler must use revenueCatCustomerUrl() from ./lib.ts',
	);
	assert(
		!/['"]https:\/\/iid\.googleapis\.com/.test(SRC),
		'handler must use FCM_BATCH_REMOVE_URL from ./lib.ts',
	);
	assert(
		!/['"]https:\/\/api\.stripe\.com/.test(SRC),
		'handler must use stripeAccountUrl() from ./lib.ts',
	);
});

Deno.test('the Apple revoke runs after every mandatory cleanup and immediately before admin.deleteUser', () => {
	// An abort anywhere earlier must leave the token for the retry; reading it
	// any earlier would revoke a grant on an account that then survives.
	const revoke = SRC.indexOf('thirdPartyOutcomes.apple_revoke = await revokeAppleSignIn(');
	const del = SRC.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(revoke !== -1, 'handler must call revokeAppleSignIn');
	for (const cleanup of ['cleanupVaultSecrets(', 'deleteUserReports(', 'drainUserJobs(', 'drainUserRateLimits(', 'anonymiseAuthoredSegments(', "'club-photos', 'avatars']"]) {
		const at = SRC.indexOf(cleanup);
		assert(at !== -1 && at < revoke, `${cleanup} must run before the Apple revoke`);
	}
	assert(revoke < del, 'the Apple revoke must run before admin.deleteUser');
	assert(!SRC.slice(revoke, del).includes('return '), 'nothing between the revoke and admin.deleteUser may abort the deletion');
	assert(!SRC.includes('take_apple_refresh_token'), 'the token must be read, not consumed');
});

// The handler body after the request is authenticated: helper bodies above
// Deno.serve call no third party themselves, so ordering is judged here.
const HANDLER = SRC.slice(SRC.indexOf('Deno.serve('));

const THIRD_PARTY_CALLS = [
	'deauthorizeStrava(',
	'deauthorizeGarmin(',
	'deleteRevenueCatSubscriber(',
	'invalidatePushTokens(',
	'deleteStripeConnectAccount(',
	'revokeAppleSignIn(',
];

const MANDATORY_ABORTS = [
	'vault_cleanup_failed',
	'reports_cleanup_failed',
	'jobs_drain_failed',
	'rate_limits_drain_failed',
	'segments_anonymise_failed',
	'storage_drain_failed',
];

Deno.test('a failing mandatory step returns before any irreversible third-party call', () => {
	// Security audit 2026-11: the Stripe Connect DELETE, RevenueCat subscriber
	// DELETE and Strava deauthorize ran BEFORE the abortable cleanups. A
	// transient Storage error then left a live Threkir account whose Stripe /
	// RevenueCat records were already gone, and the retry saw 404-as-ok. Every
	// abort path (its recordAudit result code and the `return` that follows)
	// must come before the first third-party call, so a failing mandatory step
	// leaves every third-party call un-called.
	const firstThirdParty = Math.min(
		...THIRD_PARTY_CALLS.map((c) => {
			const at = HANDLER.indexOf(c);
			assert(at !== -1, `handler must call ${c}`);
			return at;
		}),
	);
	for (const code of MANDATORY_ABORTS) {
		const at = HANDLER.indexOf(`'${code}'`);
		assert(at !== -1, `handler must record ${code} when that step fails`);
		const ret = HANDLER.indexOf('return Response.json(', at);
		assert(ret !== -1 && ret < firstThirdParty, `the ${code} abort must return before any third-party call`);
	}
	const del = HANDLER.indexOf('adminClient.auth.admin.deleteUser(user.id)');
	assert(
		!HANDLER.slice(firstThirdParty, del).includes('return '),
		'nothing between the first third-party call and admin.deleteUser may abort the deletion',
	);
	assert(
		HANDLER.indexOf('revokeAppleSignIn(') > Math.max(
			...THIRD_PARTY_CALLS.filter((c) => c !== 'revokeAppleSignIn(').map((c) => HANDLER.indexOf(c)),
		),
		'the Apple revoke stays last of the third-party calls',
	);
});

Deno.test('OAuth tokens are read before the Vault cleanup erases them, revoked after', () => {
	// The Strava / Garmin tokens live in Vault, which cleanupVaultSecrets
	// erases. Moving the revoke after it means the token must be read first
	// (read-only, harmless on abort) and carried to the revoke.
	const vault = HANDLER.indexOf('cleanupVaultSecrets(adminClient, user.id)');
	for (const provider of ['strava', 'garmin']) {
		const lookup = HANDLER.indexOf(`lookupOAuthToken(adminClient, user.id, '${provider}')`);
		assert(lookup !== -1, `handler must read the ${provider} token with lookupOAuthToken`);
		assert(lookup < vault, `the ${provider} token must be read before cleanupVaultSecrets erases it`);
	}
	assert(
		HANDLER.indexOf('deauthorizeStrava(stravaToken)') > vault,
		'the Strava revoke must run after the Vault cleanup (it is irreversible)',
	);
	const helper = SRC.match(/async function deauthorizeOAuthProvider[\s\S]*?\n\}/);
	assert(helper, 'deauthorizeOAuthProvider must exist');
	assert(
		!helper![0].includes('get_integration_tokens'),
		'the revoke helper must not read Vault itself: by the time it runs the secrets are gone',
	);
});

Deno.test('the Vault cleanup is the last step that can abort, so a retry can still revoke Strava', () => {
	const vault = HANDLER.indexOf('cleanupVaultSecrets(adminClient, user.id)');
	assert(vault !== -1, 'handler must call cleanupVaultSecrets');
	for (const step of [
		'deleteUserReports(adminClient, user.id)',
		'drainUserJobs(adminClient, user.id)',
		'drainUserRateLimits(adminClient, user.id)',
		'anonymiseAuthoredSegments(adminClient, user.id)',
		'await deletePrefix(',
	]) {
		const at = HANDLER.indexOf(step);
		assert(at !== -1, `handler must call ${step}`);
		assert(at < vault, `${step} can abort, and after the Vault cleanup a retry has no Strava token left to revoke`);
	}
});

Deno.test('push tokens that could not be read are recorded as failed, not skipped', () => {
	// supabase-js answers a failed read with `error`, it does not throw, so the
	// catch alone let an unread list pass for a runner with no phones.
	const at = SRC.indexOf(".from('device_tokens')\n      .select('token, platform')");
	assert(at !== -1, 'the push token read must exist');
	const statement = SRC.slice(SRC.lastIndexOf('const {', at), at);
	assert(/\berror\b/.test(statement), 'the push token read must take its error');
	const after = SRC.slice(at, SRC.indexOf('for (const row of', at));
	assert(/if \(error\) \{[\s\S]*?return 'failed';/.test(after), 'a failed read must return failed');
});

Deno.test('the rate-limit slot is spent with a ticket, fail-closed, and refunded on a 5xx', () => {
	// A plain checkRateLimit spend cannot be given back, so three transient
	// server-side failures locked the user out of erasure for an hour.
	assert(
		!/\bcheckRateLimit\s*\(/.test(SRC),
		'delete-account must spend through spendRateLimitSlot, not checkRateLimit',
	);
	const spend = SRC.indexOf('spendRateLimitSlot(');
	assert(spend !== -1, 'handler must call spendRateLimitSlot');
	const spendCall = SRC.slice(spend, SRC.indexOf(');', spend));
	assert(/failClosed:\s*true/.test(spendCall), 'the spend must stay fail-closed');
	assert(/\b3,\s*3600\b/.test(spendCall), 'the budget stays 3 per hour');
	// failClosed only shapes what the spend returns; the handler must return
	// that deny Response, in the very next statement, or nothing is throttled.
	const afterSpend = SRC.slice(SRC.indexOf(');', spend) + 2).trimStart();
	assert(
		afterSpend.startsWith('if (denied) return denied;'),
		'the spend\'s deny result must be returned right after the spend',
	);

	const erase = SRC.indexOf('res = await eraseAccount(');
	assert(erase !== -1 && spend < erase, 'the spend must precede the erasure');
	const refundOnStatus = SRC.indexOf('if (refundsDeleteAttempt(res.status))');
	assert(refundOnStatus > erase, 'the response status must decide the refund');
	const afterStatus = SRC.slice(refundOnStatus, refundOnStatus + 200);
	assert(
		afterStatus.includes('refundRateLimitSlot(userClient, user.id, DELETE_BUCKET, spendId'),
		'a 5xx must hand the ticket to refundRateLimitSlot',
	);
	const catchBlock = SRC.slice(erase, refundOnStatus);
	assert(
		/catch \(e\) \{\s*await refundRateLimitSlot\(userClient, user\.id, DELETE_BUCKET, spendId/.test(catchBlock),
		'a throw (which withSentry turns into a 500) must refund too',
	);
	assert(/throw e;/.test(catchBlock), 'the throw must still propagate after the refund');
});

Deno.test('the Strava revoke is gated on no other live link holding the athlete', () => {
	const gate = HANDLER.indexOf('stravaRevokeLookup(');
	const lookup = HANDLER.indexOf("lookupOAuthToken(adminClient, user.id, 'strava')");
	const holders = HANDLER.indexOf('ownStravaGrantRevocable(adminClient, user.id)');
	const del = HANDLER.indexOf('admin.deleteUser(');
	const revoke = HANDLER.indexOf('deauthorizeStrava(stravaToken)');
	assert(gate !== -1 && lookup > gate && holders > lookup, 'stravaToken must be the gated lookup');
	assert(holders < del, 'the holder check must read the integrations row before the cascade removes it');
	assert(holders < revoke, 'the holder check must precede the revoke');
});
