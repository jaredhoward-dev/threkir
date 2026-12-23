/// Run with `cd apps/backend && deno test --allow-read supabase/functions/strava-webhook/wiring.test.ts`.
///
/// Source-grep guards in the `delete-account/wiring.test.ts` idiom. The
/// handler needs a live Supabase + a real Strava token to exercise, but
/// both properties below are positional and readable off the source.

import { assert } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { WEBHOOK_SECRET_HEADER } from '../_shared/webhook_security.ts';

const SRC = await Deno.readTextFile(new URL('./index.ts', import.meta.url));

/// The region before the request body is consumed. Everything that
/// returns from here has to cancel the body on the way out.
function preBodyRegion(): string {
	const helperStart = SRC.indexOf('const refuseUnread =');
	assert(helperStart !== -1, 'the refuseUnread helper is gone — has the drain been removed?');
	const helperEnd = SRC.indexOf('};', helperStart) + 2;
	const bodyRead = SRC.indexOf('readJsonWithLimit<');
	assert(bodyRead !== -1, 'could not find the readJsonWithLimit call — has the POST branch moved?');
	assert(helperEnd < bodyRead, 'the refuseUnread helper must be declared before the body read');
	return SRC.slice(helperEnd, bodyRead);
}

Deno.test('every pre-body exit cancels the request body', () => {
	// Deno keeps the connection open for an unread request stream. A
	// caller that POST-streams a chunked body into one of the refusal
	// branches (503 unconfigured, 429 throttled, 403 wrong secret, 405
	// wrong method) held a slot until the runtime timeout — a slow-loris
	// against the one function reachable by URL alone, with no JWT.
	//
	// The fix is structural: every exit before `readJsonWithLimit` goes
	// through `refuseUnread`, which drains first. This guard is what
	// makes that structural rather than a convention — a new early
	// return that forgets it fails here.
	const region = preBodyRegion();
	const returns = [...region.matchAll(/return\s+/g)];
	assert(
		returns.length >= 6,
		`expected at least 6 pre-body returns (503 x2, 429, 403 x2, 405), found ${returns.length}. ` +
			'Has a refusal branch been dropped?',
	);
	const bare: string[] = [];
	for (const m of returns) {
		const at = m.index! + m[0].length;
		if (!region.slice(at).startsWith('refuseUnread(')) {
			bare.push(region.slice(Math.max(0, m.index! - 60), at + 60).trim());
		}
	}
	assert(
		bare.length === 0,
		'every return before the body is read must go through refuseUnread(...) so the ' +
			`request body is cancelled.\nBare returns:\n${bare.join('\n---\n')}`,
	);
});

Deno.test('the shared secret is accepted from a header, preferred over the query string', () => {
	// A `?secret=` in the callback URL is written verbatim into
	// Supabase's function request logs on every delivery, so anyone with
	// log read access recovers it and can forge activity ingests. Strava
	// only lets you register a URL, so the query path has to keep
	// working until the registration is changed and the secret rotated
	// (a pre-deploy ops item) — but the header path exists now, and any
	// non-Strava caller of this endpoint should use it.
	const header = SRC.indexOf(`req.headers.get(WEBHOOK_SECRET_HEADER)`);
	const query = SRC.indexOf(`url.searchParams.get('secret')`);
	assert(header !== -1, `handler must read the secret from ${WEBHOOK_SECRET_HEADER}`);
	assert(query !== -1, 'the ?secret= path must keep working until Strava is re-registered');
	assert(
		header < query,
		'the header must be consulted BEFORE the query param — and via `??`, so a caller ' +
			'that supplies a wrong header gets one judgement, not a second try at the query',
	);
	assert(
		SRC.includes('const suppliedSecret = headerSecret ?? '),
		'the two sources must collapse to ONE value before the compare, so both paths ' +
			'go through the same constant-time check',
	);
});

Deno.test('both secret paths are compared in constant time', () => {
	// One compare, on the merged value, using timingSafeEqual. A plain
	// `!==` on either path reopens the byte-by-byte latency channel that
	// the rate limit only slows down.
	assert(
		SRC.includes('timingSafeEqual(suppliedSecret, webhookSecret)'),
		'the merged secret must be compared with timingSafeEqual',
	);
	assert(
		!/suppliedSecret\s*[!=]==/.test(SRC),
		'the supplied secret must never be compared with === / !== — use timingSafeEqual',
	);
});

Deno.test('an athlete deauthorization is acted on before the activity-only filter, and always 200s', () => {
	// Strava API terms require acting on `athlete` / `update` with
	// `updates.authorized: "false"`. The activity filter returns 'OK' for
	// every non-activity event, so the deauthorization branch has to sit
	// between the body read and that filter or it is silently dropped.
	const bodyRead = SRC.indexOf('readJsonWithLimit<');
	const branch = SRC.indexOf('if (isAthleteDeauthorization(event))');
	const filter = SRC.indexOf("event.object_type !== 'activity'");
	assert(branch !== -1, 'the deauthorization branch is gone');
	assert(bodyRead < branch && branch < filter, 'the deauthorization branch must precede the activity filter');
	const region = SRC.slice(branch, filter);
	assert(region.includes('disconnectDeauthorizedAthlete('), 'the branch must disconnect the athlete');
	const returns = [...region.matchAll(/return\s+([^;]+);/g)].map((m) => m[1].trim());
	assert(returns.length >= 2, 'expected the stale-event and the acted-on returns');
	for (const r of returns) {
		assert(r === "new Response('OK')", `every deauthorization exit must 200, found: ${r}`);
	}
});

Deno.test('the user-initiated Disconnect and the deauthorization share one teardown', async () => {
	const importSrc = await Deno.readTextFile(new URL('../strava-import/index.ts', import.meta.url));
	assert(
		importSrc.includes("disconnectStravaLocally(supabase, userId, 'user_initiated')"),
		'strava-import Disconnect must go through disconnectStravaLocally',
	);
	assert(
		!importSrc.includes("'delete_user_provider_secrets'"),
		'strava-import must not hand-roll the vault teardown beside the shared helper',
	);
});

Deno.test('the event owner is resolved for zero, one or many live links, never with .single()', () => {
	// Two accounts linked to one athlete made `.single()` error, and every
	// activity event for that athlete was dropped for both (decisions § 2622).
	const lookup = SRC.indexOf('resolveStravaAthleteOwner(supabase, String(ownerId))');
	assert(lookup !== -1, 'the owner lookup must go through resolveStravaAthleteOwner');
	const ingest = SRC.indexOf('await ingestActivity(');
	assert(ingest !== -1 && lookup < ingest, 'the owner is resolved before the ingest');
	assert(!SRC.includes('.single()'), 'no lookup in the webhook may error on two rows');
	const region = SRC.slice(lookup, SRC.indexOf('isAlreadyImported(', lookup));
	for (const status of ["'lookup_failed'", "'none'", "'many'"]) {
		assert(region.includes(`owner.status === ${status}`), `the ${status} case must be handled`);
	}
	const failed = region.slice(region.indexOf("'lookup_failed'"), region.indexOf("'none'"));
	assert(failed.includes(".from('webhook_events')") && failed.includes('.delete()'),
		'a failed lookup must roll back the dedupe row so the retry is not skipped');
	assert(failed.includes('status: 500'), 'a failed lookup asks Strava to retry');
});

Deno.test('any activity update re-reads the activity, and a failure asks Strava to retry', () => {
	// Strava sends `updates.private` only for a move to or from Only You, so
	// the branch must not depend on which keys `updates` carries (decisions
	// § 3130), and it must not fall through into an import.
	assert(/const updated = event\.object_type === 'activity' && event\.aspect_type === 'update';/.test(SRC));
	assert(!SRC.includes('updates?.private'), 'the update branch must not be gated on updates.private');
	const start = SRC.indexOf('if (updated) {');
	const ingest = SRC.indexOf('await ingestActivity(');
	assert(start !== -1 && start < ingest, 'the update branch must come before the import');
	const region = SRC.slice(start, SRC.indexOf('isAlreadyImported(', start));
	assert(region.includes('narrowRunOnStravaUpdate(supabase, userId, activityId, fetchActivity)'));
	assert(region.includes("if (outcome !== 'retry') return new Response('OK');"));
	assert(region.trimEnd().includes("return await askStravaAgain('privacy_update_failed');"),
		'an unread activity or a failed narrowing leaves the run too open, so the event must come again');
	const again = SRC.slice(SRC.indexOf('const askStravaAgain ='), start);
	assert(again.includes(".from('webhook_events')") && again.includes('.delete()') && again.includes('status: 500'),
		'the retry must roll back the dedupe row, or the redelivery is skipped as a duplicate');
});

Deno.test('a webhook import takes the runner\'s default audience, capped by Strava', () => {
	assert(/const audience = await resolveImportAudience\(supabase, userId\);/.test(SRC));
	assert(/activity,\s*audience\.isPublic,\s*audience\.followersOnly,\s*\);/.test(SRC));
});

Deno.test('a failed token read asks Strava to retry on both paths, and is never read as no grant', () => {
	const fetcher = SRC.slice(SRC.indexOf('const fetchActivity = async'), SRC.indexOf('if (updated) {'));
	assert(fetcher.includes('stravaGrantFromRead(tokenRows, tokenErr)'),
		'the token read must go through stravaGrantFromRead, which throws on a read error');
	assert(!/tokenErr\s*\|\|/.test(fetcher), 'a read error must not share a branch with a missing token');
	assert(fetcher.includes('fetchStravaActivityWithGrant(supabase, userId, tokenRow, activityId)') &&
		!SRC.includes('refreshStravaToken(') && !SRC.includes('fetchStravaActivity('),
		'the refresh and the read go through fetchStravaActivityWithGrant, which retries a read refused after a refresh that failed for now');
	assert(/fetchResult\.status === 'rate_limited'\) \{[^}]*askStravaAgain\('upstream_rate_limited'\)/.test(SRC),
		'a new activity that could not be read for now must be asked for again');
	const update = SRC.slice(SRC.indexOf('if (updated) {'), SRC.indexOf('isAlreadyImported('));
	assert(/try \{\s*const outcome = await narrowRunOnStravaUpdate\(/.test(update),
		'the update path must catch the throw so it reaches askStravaAgain');
	const create = SRC.slice(SRC.indexOf('isAlreadyImported('), SRC.indexOf('fetchResult === null'));
	assert(/try \{\s*fetchResult = await fetchActivity\(\);\s*\} catch/.test(create) &&
		create.includes("return await askStravaAgain('token_read_failed');"),
		'the create path must roll back the dedupe row and answer 500, or the redelivery is skipped as a duplicate');
});
