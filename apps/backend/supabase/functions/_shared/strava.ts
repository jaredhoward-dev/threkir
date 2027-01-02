// Shared Strava import logic — used by both `strava-import` (the
// OAuth-driven backfill EF) and `strava-webhook` (the per-activity
// push handler). Keeping these in one module ensures the two EFs
// agree byte-for-byte on the run-row shape, dedupe key, and metadata
// keys we write — which matters because dashboard queries read across
// both writers.
//
// Anything that touches `runs.metadata` keys here must be mirrored
// in `docs/backend/metadata.md` (the single source of truth for which keys
// readers can rely on).

import type { DbClient, Json, TablesUpdate } from './database.ts';
import { type GpsEvent, smoothDistance } from './gps_distance.ts';
import { type ImportAudience, OWNER_ONLY } from './privacy_default.ts';
import { classifyStravaActivity, stravaActivityIndoor } from './strava_activity_kind.ts';
import { stravaClient } from './strava_client.ts';
import { readStravaRefreshRefusal } from './strava_refresh_refusal.ts';
import { KEYSET_WALK_PAGE_SIZE, type KeysetKey, walkKeyset } from './keyset_page.ts';

export type StravaTokens = {
	access_token: string;
	refresh_token: string;
	expires_at: number;
	athlete: { id: number };
	// Comma-separated list of scopes Strava actually granted. Differs
	// from the scope the client claimed when calling /oauth/authorize
	// — Strava's consent screen lets users untick individual scopes.
	// Only this value is authoritative; never trust the body-claimed
	// scope for the activity:read_all gate.
	scope?: string;
};

export type StravaActivity = {
	id: number;
	name: string;
	distance: number; // m
	moving_time: number; // s
	elapsed_time: number; // s
	total_elevation_gain: number; // m
	start_date: string; // ISO
	type: string; // "Run", "Walk", "Hike", "Ride", etc.
	sport_type?: string;
	average_heartrate?: number;
	has_heartrate?: boolean;
	// How Strava says the activity was made (issue #1455): typed in by hand,
	// on an indoor trainer or treadmill, or flagged by other athletes or
	// Strava. Read by `stravaImportProvenance`.
	manual?: boolean;
	trainer?: boolean;
	flagged?: boolean;
	// Who can see it on Strava (issue #1638). Read by `audienceWithinStrava`.
	private?: boolean;
	visibility?: string;
	// Strava's id for the shoe ('g…') or bike ('b…') it was recorded with.
	gear_id?: string | null;
};

/// The `runs.metadata.import_provenance` values (docs/backend/metadata.md).
/// Boards count a run only with no value or `recorded`
/// (`private.run_counts_on_boards`, decisions § 2623).
export type ImportProvenance = 'recorded' | 'manual' | 'trainer' | 'flagged';

/// Strava's `flagged` / `manual` / `trainer` booleans as one provenance
/// value. Precedence flagged > manual > trainer: each keeps the run off the
/// boards, and the strongest statement is the one worth keeping. All three
/// false is `recorded`; none present (an older or partial payload) is null,
/// so no key is written and the run keeps counting as an unknown import.
/// Mirrored by the Go worker's `StravaImportProvenance`.
export function stravaImportProvenance(
	act: Pick<StravaActivity, 'manual' | 'trainer' | 'flagged'>,
): ImportProvenance | null {
	if (act.flagged === true) return 'flagged';
	if (act.manual === true) return 'manual';
	if (act.trainer === true) return 'trainer';
	if (act.flagged === false || act.manual === false || act.trainer === false) return 'recorded';
	return null;
}

/// The audience an imported run may have, given who can see the activity on
/// Strava: never more people than there. `only_me` (or the older `private`
/// flag) is owner-only whatever the runner's default here, and
/// `followers_only` is at most followers-only. `private: false` alone cannot
/// tell "everyone" from "followers", so without `visibility` it stops at
/// followers; a payload with neither field, or a value Strava added since, is
/// owner-only. Mirrored by the Go worker's `AudienceWithinStrava`.
export function audienceWithinStrava(
	wanted: ImportAudience,
	act: Pick<StravaActivity, 'private' | 'visibility'>,
): ImportAudience {
	const followersAtMost: ImportAudience = {
		isPublic: false,
		followersOnly: wanted.isPublic || wanted.followersOnly,
	};
	if (act.private === true) return OWNER_ONLY;
	if (act.visibility === 'everyone') return wanted;
	if (act.visibility === 'followers_only') return followersAtMost;
	if (act.visibility == null && act.private === false) return followersAtMost;
	return OWNER_ONLY;
}

const audienceRank = (a: ImportAudience): number => (a.isPublic ? 2 : a.followersOnly ? 1 : 0);

/// Whether a stored run is open to more people here than Strava now allows.
export function runExceedsStravaAudience(
	run: { is_public: boolean | null; followers_only: boolean | null },
	act: Pick<StravaActivity, 'private' | 'visibility'>,
): boolean {
	const here = { isPublic: run.is_public === true, followersOnly: run.followers_only === true };
	return audienceRank(audienceWithinStrava(here, act)) < audienceRank(here);
}

/// The `runs.metadata.strava_audience` values (docs/backend/metadata.md): who
/// could see the activity on Strava when it was last read.
export type StravaAudience = 'everyone' | 'followers' | 'only_me';

const STRAVA_AUDIENCE_RANK: Record<StravaAudience, number> = { only_me: 0, followers: 1, everyone: 2 };

/// Who can see the activity on Strava, with the fail-closed reading
/// `audienceWithinStrava` uses. Mirrored by the Go worker's `StravaAudienceOf`.
export function stravaAudience(act: Pick<StravaActivity, 'private' | 'visibility'>): StravaAudience {
	if (act.private === true) return 'only_me';
	if (act.visibility === 'everyone') return 'everyone';
	if (act.visibility === 'followers_only') return 'followers';
	if (act.visibility == null && act.private === false) return 'followers';
	return 'only_me';
}

export function storedStravaAudience(metadata: Json | null | undefined): StravaAudience | null {
	if (metadata === null || typeof metadata !== 'object' || Array.isArray(metadata)) return null;
	const v = metadata.strava_audience;
	return v === 'everyone' || v === 'followers' || v === 'only_me' ? v : null;
}

/// What an activity update does to the run here, and the Strava audience to
/// remember. The run is capped only when Strava's audience is narrower than
/// the one last seen, so a run the runner published here on purpose is not
/// taken back by a title edit on Strava. With nothing recorded (a run from
/// before the key, or since an update that was not read) it is capped to
/// Strava's audience outright. `private: false` without `visibility` cannot
/// tell Everyone from Followers, so against a recorded audience it is not a
/// narrowing. Never widens. Mirrored by the Go worker's
/// `AudienceAfterStravaUpdate`.
export function audienceAfterStravaUpdate(
	here: ImportAudience,
	lastSeen: StravaAudience | null,
	act: Pick<StravaActivity, 'private' | 'visibility'>,
): { audience: ImportAudience; seen: StravaAudience } {
	const now = stravaAudience(act);
	if (lastSeen === null) return { audience: audienceWithinStrava(here, act), seen: now };
	if (act.visibility == null && act.private === false) {
		return { audience: here, seen: lastSeen === 'only_me' ? 'followers' : lastSeen };
	}
	if (STRAVA_AUDIENCE_RANK[now] < STRAVA_AUDIENCE_RANK[lastSeen]) {
		return { audience: audienceWithinStrava(here, act), seen: now };
	}
	return { audience: here, seen: now };
}

type HeldStravaRun = {
	id: string;
	is_public: boolean | null;
	followers_only: boolean;
	updated_at: string | null;
	metadata: Json | null;
	/// In Recently deleted, where a restore would bring its audience back.
	trashed?: true;
};

async function readTrashedStravaRun(supabase: DbClient, userId: string, activityId: number): Promise<HeldStravaRun | null> {
	const { data, error } = await supabase
		.from('deleted_items')
		.select(
			'id:item_id, is_public:content->runs->0->is_public, followers_only:content->runs->0->followers_only, strava_audience:content->runs->0->metadata->strava_audience',
		)
		.eq('user_id', userId)
		.eq('item_kind', 'run')
		.eq('links->>external_id', `strava:${activityId}`)
		.limit(1)
		.maybeSingle();
	if (error) throw error;
	if (!data) return null;
	const { id, is_public, followers_only, strava_audience } = data as unknown as {
		id: string;
		is_public: boolean | null;
		followers_only: boolean | null;
		strava_audience: Json;
	};
	return {
		id,
		is_public,
		followers_only: followers_only === true,
		updated_at: null,
		metadata: strava_audience === null ? {} : { strava_audience },
		trashed: true,
	};
}

async function readStravaRun(supabase: DbClient, userId: string, activityId: number): Promise<HeldStravaRun | null> {
	const { data, error } = await supabase
		.from('runs')
		.select('id, is_public, followers_only, updated_at, metadata')
		.eq('user_id', userId)
		.eq('source', 'strava')
		.or(stravaRunFilter(activityId))
		.limit(1)
		.maybeSingle();
	if (error) throw error;
	return data;
}

async function narrowTrashedRun(
	supabase: DbClient,
	userId: string,
	read: HeldStravaRun,
	patch: { is_public?: boolean; followers_only?: boolean; metadata: Json },
): Promise<boolean> {
	const { data, error } = await supabase.rpc('narrow_trashed_strava_run', {
		p_user_id: userId,
		p_run_id: read.id,
		p_is_public: patch.is_public ?? read.is_public === true,
		p_followers_only: patch.followers_only ?? read.followers_only,
		p_strava_audience: storedStravaAudience(patch.metadata) as string,
	});
	if (error) throw error;
	return data === true;
}

/// Write `patch` only onto the row as it was read, and say whether it was
/// still that row. `updated_at` is stamped by a trigger on every write
/// (migration 20270918000005), so an audience the runner set after the read is
/// never overwritten by one computed from before it, and the whole-bag
/// `metadata` write cannot drop a key written in between.
async function writeRunAsRead(
	supabase: DbClient,
	read: HeldStravaRun,
	patch: { is_public?: boolean; followers_only?: boolean; metadata: Json },
): Promise<boolean> {
	const write = supabase
		.from('runs')
		.update(patch)
		.eq('id', read.id)
		.eq('followers_only', read.followers_only === true);
	const asPublic = read.is_public === true ? write.is('is_public', true) : write.not('is_public', 'is', true);
	const asRead = read.updated_at === null ? asPublic.is('updated_at', null) : asPublic.eq('updated_at', read.updated_at);
	const { data, error } = await asRead.select('id');
	if (error) throw error;
	return data !== null && data.length > 0;
}

function metadataWith(metadata: Json | null, seen: StravaAudience | null): { [key: string]: Json | undefined } {
	const bag = metadata !== null && typeof metadata === 'object' && !Array.isArray(metadata) ? { ...metadata } : {};
	if (seen === null) delete bag.strava_audience;
	else bag.strava_audience = seen;
	return bag;
}

const NARROW_ATTEMPTS = 3;

/// What an activity update from Strava did to the run held for it.
/// `retry` means the activity could not be read for now, so the run may still
/// be open to more people than on Strava and the event has to come again.
/// `unreadable` is a refusal a retry cannot change (the activity is gone, or
/// the grant is dead): the run stays as it is and the event is acknowledged.
export type StravaUpdateOutcome =
	| 'nothing_to_narrow'
	| 'no_grant'
	| 'unchanged'
	| 'narrowed'
	| 'retry'
	| 'unreadable';

/// Act on any activity update from Strava, whatever `updates` carries: the
/// event says `private` only for a move to or from Only You, so a move from
/// Everyone to Followers can only be seen by reading the activity again
/// (decisions § 3130). A run nobody else can see here cannot be narrowed, so
/// it costs no Strava request; that update goes unread, so the audience
/// recorded for the run is dropped rather than trusted later. `fetchActivity`
/// answers null when there is no grant to read with. Every write lands only
/// on the row as it was read; a run that changed is read again. A run in
/// Recently deleted is narrowed there, for its restore.
export async function narrowRunOnStravaUpdate(
	supabase: DbClient,
	userId: string,
	activityId: number,
	fetchActivity: () => Promise<StravaFetchResult | null>,
): Promise<StravaUpdateOutcome> {
	let fetched: StravaFetchResult | undefined;
	for (let attempt = 0; attempt < NARROW_ATTEMPTS; attempt++) {
		const run = await readStravaRun(supabase, userId, activityId) ??
			await readTrashedStravaRun(supabase, userId, activityId);
		if (!run) return 'nothing_to_narrow';
		const write = (patch: Parameters<typeof writeRunAsRead>[2]) =>
			run.trashed ? narrowTrashedRun(supabase, userId, run, patch) : writeRunAsRead(supabase, run, patch);
		const visible = run.is_public === true || run.followers_only === true;
		if (visible && fetched === undefined) {
			const answer = await fetchActivity();
			if (answer === null) return 'no_grant';
			if (answer.status === 'rate_limited') return 'retry';
			fetched = answer;
		}
		const lastSeen = storedStravaAudience(run.metadata);
		if (!visible || fetched === undefined || fetched.status !== 'ok') {
			const outcome = visible ? 'unreadable' : 'nothing_to_narrow';
			if (lastSeen === null) return outcome;
			if (await write({ metadata: metadataWith(run.metadata, null) })) return outcome;
			continue;
		}
		const here = { isPublic: run.is_public === true, followersOnly: run.followers_only === true };
		const { audience, seen } = audienceAfterStravaUpdate(here, lastSeen, fetched.activity);
		const narrowed = audienceRank(audience) < audienceRank(here);
		if (!narrowed && seen === lastSeen) return 'unchanged';
		const metadata = metadataWith(run.metadata, seen);
		const patch = narrowed
			? { is_public: audience.isPublic, followers_only: audience.followersOnly, metadata }
			: { metadata };
		if (await write(patch)) return narrowed ? 'narrowed' : 'unchanged';
	}
	throw new Error('strava: run kept changing while its audience was narrowed');
}

/// Whether a sync's list entry may fill in the audience of a run held with
/// none recorded. Not when the entry does not say which audience it is
/// (`private: false` with no `visibility` reads as Followers, and recording
/// that for an Everyone activity would hide its next narrowing), and not when
/// the run is open to more people here than on Strava: that run stays
/// unrecorded, so its first update still caps it (decisions § 3130).
export function stravaAudienceRecordableAtSync(
	run: { is_public: boolean | null; followers_only: boolean | null },
	act: Pick<StravaActivity, 'private' | 'visibility'>,
): boolean {
	const stated = act.private === true || act.visibility === 'everyone' || act.visibility === 'followers_only';
	return stated && !runExceedsStravaAudience(run, act);
}

/// Record the Strava audience a sync saw for a run already held that has
/// none, so its first update event is judged against it and does not cap the
/// run outright (decisions § 3149). Never changes who can see the run and
/// never replaces a recorded audience. Answers whether it wrote.
export async function recordStravaAudienceAtSync(
	supabase: DbClient,
	userId: string,
	act: Pick<StravaActivity, 'id' | 'private' | 'visibility'>,
): Promise<boolean> {
	const run = await readStravaRun(supabase, userId, act.id);
	if (!run || storedStravaAudience(run.metadata) !== null) return false;
	if (!stravaAudienceRecordableAtSync(run, act)) return false;
	return writeRunAsRead(supabase, run, { metadata: metadataWith(run.metadata, stravaAudience(act)) });
}

/// The stored grant from a `get_integration_tokens` read, or null when there
/// is none. A read that failed says nothing about the grant, so it throws and
/// the caller has the event retried; read as "no grant" it dropped the event and
/// left the run open. The error is not attached: it can carry row
/// values.
export function stravaGrantFromRead<T extends { access_token?: string | null }>(
	rows: T[] | null | undefined,
	readError: unknown,
): T | null {
	if (readError) throw new Error('strava: token read failed');
	const row = rows?.[0];
	return row?.access_token ? row : null;
}

/// Reason a Strava refresh permanently failed: Strava refused the refresh
/// token itself, so the grant is dead and the integration should stop being
/// swept. The Go worker's sweep stamps the same reason.
export type StravaRefreshFailureReason = 'invalid_grant';

/// Refresh a Strava access token. Used ad-hoc (from `sync`), by the
/// `strava-webhook` handler, and proactively by the cron-driven
/// `refresh-tokens` EF. Returns the new access token on success, null on
/// failure (caller decides whether that's fatal — for `sync` it isn't,
/// the stale token may still work).
///
/// `onKeptRefusal` is invoked for any other refusal, so the sweep can back the
/// link off. Another refresh may have replaced `refreshToken` meanwhile, so a
/// callback that writes must check the link still holds it (decisions § 3366).
///
/// `onPermanentFailure` is invoked only when Strava's refusal names the
/// refresh token and the link still holds it after `rereadWaitsMs` (a dead
/// grant), so a caller can wire a side effect: the cron sweep stamps `disconnected_at` so the row isn't retried forever. A 4xx about
/// our own client id or secret, or one that names nothing, is logged and keeps
/// the link (decisions § 3357). A 5xx, a throttle (429) or a timeout
/// (408, 425) is transient and says nothing about the grant: no callback, the
/// caller retries next tick. Mirrors the Go worker's isRetryableUpstreamStatus.
/// No answer at all (the connection failed, or dropped before the tokens were
/// read) is the same: null, no callback, and nothing thrown, so every caller
/// reads it as failed for now.
///
/// So is a new pair that could not be stored: Strava has already replaced the
/// old refresh token, so the save is tried again after each of `saveWaitsMs`,
/// and one that never lands is never reported as a refresh.
export async function refreshStravaToken(
	supabase: DbClient,
	userId: string,
	refreshToken: string,
	onPermanentFailure?: (reason: StravaRefreshFailureReason) => Promise<void>,
	onKeptRefusal?: () => Promise<void>,
	rereadWaitsMs: readonly number[] = REFUSED_REREAD_WAITS_MS,
	saveWaitsMs: readonly number[] = SAVE_WAITS_MS,
): Promise<string | null> {
	const client = stravaClient();
	if (!client) {
		console.error('refreshStravaToken: STRAVA_CLIENT_ID or STRAVA_CLIENT_SECRET is not set; nothing was sent');
		return null;
	}
	// Only the error's name is logged: its message is not ours to vouch for.
	const noAnswer = (err: unknown): null => {
		console.warn('refreshStravaToken: no answer from Strava', {
			userId,
			error: err instanceof Error ? err.name : 'unknown',
		});
		return null;
	};
	let resp: Response;
	try {
		resp = await fetch('https://www.strava.com/oauth/token', {
			method: 'POST',
			headers: { 'Content-Type': 'application/json' },
			body: JSON.stringify({
				client_id: client.id,
				client_secret: client.secret,
				refresh_token: refreshToken,
				grant_type: 'refresh_token',
			}),
		});
	} catch (err) {
		return noAnswer(err);
	}
	if (!resp.ok) {
		const forNow = resp.status === 408 || resp.status === 425 || resp.status === 429;
		if (resp.status >= 400 && resp.status < 500 && !forNow) {
			const refusal = readStravaRefreshRefusal(resp.status, await resp.text().catch(() => ''));
			if (refusal.grantRefused) {
				const stored = await stravaPairStoredSince(supabase, userId, refreshToken, rereadWaitsMs);
				if (stored.kind === 'newer') return stored.accessToken;
				if (stored.kind === 'same') await onPermanentFailure?.('invalid_grant');
			} else {
				console.error(
					'refreshStravaToken: refused, but not for the refresh token; the link is kept. ' +
						'Check STRAVA_CLIENT_ID and STRAVA_CLIENT_SECRET',
					{ status: resp.status, names: refusal.names },
				);
				await onKeptRefusal?.();
			}
		}
		return null;
	}
	let tokens: StravaTokens;
	try {
		tokens = (await resp.json()) as StravaTokens;
	} catch (err) {
		return noAnswer(err);
	}
	// audit/strava May 2026 High #3 — CAS write so a concurrent
	// refresh (cron + on-demand + webhook race) doesn't overwrite
	// the winner's new vault row with a stale-old refresh token.
	// We pass the refresh token the caller read pre-Strava-call as
	// the "expected" value. If the row was rotated between read +
	// write, the RPC returns false and we silently treat that as
	// "another caller already won — the new token is in vault";
	// return the caller's freshly-fetched access token regardless
	// since Strava already issued it (the old one is invalidated
	// either way).
	const applied = await storeRefreshedPair(supabase, userId, refreshToken, tokens, saveWaitsMs);
	if (applied === null) return null;
	if (applied === false) {
		// Race lost — log so the metric counter can pick this up,
		// but the caller's fresh access token is still usable for the
		// remainder of this turn since Strava just issued it.
		console.warn('refreshStravaToken: CAS race lost — another caller already rotated', { userId });
	}
	return tokens.access_token;
}

/// How long the save of a new pair waits between tries: under four seconds in all.
const SAVE_WAITS_MS: readonly number[] = [250, 1000, 2500];

/// Store the pair Strava just issued in place of [expected]. False when the link
/// no longer holds [expected], which is also what a second try finds when the
/// first landed and only its answer was lost. Null when it could not be stored.
async function storeRefreshedPair(
	supabase: DbClient,
	userId: string,
	expected: string,
	tokens: StravaTokens,
	waitsMs: readonly number[],
): Promise<boolean | null> {
	for (let attempt = 0;; attempt++) {
		const { data, error } = await supabase.rpc('set_integration_tokens_cas', {
			p_user_id: userId,
			p_provider: 'strava',
			p_expected_refresh_token: expected,
			p_access_token: tokens.access_token,
			p_refresh_token: tokens.refresh_token,
			p_token_expiry: new Date(tokens.expires_at * 1000).toISOString(),
		});
		if (!error) return data !== false;
		const wait = waitsMs[attempt];
		if (wait === undefined) {
			console.error(
				'refreshStravaToken: the new pair was not stored, so this link may have to be connected again (code):',
				error.code ?? 'unknown',
				{ userId },
			);
			return null;
		}
		await new Promise((resolve) => setTimeout(resolve, wait));
	}
}

/// How long a refused refresh waits for the refresh that beat it to store its
/// pair: two seconds in all, spent only on a refusal that names the token.
const REFUSED_REREAD_WAITS_MS: readonly number[] = [500, 1500];

type StoredSince = { kind: 'newer'; accessToken: string } | { kind: 'same' } | { kind: 'unread' };

/// What the link holds once Strava has refused [refusedRefreshToken] by name.
/// Of two refreshes sending one token, Strava may refuse the second because the
/// first replaced it: the grant is alive and the newer pair is the one to use
/// (decisions § 3380). The refusal can arrive before that pair is stored, so a
/// link still holding the refused token is read again after each of [waitsMs].
/// One holding no token has been disconnected and is not waited on. `unread` says nothing about the grant, so the refusal
/// then counts as failed for now.
async function stravaPairStoredSince(
	supabase: DbClient,
	userId: string,
	refusedRefreshToken: string,
	waitsMs: readonly number[],
): Promise<StoredSince> {
	const { data, error } = await supabase.rpc('get_integration_tokens', {
		p_user_id: userId,
		p_provider: 'strava',
	});
	if (error) {
		console.warn('refreshStravaToken: stored tokens not read after a refusal (code):', error.code ?? 'unknown');
		return { kind: 'unread' };
	}
	const stored = data?.[0];
	if (!stored?.access_token || !stored.refresh_token) return { kind: 'same' };
	if (stored.refresh_token !== refusedRefreshToken) return { kind: 'newer', accessToken: stored.access_token };
	const [wait, ...rest] = waitsMs;
	if (wait === undefined) return { kind: 'same' };
	await new Promise((resolve) => setTimeout(resolve, wait));
	return stravaPairStoredSince(supabase, userId, refusedRefreshToken, rest);
}

/// Fetch a single Strava activity by ID. Used by the webhook EF to
/// hydrate the activity object after Strava notifies us about a new
/// upload — the webhook payload only carries the activity id, not the
/// detail.
///
/// Three-state return so callers can distinguish:
///   - { status: 'ok', activity } — successful fetch
///   - { status: 'rate_limited' } — Strava returned 429 or any 5xx; the
///     webhook leaves the event to the queued `strava_event` job
///     (decisions § 3171).
///   - { status: 'not_found' } — a refusal a retry cannot change (404,
///     auth fail, any other 4xx).
export type StravaFetchResult =
	| { status: 'ok'; activity: StravaActivity }
	| { status: 'rate_limited' }
	| { status: 'not_found' };

export async function fetchStravaActivity(
	accessToken: string,
	activityId: number,
): Promise<StravaFetchResult> {
	const resp = await fetch(`https://www.strava.com/api/v3/activities/${activityId}`, {
		headers: { Authorization: `Bearer ${accessToken}` },
	});
	if (resp.status === 429 || resp.status >= 500) {
		console.warn('strava activity fetch rate-limited / unavailable', {
			activityId,
			status: resp.status,
		});
		return { status: 'rate_limited' };
	}
	if (!resp.ok) return { status: 'not_found' };
	return { status: 'ok', activity: (await resp.json()) as StravaActivity };
}

/// Read an activity with a stored grant, refreshing the access token first
/// when it is within five minutes of expiry (a webhook can arrive hours after
/// the runner last opened the app). A refresh that failed for now (a throttle
/// or an outage at the token endpoint), or that was never asked for because this
/// deployment has no Strava credentials, leaves the old token in use, and a
/// refusal read with that token says nothing about the activity: it is
/// reported as `rate_limited`, so the event comes again instead of being
/// acknowledged with the run left open. Only a refusal read with a valid
/// token, or with a dead grant, is `not_found` (decisions § 3130).
export async function fetchStravaActivityWithGrant(
	supabase: DbClient,
	userId: string,
	grant: { access_token?: string | null; refresh_token?: string | null; token_expiry?: string | null },
	activityId: number,
	rereadWaitsMs?: readonly number[],
): Promise<{ accessToken: string; result: StravaFetchResult }> {
	let accessToken = grant.access_token ?? '';
	let refreshFailedForNow = false;
	if (grant.token_expiry && Date.now() + 300_000 > new Date(grant.token_expiry).getTime()) {
		let grantDead = false;
		const refreshed = await refreshStravaToken(supabase, userId, grant.refresh_token ?? '', () => {
			grantDead = true;
			return Promise.resolve();
		}, undefined, rereadWaitsMs);
		if (refreshed) accessToken = refreshed;
		else refreshFailedForNow = !grantDead;
	}
	const result = await fetchStravaActivity(accessToken, activityId);
	if (refreshFailedForNow && result.status === 'not_found') {
		return { accessToken, result: { status: 'rate_limited' } };
	}
	return { accessToken, result };
}

/// The runs a Strava activity arrived as: by `strava:<id>`, which every path
/// writes today and is all a phone archive import has, or by the metadata key,
/// which is all an older web import has.
const stravaRunFilter = (stravaId: number): string =>
	`external_id.eq.strava:${stravaId},metadata->>strava_id.eq.${stravaId}`;

/// Has this user already imported this Strava activity? Throws when the count
/// could not be read: "no" would import a run again that has only the older
/// key, which no unique index covers (decisions § 3179).
export async function isAlreadyImported(
	supabase: DbClient,
	userId: string,
	stravaId: number,
): Promise<boolean> {
	const { count, error } = await supabase
		.from('runs')
		.select('id', { count: 'exact', head: true })
		.eq('user_id', userId)
		.eq('source', 'strava')
		.or(stravaRunFilter(stravaId));
	if (error || count === null) {
		throw new Error(`strava dedupe read failed: ${error?.code ?? 'no count'}`);
	}
	return count > 0;
}

/// What Strava calls an activity: the newer `sport_type`, or the older `type`.
export function stravaSport(act: Pick<StravaActivity, 'sport_type' | 'type'>): string {
	return act.sport_type ?? act.type ?? '';
}

/// Whether a Strava sport becomes a run, walk or hike here. Everything else is
/// left out, by the classifier every import path shares. Callers filter on it;
/// `ingestActivity` asks again, so a ride can't reach weekly mileage as a run.
export function isStravaRunFamily(sport: string | null | undefined): boolean {
	return classifyStravaActivity(sport).activityType !== null;
}

/// A service-role client bound to the signed-in caller it writes for.
/// `strava-import` builds one from the id `auth.getUser()` returned for the
/// request's JWT, and every run written through it must belong to that id:
/// the client bypasses RLS, so this check is what stops a wrong `userId`
/// further down from writing into another runner's history.
export interface ServiceRunWriter {
	readonly client: DbClient;
	readonly callerId: string;
}

/// Throws unless `runUserId` is the caller the service-role writer was bound
/// to. Called before any read or write on the service-role path.
export function assertServiceWriteForCaller(runUserId: string, callerId: string): void {
	if (typeof callerId !== 'string' || callerId.length === 0 || runUserId !== callerId) {
		throw new Error("service-role run write refused: the run's user_id is not the signed-in caller");
	}
}

/// The database took the insert and kept no row: the runner has this run in
/// Recently deleted, or the activity is held (decisions § 3224); or the same
/// effort is already here as another run, or in Recently deleted as one. Not a
/// failure, so callers count it as already dealt with.
///
/// `deleted` when it is in Recently deleted, not here. An insert that returns no
/// row is that too: a held activity is known by its run id, which a new row
/// from Strava never has.
export class ActivityNotKept extends Error {
	constructor(message: string, readonly deleted: boolean) {
		super(message);
		this.name = 'ActivityNotKept';
	}
}

/// Each round of `insertUnlessHeld` takes a run that arrived since the last,
/// so more than a few means something is wrong. The worker's
/// `stravaInsertAttempts`.
const INSERT_ATTEMPTS = 5;

/// Save a Strava run unless the runner already holds the same effort, from
/// another provider or from Strava under another id. `insert_strava_run` checks
/// and inserts under the runner's lock, and refuses while a run it was not told
/// about starts near this one; those are compared here, by the rule for their
/// source, and it is asked again. So two uploads handled at the same moment, here or in the
/// worker, cannot both be saved (decisions § 3439). Throws `ActivityNotKept`
/// when the effort is held or the database keeps no row, and when it is one the
/// runner has in Recently deleted, which the same call names (decisions § 3484).
async function insertUnlessHeld(
	supabase: DbClient,
	row: { started_at: string; distance_m: number; duration_s: number; [column: string]: Json },
): Promise<string> {
	const effort: TimedEffort = {
		startedAtMs: Date.parse(row.started_at),
		distanceM: row.distance_m,
		durationS: row.duration_s || 0,
	};
	const seen: string[] = [];
	for (let attempt = 0; attempt < INSERT_ATTEMPTS; attempt++) {
		const { data, error } = await supabase.rpc('insert_strava_run', {
			p_run: row,
			p_tolerance_s: CROSS_PROVIDER_START_TOLERANCE_S,
			p_seen: [...seen],
			p_with_deleted: true,
		});
		if (error) throw error;
		if (!data || data.length === 0) throw new ActivityNotKept('the activity is in Recently deleted', true);
		if (data[0].inserted) return data[0].id;
		for (const near of data) {
			const held: TimedEffort = {
				startedAtMs: Date.parse(near.started_at),
				distanceM: Number(near.distance_m ?? 0),
				durationS: Number(near.duration_s ?? 0),
			};
			if (near.deleted && isDeletedRun(effort, held)) {
				throw new ActivityNotKept('the same effort is in Recently deleted', true);
			}
			const same = near.source === 'strava'
				? isOtherStravaUpload(effort, [held])
				: isStoredCopy(effort, [held]);
			if (same) throw new ActivityNotKept('the same effort is already here', false);
			seen.push(near.id);
		}
	}
	throw new Error('runs near the activity kept arriving');
}

/// What became of a run's track: stored; Strava has none; Strava throttled the
/// request; or anything else went wrong. The last two leave the run marked
/// `metadata.strava_track = 'owed'`, which a later sync reads and fills.
export type TrackOutcome = 'stored' | 'none' | 'rate_limited' | 'failed';

export interface IngestResult {
	runId: string;
	/// `owed` when the caller asked for no track request (`skipTrack`).
	track: TrackOutcome | 'owed';
}

/// Insert a Strava activity as a `runs` row and store its gzipped GPS track.
/// An effort the runner already holds throws `ActivityNotKept`. A track that cannot be fetched or stored
/// never fails the import: the run is marked as owed one.
///
/// Note: `runs` has no `title` column — it lives on
/// `metadata` per docs/backend/metadata.md (matches the apps/web/src/lib/data.ts
/// saveRun writer used by the Strava + Garmin ZIP importers).
export async function ingestActivity(
	supabase: DbClient,
	userId: string,
	accessToken: string,
	act: StravaActivity,
	// Honour the user's privacy_default for imported runs (persona #27).
	// The caller resolves the pref once (`_shared/privacy_default.ts`) and
	// passes both columns; they default to owner-only (fail-closed) so a
	// caller that doesn't pass them — e.g. the deprecated strava-webhook
	// rollback path — never widens anything.
	isPublic = false,
	followersOnly = false,
	// Set when `supabase` is a service-role writer acting for a signed-in
	// caller (`ServiceRunWriter.callerId`); the run must be theirs.
	serviceCallerId?: string,
	// Insert the run as owed its track without asking Strava for it: the
	// caller has been throttled or is out of time.
	skipTrack = false,
	onThrottled?: (resp: Response) => void,
): Promise<IngestResult> {
	if (serviceCallerId !== undefined) assertServiceWriteForCaller(userId, serviceCallerId);
	// Reject non-run-family payloads ahead of the insert. The webhook +
	// backfill paths pre-filter, but a future caller that doesn't (or
	// a Strava-side reclassification arriving mid-flight) must not
	// silently ship swim / ride / ski load into weekly mileage with
	// activity_type='run'. Persona-hunt finding Pro #3.
	const sport = stravaSport(act);
	const { activityType } = classifyStravaActivity(sport);
	if (activityType === null) {
		throw new Error(
			`ingestActivity rejected non-run-family sport: ${sport || '<empty>'} ` +
				`(activity ${act.id}). Callers must pre-filter to run / walk / hike.`,
		);
	}

	// Stringify the Strava id so `metadata.strava_id` is the same
	// type in JSON regardless of writer (EF / Go / mobile ZIP). PG's
	// `->>` coerces numbers to canonical strings on read, but
	// downstream pure-TS readers compare against typeof === 'string'.
	// /audit/strava L3.
	const stravaId = String(act.id);
	const metadata: Record<string, Json> = {
		strava_id: stravaId,
		imported_from: 'strava',
		imported_at: new Date().toISOString(),
		strava_activity_type: act.type,
	};
	const provenance = stravaImportProvenance(act);
	if (provenance !== null) metadata.import_provenance = provenance;
	if (stravaActivityIndoor({ sport, trainer: act.trainer })) metadata.indoor = true;
	// Heart rate is special-category data kept only with health-data consent
	// (decisions § 2514). The runs trigger strips it anyway; asking here also
	// keeps the per-point bpm out of the track blob, which the database cannot
	// see. Fail-closed: an unanswered question keeps no heart rate.
	let keepHeartRate = false;
	try {
		const { data: consented } = await supabase.rpc('health_data_consented', { p_user_id: userId });
		keepHeartRate = consented === true;
	} catch (e) {
		console.warn('ingestActivity: consent lookup failed; keeping no heart rate', e instanceof Error ? e.message : e);
	}
	if (keepHeartRate && act.average_heartrate) metadata.avg_bpm = Math.round(act.average_heartrate);
	if (act.name) metadata.title = act.name;
	if (act.total_elevation_gain != null) metadata.elevation_m = Math.round(act.total_elevation_gain);
	// Marked before Strava is asked, so a run whose import dies between the
	// two is still found by `strava_tracks_owed`.
	const trackExpected = act.distance >= 200 && act.manual !== true;
	if (trackExpected) metadata.strava_track = 'owed';
	metadata.strava_audience = stravaAudience(act);

	// The last word on visibility, whatever the caller resolved.
	const audience = audienceWithinStrava({ isPublic, followersOnly }, act);

	const runId = await insertUnlessHeld(supabase, {
		user_id: userId,
		started_at: act.start_date,
		distance_m: Math.round(act.distance),
		duration_s: storedStravaDurationS(act),
		source: 'strava',
		// activity_type is a real column now (F3 / 20261207_001), no
		// longer a metadata key. is_dnf defaults to false at the DB.
		activity_type: activityType,
		is_public: audience.isPublic,
		followers_only: !audience.isPublic && audience.followersOnly,
		// `external_id = 'strava:<id>'` is the cross-source dedupe key
		// — same shape mobile ZIP writes. A future unique constraint
		// on `(user_id, external_id) WHERE external_id IS NOT NULL`
		// would catch the OAuth-then-ZIP double-import path that
		// today only `metadata.strava_id` checks against. /audit/strava M3.
		external_id: `strava:${stravaId}`,
		// The promoted column the vert challenge aggregate SUMS — it sums
		// base columns, not the jsonb bag, so writing only
		// metadata.elevation_m left every vert board at 0 m. 20270302_001's
		// contract is "writers populate both"; this is the live OAuth ingest
		// (strava-import + strava-webhook), i.e. the largest population.
		...(act.total_elevation_gain != null
			? { elevation_gain_m: Math.round(act.total_elevation_gain) }
			: {}),
		metadata,
	});

	if (!trackExpected) return { runId, track: 'none' };
	if (skipTrack) return { runId, track: 'owed' };
	const track = await fetchAndStoreStravaTrack(supabase, accessToken, {
		runId,
		userId,
		stravaId,
		activityType,
		startIso: act.start_date,
		keepHeartRate,
		onThrottled,
	});
	return { runId, track };
}

export interface StravaTrackTarget {
	runId: string;
	userId: string;
	stravaId: string;
	activityType: string;
	startIso: string;
	keepHeartRate: boolean;
	/// Handed Strava's answer when it throttled the request.
	onThrottled?: (resp: Response) => void;
}

/// Ask Strava for an imported run's streams, store the track, and settle the
/// run: pointer, embedded bests and the `strava_track` mark in one statement
/// (`settle_strava_track`). Never throws.
export async function fetchAndStoreStravaTrack(
	supabase: DbClient,
	accessToken: string,
	target: StravaTrackTarget,
): Promise<TrackOutcome> {
	const { runId, userId, stravaId, activityType } = target;
	const settle = async (trackUrl: string | null, bests: Json = {}): Promise<void> => {
		const { error } = await supabase.rpc('settle_strava_track', {
			p_run_id: runId,
			// `supabase gen types` never marks an argument nullable (§ 1362).
			p_track_url: trackUrl as string,
			p_bests: bests,
		});
		if (error) throw error;
	};
	try {
		const resp = await fetch(
			`https://www.strava.com/api/v3/activities/${stravaId}/streams?keys=latlng,altitude,time,heartrate,distance&key_by_type=true`,
			{ headers: { Authorization: `Bearer ${accessToken}` } },
		);
		if (resp.status === 429 || resp.status === 503) {
			target.onThrottled?.(resp);
			return 'rate_limited';
		}
		if (resp.status === 404) {
			// An indoor or hand-typed activity: expected, and final.
			await settle(null);
			return 'none';
		}
		if (!resp.ok) {
			console.warn('strava ingest: streams refused', { runId, status: resp.status });
			return 'failed';
		}
		const streams = await resp.json();
		if (!target.keepHeartRate && streams && typeof streams === 'object') delete streams.heartrate;
		const { track, distance } = buildTrackAndDistanceFromStreams(streams, target.startIso);
		if (track.length < 2) {
			await settle(null);
			return 'none';
		}
		// Embedded best efforts: a fast 5k/10k inside a long run misses every
		// whole-run bracket, so without the promoted fastest_*_s columns
		// (20270325_001) it never reaches `personal_records`. Measured on
		// Strava's own `distance` stream when usable, the estimator otherwise.
		const bests = computeEmbeddedBests(track, activityType, distance);
		await settle(await uploadTrack(supabase, userId, runId, track), bests);
		return 'stored';
	} catch (err) {
		// Logged rather than swallowed: a revoked Storage grant or a changed
		// streams endpoint would otherwise lose every track in silence. Message
		// only: an error off PostgREST carries `details`/`hint` that can echo
		// row values into the shared log aggregator, and it is not an `Error`.
		console.error('strava ingest: track unavailable for activity', {
			activityId: Number(stravaId),
			runId,
			error: errorMessage(err),
		});
		return 'failed';
	}
}

type StreamTrackPoint = { lat: number; lng: number; ele?: number; ts?: string; bpm?: number; distM?: number };

export function buildTrackFromStreams(
	streams: Record<string, { data: unknown[] }>,
	startIso: string,
): StreamTrackPoint[] {
	return buildTrackAndDistanceFromStreams(streams, startIso).track;
}

/// The sanitised track plus Strava's `distance` stream sample for each point
/// that survived sanitising, so the two stay index-aligned. `distance` is null
/// when the response carried no `distance` stream or one of a different
/// length than `latlng`; a kept point whose sample is not a number gets NaN,
/// which `deviceCumulativeMetres` then rejects. When the stream passes that
/// check it is also on every track point as `distM`, rebased to 0 at the
/// first, so the split table measures on Strava's distance rather than the
/// hop-sum of the positions (docs/features/gps_distance.md § Splits and
/// moving time, #1387), as the FIT importers do. Lockstep with the Go
/// worker's `BuildTrackFromStreams`.
export function buildTrackAndDistanceFromStreams(
	streams: Record<string, { data: unknown[] }>,
	startIso: string,
): { track: StreamTrackPoint[]; distance: number[] | null } {
	const latlng = streams.latlng?.data as [number, number][] | undefined;
	if (!Array.isArray(latlng) || latlng.length === 0) return { track: [], distance: null };
	const altitude = streams.altitude?.data as number[] | undefined;
	const time = streams.time?.data as number[] | undefined;
	const hr = streams.heartrate?.data as number[] | undefined;
	const rawDistance = streams.distance?.data;
	const distanceIn = Array.isArray(rawDistance) && rawDistance.length === latlng.length
		? rawDistance
		: null;
	const distanceOut: number[] = [];
	const startMs = Date.parse(startIso);

	// audit/strava May 2026 High #4 — bounds-check every sample.
	// Keep in lockstep with apps/job_worker/internal/handler_strava
	// _event.go BuildTrackFromStreams: any drift between the EF and
	// Go path causes the same activity to render differently
	// depending on which transport ingested it.
	const out: StreamTrackPoint[] = [];
	let lastTs = -1;
	for (let i = 0; i < latlng.length; i++) {
		const pair = latlng[i];
		if (!Array.isArray(pair) || pair.length < 2) continue;
		const [lat, lng] = pair;
		if (!Number.isFinite(lat) || !Number.isFinite(lng)) continue;
		if (lat < -90 || lat > 90 || lng < -180 || lng > 180) continue;
		const point: StreamTrackPoint = { lat, lng };
		if (altitude?.[i] != null) {
			const ele = altitude[i];
			if (Number.isFinite(ele) && ele >= -500 && ele <= 9000) point.ele = ele;
		}
		if (time?.[i] != null && Number.isFinite(startMs)) {
			const sec = time[i];
			// A present-but-non-finite time entry (NaN / Infinity / a value
			// that coerces to NaN) would make `ts` NaN, slip past the
			// backward-time guard (`NaN < x` is false), then throw in
			// `new Date(NaN).toISOString()` — which ingestActivity's catch
			// swallows, silently dropping the ENTIRE track. Skip the timestamp
			// for that one sample (keep the point, untimed) instead, matching
			// the Go twin whose int64 unmarshal fails and retains the point.
			if (typeof sec === 'number' && Number.isFinite(sec)) {
				const ts = startMs + sec * 1000;
				// Reject a sample whose ms-since-epoch goes backwards
				// more than 1s from the prior accepted sample. Tolerate
				// 1s wobble for upstream clock jitter.
				if (lastTs >= 0 && ts < lastTs - 1000) continue;
				lastTs = ts;
				point.ts = new Date(ts).toISOString();
			}
		}
		if (hr?.[i] != null && hr[i] >= 30 && hr[i] <= 230) point.bpm = hr[i];
		out.push(point);
		if (distanceIn) {
			const d = distanceIn[i];
			distanceOut.push(typeof d === 'number' ? d : NaN);
		}
	}
	const distance = distanceIn ? distanceOut : null;
	const cum = deviceCumulativeMetres(distance, out.length);
	if (cum != null) for (let i = 0; i < out.length; i++) out[i].distM = cum[i];
	return { track: out, distance };
}

/// The one log-safe field of a thrown value. supabase-js rejects with a plain
/// `{ message, details, hint, code }` object rather than an `Error`, and only
/// `message` may reach the shared function-log aggregator — `details` and
/// `hint` can echo the offending row's values.
function errorMessage(err: unknown): string {
	if (err instanceof Error) return err.message;
	const m = (err as { message?: unknown } | null | undefined)?.message;
	return typeof m === 'string' && m.length > 0 ? m : 'unknown';
}

/// Store the gzipped track and answer the path `runs.track_url` takes.
export async function uploadTrack(
	supabase: DbClient,
	userId: string,
	runId: string,
	track: unknown[],
): Promise<string> {
	const path = `${userId}/${runId}.json.gz`;
	const json = new TextEncoder().encode(JSON.stringify(track));
	const gzipped = await gzipBytes(json);
	const { error: upErr } = await supabase.storage
		.from('runs')
		.upload(path, new Blob([gzipped], { type: 'application/gzip' }), {
			contentType: 'application/gzip',
			upsert: true,
		});
	if (upErr) throw upErr;
	return path;
}

const STRAVA_SHOE_ID = /^g\d+$/;

/// Links imported runs to their Strava shoe, asking Strava for each shoe's
/// name at most once per sync. Auxiliary: nothing here fails an import, and a
/// run left without its shoe is linked by a later sync.
export class StravaGearLinker {
	#unavailable = new Set<string>();
	constructor(
		private readonly supabase: DbClient,
		private readonly accessToken: string,
		private readonly onThrottled?: (resp: Response) => void,
	) {}

	/// Answers 'rate_limited' when Strava throttled the name lookup.
	async link(runId: string, gearId: string | null | undefined): Promise<'ok' | 'rate_limited'> {
		if (!gearId || !STRAVA_SHOE_ID.test(gearId) || this.#unavailable.has(gearId)) return 'ok';
		try {
			const { data: known, error } = await this.supabase.rpc('link_strava_gear', {
				p_run_id: runId,
				p_strava_gear_id: gearId,
			});
			if (error) throw error;
			if (known !== false) return 'ok';
			const resp = await fetch(`https://www.strava.com/api/v3/gear/${gearId}`, {
				headers: { Authorization: `Bearer ${this.accessToken}` },
			});
			if (resp.status === 429 || resp.status === 503) {
				this.#unavailable.add(gearId);
				this.onThrottled?.(resp);
				return 'rate_limited';
			}
			const gear = resp.ok ? await resp.json() : null;
			if (typeof gear?.name !== 'string' || gear.name.trim() === '') {
				this.#unavailable.add(gearId);
				return 'ok';
			}
			const { error: linkErr } = await this.supabase.rpc('link_strava_gear', {
				p_run_id: runId,
				p_strava_gear_id: gearId,
				p_name: gear.name,
				p_brand: typeof gear.brand_name === 'string' ? gear.brand_name : '',
				p_model: typeof gear.model_name === 'string' ? gear.model_name : '',
				p_retired: gear.retired === true,
			});
			if (linkErr) throw linkErr;
		} catch (err) {
			this.#unavailable.add(gearId);
			console.warn('strava ingest: shoe not linked', { runId, error: errorMessage(err) });
		}
		return 'ok';
	}
}

// ---------------------------------------------------------------------------
// Cross-provider near-duplicate detection.
//
// The per-provider dedupe keys (`metadata.strava_id`, `external_id`) only
// catch a re-import of the SAME provider. A single physical activity that
// reaches us under two providers — a Garmin watch that auto-uploads to
// Strava, then the same run imported from a Garmin bulk-export ZIP — lands
// as two rows with different provider ids, so neither key sees the other.
// Two recordings of one effort start within seconds, cover ~the same distance
// and are under way at the same moment; a short lap that starts after another
// ended is a second run. Keep this in lockstep with the web twin in
// `apps/web/src/lib/integrations/garmin_dedupe.ts`.
// ---------------------------------------------------------------------------

/// A run's identity for cross-provider matching: start instant (epoch ms)
/// and total distance (metres).
export interface RunIdentity {
	startedAtMs: number;
	distanceM: number;
}

/// Max start-time gap (seconds) for two rows to be the same effort. A few
/// minutes absorbs the offset between a watch's and a service's start stamp.
export const CROSS_PROVIDER_START_TOLERANCE_S = 180;
/// Max relative distance difference for two rows to be the same effort. GPS
/// / algorithm differences between providers move total distance a percent
/// or two; 5 % matches the same run across providers without merging two
/// different-length efforts.
export const CROSS_PROVIDER_DISTANCE_FRACTION = 0.05;

/// True when `candidate` is a near-duplicate of any row in `existing` —
/// start within the tolerance AND distance within the fraction. A run with no
/// distance is never one: the start alone does not say (decisions § 3433). Two
/// short laps can pass it: `isStoredCopy` is what decides against another source.
export function isCrossProviderDuplicate(
	candidate: RunIdentity,
	existing: readonly RunIdentity[],
): boolean {
	if (!Number.isFinite(candidate.startedAtMs)) return false;
	for (const row of existing) {
		if (!Number.isFinite(row.startedAtMs) || !Number.isFinite(row.distanceM)) continue;
		const dtS = Math.abs(candidate.startedAtMs - row.startedAtMs) / 1000;
		if (dtS > CROSS_PROVIDER_START_TOLERANCE_S) continue;
		const larger = Math.max(Math.abs(candidate.distanceM), Math.abs(row.distanceM));
		const diff = Math.abs(candidate.distanceM - row.distanceM);
		if (larger > 0 && diff <= larger * CROSS_PROVIDER_DISTANCE_FRACTION) return true;
	}
	return false;
}

/// The duration a Strava activity is stored with, which is what a later
/// upload of the same run is compared with.
export function storedStravaDurationS(act: Pick<StravaActivity, 'moving_time' | 'elapsed_time'>): number {
	return act.moving_time || act.elapsed_time;
}

/// A run's start, distance and the duration it is stored with (0 when it has
/// none).
export interface TimedEffort extends RunIdentity {
	durationS: number;
}

/// Whether `candidate` is one of `held`, runs from another source: the same
/// start and distance, and under way at the same moment, so a short lap is not
/// taken for the one before it. A run stored with no duration does not say when
/// it ended and is judged by the first two alone (decisions § 3448, § 3463). The
/// same answers as `isStoredCopy` on web and in `core_models` and the worker's
/// `IsStoredCopy`, pinned by `stored_copy_cases` in
/// `fixtures/strava_other_upload_cases.json`.
export function isStoredCopy(candidate: TimedEffort, held: readonly TimedEffort[]): boolean {
	return held.some((h) => {
		const [first, second] = candidate.startedAtMs < h.startedAtMs ? [candidate, h] : [h, candidate];
		return (
			(!first.durationS || second.startedAtMs < first.startedAtMs + first.durationS * 1000) &&
			isCrossProviderDuplicate(candidate, [h])
		);
	});
}

/// Whether `candidate` is `deleted`, a run in Recently deleted: both started in
/// the same second, which two runs cannot do, or it is an `isStoredCopy` of it.
/// The same answers as `isDeletedRun` on web, `isDeletedEffort` in
/// `core_models` and the worker's `IsDeletedRun`, pinned by `deleted_run_cases`
/// in `fixtures/strava_other_upload_cases.json` (decisions § 3469, § 3484).
export function isDeletedRun(candidate: TimedEffort, deleted: TimedEffort): boolean {
	return Math.abs(candidate.startedAtMs - deleted.startedAtMs) < 1000 || isStoredCopy(candidate, [deleted]);
}

/// Whether `candidate` is one of `held` uploaded to Strava a second time (a
/// watch and a phone): the same start and distance, and under way at the same
/// moment. Start and distance alone are not enough inside one account: each
/// repeat of a track session is its own activity, two 400 m repeats start
/// within the window and measure the same, and nobody is on two runs at once
/// (decisions § 3315). The same answers as the worker's `IsOtherStravaUpload`
/// and the archive importers, pinned by
/// `fixtures/strava_other_upload_cases.json`.
export function isOtherStravaUpload(candidate: TimedEffort, held: readonly TimedEffort[]): boolean {
	if (!Number.isFinite(candidate.startedAtMs) || candidate.distanceM <= 0) return false;
	return held.some((h) => {
		const [first, second] = candidate.startedAtMs < h.startedAtMs ? [candidate, h] : [h, candidate];
		return (
			second.startedAtMs < first.startedAtMs + first.durationS * 1000 &&
			isCrossProviderDuplicate(candidate, [h])
		);
	});
}

/// A raw `{ id, started_at, distance_m }` row as PostgREST returns it; `id`
/// and `started_at` are the walk's cursor.
export interface RawRunRow {
	id: string;
	started_at: string | null;
	distance_m: number | null;
}

/// The order the existing runs are walked in: newest first, `id` breaking a
/// `started_at` tie so the order is total. Both NOT NULL. The web twin's
/// `RUN_DEDUPE_ORDER`.
export const RUN_DEDUPE_ORDER: readonly KeysetKey[] = [
	{ column: 'started_at', ascending: false, nullsFirst: true },
	{ column: 'id', ascending: false, nullsFirst: true },
];

/// One keyset page of the existing runs: apply `after` (null on the first
/// page), sort by `RUN_DEDUPE_ORDER`, take `limit`.
export type DedupePage<R> = (
	after: string | null,
	limit: number,
) => PromiseLike<{ data: R[] | null; error: unknown }>;

/// Pull every existing run's start + distance identity across ALL sources.
/// PostgREST caps an unbounded SELECT at 1000 rows, so a pro with 1000+ runs
/// would otherwise compare against an arbitrary slice and re-import
/// duplicates anyway — the exact failure the cross-provider guard exists to
/// close. The read is walked by keyset cursor rather than OFFSET: a sync
/// changing the history mid-walk would shift an OFFSET page boundary and drop
/// an identity, and a dropped identity is a run imported twice (decisions
/// § 1936). A page error ends the walk with what it has rather than throwing.
/// Keep in lockstep with the web twin in
/// `apps/web/src/lib/integrations/garmin_dedupe.ts`.
export async function collectRunIdentities(
	fetchPage: DedupePage<RawRunRow>,
	pageSize: number = KEYSET_WALK_PAGE_SIZE,
): Promise<RunIdentity[]> {
	const walk = await walkKeyset(RUN_DEDUPE_ORDER, fetchPage, { pageSize });
	if (!walk.complete) console.warn('collectRunIdentities: the walk ended short', walk.error);
	const out: RunIdentity[] = [];
	for (const r of walk.rows) {
		const ms = Date.parse(r.started_at ?? '');
		if (!Number.isFinite(ms)) continue;
		out.push({ startedAtMs: ms, distanceM: Number(r.distance_m ?? 0) });
	}
	return out;
}

// ---------------------------------------------------------------------------
// Embedded best efforts.
//
// The whole-run distance of a long run misses every canonical PR bracket, so
// a sub-20 5k inside a 30 km long run never reaches `personal_records`. The
// refresher reads the promoted `runs.fastest_{5k,10k,half_marathon,marathon}_s`
// columns (20270325_001; metadata keys before that); the live recorder
// writes them (embedded_bests.dart) but no importer did. Keep the algorithm
// in lockstep with `fastestWindowOf` in
// `apps/mobile_android/lib/run_stats.dart` + `enrichMetadataWithEmbeddedBests`
// in `apps/mobile_android/lib/embedded_bests.dart` so an imported run's best
// matches what a live recording of the same effort would write. Windows are
// measured on the GPS distance estimator's cumulative, not the raw hop-sum.
// ---------------------------------------------------------------------------

/// The four promoted `runs` columns an embedded best effort can land in.
/// Typed as columns rather than as strings so a typo in the table below fails
/// to compile instead of writing a key PostgREST would reject at runtime.
export type EmbeddedBestColumn = Extract<
	keyof TablesUpdate<'runs'>,
	`fastest_${string}_s`
>;

/// Canonical distances (metres) → runs column. Matches the bracket
/// midpoints the SQL trigger searches (±2 % wide, so 5000 m exactly).
export const EMBEDDED_BEST_DISTANCES: ReadonlyArray<readonly [EmbeddedBestColumn, number]> = [
	['fastest_5k_s', 5000],
	['fastest_10k_s', 10000],
	['fastest_half_marathon_s', 21097.5],
	['fastest_marathon_s', 42195],
];

interface EmbeddedTrackPoint {
	lat: number;
	lng: number;
	ts?: string;
}

/// The third rail of `haversineMetres`, and the one that has to be a copy: a
/// Deno Edge Function cannot import from `apps/web/src/lib`, and this module
/// is what decides the `fastest_*_s` an IMPORTED run lands with while the two
/// clients decide it for a recorded one. Exported so the twin contract can be
/// pinned to the last bit rather than described. Expression for expression the
/// same as `geo/haversine.ts` and `run_stats.dart`, clamp included — this used
/// to take the unclamped `atan2` form, and on an evenly-spaced 5 km track the
/// two forms sum to 5000.000000000002 m and 4999.999999999998 m respectively, so
/// against a strict window comparison the importer found a 5 km best in a run
/// the phone found none in (§ 1525).
export function embeddedHaversineM(
	lat1: number,
	lng1: number,
	lat2: number,
	lng2: number,
): number {
	const r = 6371000;
	const dLat = ((lat2 - lat1) * Math.PI) / 180;
	const dLng = ((lng2 - lng1) * Math.PI) / 180;
	const sinLat = Math.sin(dLat / 2);
	const sinLng = Math.sin(dLng / 2);
	const a = sinLat * sinLat +
		Math.cos((lat1 * Math.PI) / 180) * Math.cos((lat2 * Math.PI) / 180) * sinLng * sinLng;
	const clamped = a > 1 ? 1 : a < 0 ? 0 : a;
	return r * 2 * Math.asin(Math.sqrt(clamped));
}

function pointMs(p: EmbeddedTrackPoint): number | null {
	if (typeof p.ts !== 'string') return null;
	const ms = Date.parse(p.ts);
	return Number.isFinite(ms) ? ms : null;
}

/// Relative slack on the window comparison. `cum` is an accumulated sum of
/// hundreds of great-circle legs, so a track that IS exactly the window
/// measures a hair either side of it and the strict `<` decided whether a
/// nominally-10.00 km effort produced a best at all on the last bit. Scaled by
/// the window rather than absolute, because the drift grows with the sum:
/// measured, an evenly-spaced 10 km track of 1 000 legs sums to
/// 9 999.999 999 999 900 m, and the largest relative drift over 20 000 legs of
/// a marathon window is 9.2e-14. 1e-9 of the marathon window is 42 µm — four
/// orders of magnitude above that and far below any GPS fix.
export const WINDOW_TOLERANCE_RATIO = 1e-9;

/// Mirrors `ActivityType.maxSpeedMps` in
/// packages/core_models/lib/src/activity_type.dart; unknown or absent → run.
export function maxSpeedMpsForActivity(activityType: string | null | undefined): number {
	switch (activityType) {
		case 'walk':
			return 5;
		case 'cycle':
			return 25;
		case 'hike':
			return 6;
		case 'stroller':
			return 9;
		default:
			return 10;
	}
}

/// Median of the positive intervals (seconds) between consecutive
/// timestamped points; 1 when there are none. An even count takes the mean
/// of the two middle values.
export function medianFixIntervalS(track: readonly EmbeddedTrackPoint[]): number {
	const intervals: number[] = [];
	let prev: number | null = null;
	for (const p of track) {
		const ms = pointMs(p);
		if (ms == null) continue;
		if (prev != null && ms > prev) intervals.push((ms - prev) / 1000);
		prev = ms;
	}
	if (intervals.length === 0) return 1;
	intervals.sort((a, b) => a - b);
	const mid = Math.floor(intervals.length / 2);
	return intervals.length % 2 === 1 ? intervals[mid] : (intervals[mid - 1] + intervals[mid]) / 2;
}

/// Distance covered up to each point, replaying the track through the GPS
/// distance smoother (spec v1.2, docs/features/gps_distance.md) — the same
/// figure a saved or recomputed run carries. The raw hop-sum is inflated by
/// GPS noise, so a "5 km" window measured on it closes early and the best
/// reads too fast. A point without a timestamp carries the previous
/// cumulative. Lockstep with `estimatorCumulativeMetres` in
/// apps/web/src/lib/integrations/garmin-fit.ts.
export function estimatorCumulativeMetres(
	track: readonly EmbeddedTrackPoint[],
	maxSpeedMps = 10,
): number[] {
	const events: GpsEvent[] = [];
	const eventOf = new Array<number>(track.length).fill(-1);
	let t0: number | null = null;
	for (let i = 0; i < track.length; i++) {
		const p = track[i];
		const ms = pointMs(p);
		if (ms == null) continue;
		if (t0 == null) t0 = ms;
		eventOf[i] = events.length;
		events.push({ type: 'fix', t: (ms - t0) / 1000, lat: p.lat, lng: p.lng });
	}
	const cum = smoothDistance(events, maxSpeedMps, medianFixIntervalS(track), null).cumulativeM;
	const out = new Array<number>(track.length).fill(0);
	let last = 0;
	for (let i = 0; i < track.length; i++) {
		if (eventOf[i] >= 0) last = cum[eventOf[i]];
		out[i] = last;
	}
	return out;
}

/// Fastest continuous `windowMetres` (whole seconds) anywhere in the track,
/// or null when the track has < 2 points, is shorter than the window, or has
/// no timestamped window. Sliding-window with linear interpolation at the
/// exact distance boundary — the port of Dart's `fastestWindowOf`.
/// `cumulative`, when given, is the distance up to each point and replaces
/// the raw haversine hop-sum.
export function fastestWindowSeconds(
	track: readonly EmbeddedTrackPoint[],
	windowMetres: number,
	cumulative?: readonly number[],
): number | null {
	const n = track.length;
	if (n < 2 || windowMetres <= 0) return null;
	if (cumulative && cumulative.length !== n) {
		throw new RangeError(`cumulative has ${cumulative.length} entries for ${n} points`);
	}

	let cum: readonly number[];
	if (cumulative) {
		cum = cumulative;
	} else {
		const hop = new Array<number>(n).fill(0);
		for (let i = 1; i < n; i++) {
			hop[i] = hop[i - 1] +
				embeddedHaversineM(track[i - 1].lat, track[i - 1].lng, track[i].lat, track[i].lng);
		}
		cum = hop;
	}
	const covers = windowMetres * (1 - WINDOW_TOLERANCE_RATIO);
	if (cum[n - 1] < covers) return null;

	let best: number | null = null;
	let i = 0;
	for (let j = 1; j < n; j++) {
		while (i + 1 < j && cum[j] - cum[i + 1] >= covers) i++;
		if (cum[j] - cum[i] < covers) continue;

		const ti = pointMs(track[i]);
		const tj = pointMs(track[j]);
		if (ti == null || tj == null) continue;

		const segDist = cum[i + 1] - cum[i];
		let startMs: number;
		if (segDist <= 0) {
			startMs = ti;
		} else {
			const ti1 = pointMs(track[i + 1]);
			if (ti1 == null) {
				startMs = ti;
			} else {
				const targetCum = cum[j] - windowMetres;
				const fraction = Math.min(1, Math.max(0, (targetCum - cum[i]) / segDist));
				startMs = ti + Math.round((ti1 - ti) * fraction);
			}
		}

		const windowMs = tj - startMs;
		if (windowMs <= 0) continue;
		if (best == null || windowMs < best) best = windowMs;
	}
	return best == null ? null : Math.round(best / 1000);
}

/// The provider's own per-point distance stream, rebased to 0 at the first
/// point, or null when it cannot stand in for the estimator: absent, a length
/// other than the track's, any value missing / non-finite / negative, a step
/// backwards, or no distance gained at all. It is what the device measured,
/// so it is preferred over re-estimating from the positions — the same
/// choice Strava makes. One bad sample rejects the whole stream rather than
/// splicing two measurements of the same run together. Lockstep with
/// `deviceCumulativeMetres` in apps/web/src/lib/integrations/garmin-fit.ts.
export function deviceCumulativeMetres(
	stream: readonly unknown[] | null | undefined,
	pointCount: number,
): number[] | null {
	if (!Array.isArray(stream) || stream.length !== pointCount || pointCount < 2) return null;
	const out = new Array<number>(pointCount);
	let prev = -Infinity;
	for (let i = 0; i < pointCount; i++) {
		const v = stream[i];
		if (typeof v !== 'number' || !Number.isFinite(v) || v < 0 || v < prev) return null;
		prev = v;
		out[i] = v;
	}
	const base = out[0];
	if (!(out[pointCount - 1] > base)) return null;
	for (let i = 0; i < pointCount; i++) out[i] -= base;
	return out;
}

/// Embedded best-effort seconds for every canonical distance the track is
/// long enough to cover. Measured on the provider's distance stream when
/// `deviceDistance` passes `deviceCumulativeMetres`, otherwise on the
/// estimator's cumulative with the activity's speed ceiling (run when
/// absent). Returns `{}` (no fake bests) when the track has < 3 points or
/// covers no canonical distance; callers write the result to the promoted
/// runs columns and skip the write when empty.
export function computeEmbeddedBests(
	track: readonly EmbeddedTrackPoint[],
	activityType?: string | null,
	deviceDistance?: readonly unknown[] | null,
): Partial<Record<EmbeddedBestColumn, number>> {
	const out: Partial<Record<EmbeddedBestColumn, number>> = {};
	if (!Array.isArray(track) || track.length < 3) return out;
	const cum =
		deviceCumulativeMetres(deviceDistance, track.length) ??
		estimatorCumulativeMetres(track, maxSpeedMpsForActivity(activityType));
	for (const [key, dist] of EMBEDDED_BEST_DISTANCES) {
		const secs = fastestWindowSeconds(track, dist, cum);
		if (secs != null && secs > 0) out[key] = secs;
	}
	return out;
}

/// `Uint8Array<ArrayBuffer>`, not a bare `Uint8Array`: the bare form is backed
/// by `ArrayBufferLike`, which includes `SharedArrayBuffer`, and neither
/// `Response` nor `Blob` accepts a view onto shared memory. Every caller
/// already hands over an `ArrayBuffer`-backed view (`TextEncoder.encode`), so
/// this narrows the signature to what the body actually requires rather than
/// promising a width the first line would throw on.
export async function gzipBytes(data: Uint8Array<ArrayBuffer>): Promise<Uint8Array<ArrayBuffer>> {
	const cs = new CompressionStream('gzip');
	const stream = new Response(data).body!.pipeThrough(cs);
	const chunks: Uint8Array[] = [];
	const reader = stream.getReader();
	while (true) {
		const { done, value } = await reader.read();
		if (done) break;
		chunks.push(value);
	}
	const total = chunks.reduce((a, c) => a + c.length, 0);
	const out = new Uint8Array(new ArrayBuffer(total));
	let offset = 0;
	for (const c of chunks) {
		out.set(c, offset);
		offset += c.length;
	}
	return out;
}
