/// Strava webhook receiver.
///
/// Auth model:
///   - GET (subscription handshake): Strava sends the verify_token we
///     gave it during subscription creation. We compare against
///     STRAVA_VERIFY_TOKEN.
///   - POST (activity event): Strava does NOT sign payloads — their
///     security model is "the callback URL is secret." That is not
///     enough on its own (a leak of the function URL is permanent
///     and unrotatable), so we require a shared secret. It is accepted
///     two ways:
///       * `X-Webhook-Secret: <STRAVA_WEBHOOK_SECRET>` — preferred.
///       * `?secret=<STRAVA_WEBHOOK_SECRET>` in the URL Strava is
///         registered with. Strava preserves the configured URL's
///         query string on both GET and POST, so the same secret
///         guards both methods.
///     The query path exists because Strava's subscription API only
///     accepts a callback URL, so today it is the ONLY path Strava
///     itself can use — and a query-string secret is written verbatim
///     into Supabase's function request logs on every delivery, where
///     anyone with log read access recovers it. Retiring it needs a
///     Strava re-registration plus a rotation; that is a pre-deploy ops
///     item, tracked in docs/ops/deployment.md. Until it lands the
///     residual exposure stands (decisions §567). Both paths compare
///     in constant time, and the header WINS when present — a request
///     that supplies a wrong header does not get a second try at the
///     query param.
///
/// Without STRAVA_WEBHOOK_SECRET set, the function refuses all POSTs
/// (and all GETs that don't supply the secret) — the only correct
/// behaviour for a misconfigured webhook is to fail closed.
///
/// Replay protection: the URL secret authenticates the channel but a
/// captured POST is otherwise replayable forever. Each actionable
/// event is bound to a 7-day freshness window on `event_time` AND
/// deduped via `webhook_events` (provider='strava', event_id =
/// '<owner>:<object>:<aspect>:<event_time>'): a 23505 unique-violation
/// maps to a 200 ok-skipped. See migration 20260623_001.
///
/// Nothing is acknowledged that could still be lost: `./event.ts` queues
/// the event as a `strava_event` job before it reserves the dedupe row, and
/// takes the job back once the work is done here (decisions § 3171).
///
/// Activity ingestion is delegated to `../_shared/strava.ts` so the
/// webhook and the backfill EF (`strava-import`) write byte-identical
/// rows. A webhook firing while a backfill is mid-run is harmless —
/// the dedupe check on `metadata.strava_id` short-circuits.

import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import type { Database } from '../_shared/database.ts';
import { handleStravaActivityEvent, HANDOVER_DELAY_MS, queueStravaEvent } from './event.ts';
import { discardBody, readJsonWithLimit } from '../_shared/body_limit.ts';
import { checkRateLimit, ipBucketKey } from '../_shared/rate_limit.ts';
import { withSentry } from '../_shared/sentry.ts';
import * as Sentry from 'https://deno.land/x/sentry@8.40.0/index.mjs';
import { sanitizeErrorForCapture } from '../_shared/sentry_scrub.ts';
import {
	WEBHOOK_SECRET_HEADER,
	timingSafeEqual,
	validateFreshness,
} from '../_shared/webhook_security.ts';
import { secretKey } from '../_shared/api_keys.ts';
import {
	type StravaWebhookEvent,
	disconnectDeauthorizedAthlete,
	isAthleteDeauthorization,
} from '../_shared/strava_disconnect.ts';

/// The worker decodes these into int64, so anything else would be queued as
/// a payload it can never read.
const isStravaId = (v: unknown): v is number => Number.isSafeInteger(v) && (v as number) > 0;

Deno.serve(withSentry('strava-webhook', async (req: Request) => {
	// Body cap is enforced in the POST branch below via readJsonWithLimit
	// — closes the chunked-transfer-encoding bypass that the bare header
	// check left open. GET has no body.

	// Every exit before the body is read goes through here. Deno holds
	// the connection open for an unread request stream, so a caller that
	// POST-streams a chunked body into a branch we refuse keeps a slot
	// until the runtime timeout — a slow-loris against the function
	// host, on the one function an unauthenticated caller can reach by
	// URL alone. `wiring.test.ts` pins that no pre-body return bypasses
	// it.
	const refuseUnread = (res: Response): Response => {
		discardBody(req);
		return res;
	};

	const webhookSecret = Deno.env.get('STRAVA_WEBHOOK_SECRET');
	if (!webhookSecret) {
		return refuseUnread(Response.json({ error: 'webhook_not_configured' }, { status: 503 }));
	}
	// audit/strava May 2026 Low #2 — short secret refuses to operate.
	// Matches the Go variant's 32-char floor. Defends against a
	// misconfigured deploy (e.g. `STRAVA_WEBHOOK_SECRET=test`).
	if (webhookSecret.length < 32) {
		return refuseUnread(Response.json({ error: 'webhook_not_configured' }, { status: 503 }));
	}

	// IP-keyed rate limit BEFORE the secret check — closes the
	// brute-force surface from /audit/all edge-functions Medium. A
	// caller that has discovered the function URL (semi-public — it's
	// registered with Strava's API) could otherwise grind the secret
	// at network rate; `timingSafeEqual` closes the per-byte channel
	// but doesn't slow the offline guess rate. 60 hits/hour/IP is
	// generous for legitimate Strava traffic (a single subscription
	// emits maybe 1-10 events/hour for an active user) and brutal
	// for an attacker. Service-role client is required because
	// `ipBucketKey` returns a synthetic UUID that can't satisfy the
	// `auth.uid()` guard in `check_rate_limit`.
	const adminClient = createClient<Database>(
		Deno.env.get('SUPABASE_URL')!,
		secretKey(),
	);
	{
		const anonKey = await ipBucketKey(req);
		const denied = await checkRateLimit(
			adminClient,
			anonKey,
			'strava-webhook:anon',
			60,
			3600,
			{ failClosed: true },
		);
		if (denied) return refuseUnread(denied);
	}

	const url = new URL(req.url);
	// Header first, and NOT as a preference among equals: if a caller
	// supplies the header it is the value we judge, so a wrong header
	// can't fall through to a second attempt at the query param.
	const headerSecret = req.headers.get(WEBHOOK_SECRET_HEADER);
	const suppliedSecret = headerSecret ?? url.searchParams.get('secret');
	if (!suppliedSecret || !timingSafeEqual(suppliedSecret, webhookSecret)) {
		return refuseUnread(Response.json({ error: 'forbidden' }, { status: 403 }));
	}

	// GET: Strava webhook subscription handshake.
	if (req.method === 'GET') {
		const challenge = url.searchParams.get('hub.challenge');
		const verifyToken = url.searchParams.get('hub.verify_token') ?? '';
		const expectedToken = Deno.env.get('STRAVA_VERIFY_TOKEN') ?? '';

		// Timing-safe comparison: a plain `!==` would let an attacker who
		// has the URL secret probe the verify token byte-by-byte via
		// response-latency differences. The two secrets are independent;
		// hardening this one closes the side-channel.
		if (!expectedToken || !timingSafeEqual(verifyToken, expectedToken)) {
			return refuseUnread(Response.json({ error: 'forbidden' }, { status: 403 }));
		}

		return refuseUnread(Response.json({ 'hub.challenge': challenge }));
	}

	if (req.method !== 'POST') {
		return refuseUnread(Response.json({ error: 'method_not_allowed' }, { status: 405 }));
	}

	// POST: event from Strava. Payload shape:
	//   { object_type, object_id, aspect_type, owner_id, subscription_id,
	//     event_time, updates }
	// Three events are acted on: 'athlete' / 'update' with
	// `updates.authorized: "false"` (the athlete revoked our access),
	// 'activity' / 'create', and any 'activity' / 'update' for a run held
	// here. Deletes are ignored.
	const guarded = await readJsonWithLimit<StravaWebhookEvent>(req, 4096);
	if ('tooLarge' in guarded) return guarded.tooLarge;
	const event = guarded.body ?? {};

	if (isAthleteDeauthorization(event)) {
		// Strava API terms require acting on a deauthorization. Not deduped —
		// disconnecting is idempotent — but freshness-gated like an activity
		// event, so a captured POST cannot be replayed later to cut a user's
		// re-established connection.
		const athleteId = event.owner_id;
		if (
			!isStravaId(athleteId) ||
			!isStravaId(event.event_time) ||
			validateFreshness(event.event_time * 1000, Date.now()) !== 'ok'
		) {
			return new Response('OK');
		}
		const { failed } = await disconnectDeauthorizedAthlete(adminClient, athleteId);
		if (failed > 0) {
			Sentry.captureMessage('strava deauthorization not fully applied', {
				level: 'error',
				tags: { alert: 'strava_deauth_failure' },
				extra: { failed },
			});
			const jobId = await queueStravaEvent(adminClient, {
				object_type: 'athlete',
				object_id: athleteId,
				aspect_type: 'update',
				owner_id: athleteId,
				event_time: event.event_time,
				updates: { authorized: 'false' },
			}, HANDOVER_DELAY_MS);
			if (jobId === null) return Response.json({ error: 'queue_failed' }, { status: 500 });
		}
		return new Response('OK');
	}

	// Any update to an activity is read again: Strava sends `updates.private`
	// only for a move to or from Only You, so a move from Everyone to
	// Followers arrives looking like any other edit (decisions § 3130).
	const updated = event.object_type === 'activity' && event.aspect_type === 'update';
	if (event.object_type !== 'activity' || (event.aspect_type !== 'create' && !updated)) {
		// Strava expects a 200 within 2s for any POST; logging 'OK' for
		// non-actionable events keeps the subscription healthy without
		// implying we did work. Don't burn a webhook_events row for
		// noise we'll never act on.
		return new Response('OK');
	}

	const activityId = event.object_id;
	const ownerId = event.owner_id;
	const eventTime = event.event_time;
	if (!isStravaId(activityId) || !isStravaId(ownerId)) {
		return Response.json({ error: 'missing_object_id_or_owner_id' }, { status: 400 });
	}
	if (!isStravaId(eventTime)) {
		return Response.json({ error: 'missing_event_time' }, { status: 400 });
	}

	// Replay protection. Strava doesn't sign payloads — the URL secret
	// authenticates the *channel* but does nothing against a captured
	// POST being re-sent. Two gates, mirroring revenuecat-webhook:
	//   1. Freshness — reject events whose event_time is older than
	//      REPLAY_WINDOW_MS or further in the future than CLOCK_SKEW_MS.
	//      Catches captures sitting on a flash drive.
	//   2. Event-id dedupe — Strava doesn't send a server-side unique
	//      event id, so `./event.ts` synthesises one from
	//      owner+object+aspect+event_time.
	if (validateFreshness(eventTime * 1000, Date.now()) !== 'ok') {
		return Response.json({ error: 'event_outside_freshness_window' }, { status: 400 });
	}

	return await handleStravaActivityEvent(
		adminClient,
		{
			object_type: 'activity',
			object_id: activityId,
			aspect_type: updated ? 'update' : 'create',
			owner_id: ownerId,
			event_time: eventTime,
		},
		// The sanitizer keeps a PostgREST error's row-bearing details/hint out
		// of Sentry (audit-findings 2026-05-30 High).
		(err, alert) => Sentry.captureException(sanitizeErrorForCapture(err), { tags: { alert } }),
	);
}));

