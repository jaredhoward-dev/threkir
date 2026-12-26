/// Run with `cd apps/backend && deno test --allow-read supabase/functions/strava-webhook/wiring.test.ts`.
///
/// Source-grep guards in the `delete-account/wiring.test.ts` idiom. The
/// handler needs a live Supabase + a real Strava token to exercise, but
/// both properties below are positional and readable off the source.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { WEBHOOK_SECRET_HEADER } from '../_shared/webhook_security.ts';

const SRC = await Deno.readTextFile(new URL('./index.ts', import.meta.url));
const GATE = await Deno.readTextFile(new URL('./gate.ts', import.meta.url));
const EVENT = await Deno.readTextFile(new URL('./event.ts', import.meta.url));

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
	const header = GATE.indexOf(`req.headers.get(WEBHOOK_SECRET_HEADER)`);
	const query = GATE.indexOf(`searchParams.get('secret')`);
	assert(header !== -1, `handler must read the secret from ${WEBHOOK_SECRET_HEADER}`);
	assert(query !== -1, 'the ?secret= path must keep working until Strava is re-registered');
	assert(
		header < query,
		'the header must be consulted BEFORE the query param — and via `??`, so a caller ' +
			'that supplies a wrong header gets one judgement, not a second try at the query',
	);
	assert(
		GATE.includes('const suppliedSecret = headerSecret ?? '),
		'the two sources must collapse to ONE value before the compare, so both paths ' +
			'go through the same constant-time check',
	);
});

Deno.test('both secret paths are compared in constant time', () => {
	// One compare, on the merged value, using timingSafeEqual. A plain
	// `!==` on either path reopens the byte-by-byte latency channel that
	// the rate limit only slows down.
	assert(
		GATE.includes('timingSafeEqual(suppliedSecret, webhookSecret)'),
		'the merged secret must be compared with timingSafeEqual',
	);
	assert(
		!/suppliedSecret\s*[!=]==/.test(GATE),
		'the supplied secret must never be compared with === / !== — use timingSafeEqual',
	);
});

Deno.test('the secret gate runs before the body is read, and only a refusal is counted', () => {
	const gate = SRC.indexOf('await secretRefusal(req, webhookSecret, adminClient)');
	assert(gate !== -1 && gate < SRC.indexOf("req.method === 'GET'"), 'the secret gate must come first');
	assert(!SRC.includes('checkRateLimit('), 'index.ts must not count a delivery that carries the secret');
	assert(SRC.includes('refuseUnread(await refuseUncredentialed(req, verifyToken, adminClient))'),
		'a wrong verify token is counted too');
});

Deno.test('an athlete deauthorization is acted on before the activity-only filter', () => {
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
	const returns = [...region.matchAll(/return\s+(?:await\s+)?([\w.]+(?:\s\w+)?)\(/g)].map((m) => m[1]);
	assertEquals(
		returns,
		['new Response', 'handleStravaDeauthorization'],
		'a stale event is dropped, and every other one goes to the handler event.test.ts covers',
	);
});

Deno.test('the user-initiated Disconnect goes through the shared teardown', async () => {
	const importSrc = await Deno.readTextFile(new URL('../strava-import/index.ts', import.meta.url));
	assert(
		importSrc.includes("disconnectStravaLocally(supabase, userId, 'user_initiated', stravaDeauthOutcome)"),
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
	const body = EVENT.slice(EVENT.indexOf('async function processEvent('));
	const lookup = body.indexOf('resolveStravaAthleteOwner(supabase, String(event.owner_id))');
	assert(lookup !== -1, 'the owner lookup must go through resolveStravaAthleteOwner');
	assert(lookup < body.indexOf('await ingestActivity('), 'the owner is resolved before the ingest');
	assert(!body.includes('.single()'), 'no lookup in the webhook may error on two rows');
});

Deno.test('any activity update is acted on, whatever keys it carries, and only by the shared path', () => {
	// Strava sends `updates.private` only for a move to or from Only You
	// (decisions § 3130).
	assert(/const updated = event\.object_type === 'activity' && event\.aspect_type === 'update';/.test(SRC));
	assert(!SRC.includes('updates?.private') && !EVENT.includes('updates?.private'));
	assert(SRC.includes('return await handleStravaActivityEvent('));
	assert(!SRC.includes(".from('webhook_events')"), 'the dedupe row is reserved in event.ts, after the job');
});

Deno.test('a webhook import takes the runner\'s default audience, capped by Strava', () => {
	assert(/const audience = await resolveImportAudience\(supabase, userId\);/.test(EVENT));
	assert(/activity,\s*audience\.isPublic,\s*audience\.followersOnly,\s*\);/.test(EVENT));
});

Deno.test('the refresh and the read go through fetchStravaActivityWithGrant', () => {
	// It has a read refused after a refresh that failed for now retried.
	assert(EVENT.includes('stravaGrantFromRead(tokenRows, tokenErr)'));
	assert(!EVENT.includes('refreshStravaToken(') && !EVENT.includes('fetchStravaActivity('));
});
