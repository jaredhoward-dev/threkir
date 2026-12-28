import type { DbClient } from '../_shared/database.ts';
import { KEYSET_WALK_PAGE_SIZE, walkKeyset } from '../_shared/keyset_page.ts';
import { resolveImportAudience } from '../_shared/privacy_default.ts';
import { secondsUntil, stravaLimitResetsAt } from '../_shared/strava_rate_limit.ts';
import {
	assertServiceWriteForCaller,
	type ServiceRunWriter,
	type StravaActivity,
	type TimedEffort,
	fetchAndStoreStravaTrack,
	ActivityNotKept,
	ingestActivity,
	isOtherStravaUpload,
	isStoredCopy,
	isStravaRunFamily,
	RUN_DEDUPE_ORDER,
	recordStravaAudienceAtSync,
	runExceedsStravaAudience,
	stravaAudienceRecordableAtSync,
	storedStravaDurationS,
	StravaGearLinker,
	stravaSport,
} from '../_shared/strava.ts';

// The page walk behind both `connect` and `sync`, lifted out of `index.ts` so
// its exits can be exercised without standing up `Deno.serve`.

export interface BackfillResult {
	imported: number;
	skipped: number;
	/// How many of `skipped` are in Recently deleted, not here. They stay in
	/// `skipped` for clients that do not know this field.
	skipped_deleted: number;
	failed: number;
	rate_limited: boolean;
	/// Seconds until Strava takes requests again, when it throttled this sync
	/// and its headers say which limit was spent; null otherwise.
	retry_after_s: number | null;
	complete: boolean;
	/// A re-sync continues from where this walk stopped rather than starting
	/// the window again. Implies `complete === false`.
	resumable: boolean;
	/// Runs still waiting for their GPS track from Strava. `complete` is never
	/// true while one is.
	tracks_owed: number;
	/// Tracks stored by this sync for runs an earlier one left without.
	tracks_filled: number;
	/// Runs already here that more people can see than on Strava. Counted,
	/// never changed: the runner may have published them here on purpose.
	wider_than_strava: number;
}

/// How long one sync may work before it stops and leaves the rest to the next
/// one. The platform kills the function at 150 s, and a killed sync saves no
/// resume point and answers the client nothing.
export const SYNC_BUDGET_MS = 110_000;

/// A run already here, as the walk needs it.
interface ExistingRun {
	id: string;
	started_at: string;
	distance_m: number | null;
	duration_s?: number | null;
	source?: string | null;
	external_id: string | null;
	is_public: boolean | null;
	followers_only: boolean | null;
	strava_id: string | null;
	strava_audience?: string | null;
	run_gear: unknown[] | null;
}

/// The slice of Strava's activity list a walk still has to cover, in epoch
/// seconds. `before` is null for "up to now".
///
/// `from` is the oldest instant the JOB covers, which is not the same as the
/// oldest instant still to fetch: everything between `from` and `after` has
/// already been walked by an earlier attempt. Without it a resume cannot tell
/// whether the caller's window is contained in the job's — and the two are
/// never equal, because `after` is recomputed from the clock on every call, so
/// comparing against it refuses every same-lookback re-sync there is.
export interface WalkWindow {
	from: number;
	after: number;
	before: number | null;
}

/// What a walk actually saw, which is what lets the next one skip it. The
/// direction is MEASURED off the page rather than assumed: Strava returns the
/// activity list oldest-first when `after` is set and newest-first otherwise,
/// and which of those a resume has to trust decides which end of the walked
/// span is the frontier. Reading it off the page costs one comparison and
/// removes the assumption.
export interface WalkedSpan {
	min: number;
	max: number;
	ascending: boolean;
}

const SYNC_CURSOR_VERSION = 1;

/// Read a stored resume point. Fails closed on anything it cannot read as one
/// — an older shape, a truncated write, a hand-edited row — because the
/// fallback is walking the whole window again, which is correct and merely
/// costs Strava request budget. Believing a malformed cursor would skip runs.
export function parseSyncCursor(raw: unknown): WalkWindow | null {
	if (typeof raw !== 'string' || raw.length === 0) return null;
	let parsed: unknown;
	try {
		parsed = JSON.parse(raw);
	} catch (_) {
		return null;
	}
	if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
	const o = parsed as Record<string, unknown>;
	if (o.v !== SYNC_CURSOR_VERSION) return null;
	const from = o.from;
	const after = o.after;
	const before = o.before ?? null;
	if (typeof from !== 'number' || !Number.isInteger(from) || from <= 0) return null;
	if (typeof after !== 'number' || !Number.isInteger(after) || after < from) return null;
	if (before !== null) {
		if (typeof before !== 'number' || !Number.isInteger(before) || before <= after) return null;
	}
	return { from, after, before: before as number | null };
}

export function serialiseSyncCursor(w: WalkWindow): string {
	return JSON.stringify({ v: SYNC_CURSOR_VERSION, from: w.from, after: w.after, before: w.before });
}

/// The window a resume should walk, given the one this walk was covering and
/// the span it got through. Returns null when the remainder is not strictly
/// smaller than what we started with — a cursor that does not narrow is a
/// resume that makes no progress, and storing one would loop a runner between
/// two syncs forever.
export function nextWalkWindow(window: WalkWindow, walked: WalkedSpan | null): WalkWindow | null {
	if (!walked) return null;
	if (walked.ascending) {
		if (walked.max <= window.after) return null;
		if (window.before !== null && walked.max >= window.before) return null;
		return { from: window.from, after: walked.max, before: window.before };
	}
	if (window.before !== null && walked.min >= window.before) return null;
	if (walked.min <= window.after) return null;
	return { from: window.from, after: window.after, before: walked.min };
}

/// `supabase` is the caller's own client and does every read. `writer` writes
/// each imported run (row, track, embedded bests) and is the service-role
/// client in production: a run's `metadata.import_provenance` counts as
/// server-written only when the server inserts it (trigger
/// `runs_keep_import_provenance`, decisions § 2623), and Strava's word is the
/// server's, not the runner's. `ingestActivity` names `userId` on every row,
/// and the writer is bound to the signed-in caller's id, so a `userId` that is
/// not theirs throws here before any read or write. The writer also records a
/// held run's Strava audience, a server-written key, reading that one run
/// itself so the write lands only on the row as read. Without a writer the
/// caller's own client writes too (the unit suites' single stub).
export async function backfill(
	supabase: DbClient,
	userId: string,
	accessToken: string,
	lookbackDays: number,
	writer?: ServiceRunWriter,
	now: () => number = Date.now,
): Promise<BackfillResult> {
	if (writer) assertServiceWriteForCaller(userId, writer.callerId);
	const deadline = now() + SYNC_BUDGET_MS;
	const requestedAfter = Math.floor((now() - lookbackDays * 86400_000) / 1000);
	let page = 1;
	const pageSize = 50;
	let imported = 0;
	let skipped = 0;
	let skippedDeleted = 0;
	let failed = 0;

	// Resolve privacy_default ONCE for the whole backfill (persona #27) so
	// imported runs match the user's chosen visibility; any read error falls
	// closed to owner-only (`_shared/privacy_default.ts`).
	const audience = await resolveImportAudience(supabase, userId);

	// Every run already here, across all sources, read once. Three guards use
	// it: the Strava id (from the metadata key, or the `strava:<id>` external_id
	// every path writes, which is all a phone archive import has), the
	// cross-provider one, for an effort that arrived under another source (a
	// Garmin watch that also uploads to Strava, an Apple HealthKit copy), and
	// the one for a run that is on Strava under two ids.
	//
	// WALK the read: PostgREST caps an unbounded SELECT at 1000 rows, so a pro
	// with 1000+ runs would otherwise compare against an arbitrary slice and
	// re-import duplicates anyway.
	const walk = await walkKeyset<ExistingRun>(RUN_DEDUPE_ORDER, (after, limit) => {
		let q = supabase.from('runs')
			.select(
				'id, started_at, distance_m, duration_s, source, external_id, is_public, followers_only, ' +
					'strava_id:metadata->>strava_id, strava_audience:metadata->>strava_audience, run_gear(gear_id)',
			)
			.eq('user_id', userId);
		if (after) q = q.or(after);
		for (const k of RUN_DEDUPE_ORDER) {
			q = q.order(k.column, { ascending: k.ascending, nullsFirst: k.nullsFirst });
		}
		return q.limit(limit) as unknown as PromiseLike<{ data: ExistingRun[] | null; error: unknown }>;
	}, { pageSize: KEYSET_WALK_PAGE_SIZE });
	// A run the read did not reach would be imported a second time, so nothing
	// is imported on a history read that failed: the sync reports itself
	// unfinished instead (decisions § 3179).
	if (!walk.complete) console.error('strava backfill: the history read failed; nothing imported');
	const seen = new Map<string, ExistingRun>();
	const fromElsewhere: TimedEffort[] = [];
	// Grows with every run this sync adds, so the second upload of a run is
	// compared with the first even when both arrive in one sync.
	const fromStrava: TimedEffort[] = [];
	for (const r of walk.rows) {
		const sid = r.strava_id ??
			(r.external_id?.startsWith('strava:') ? r.external_id.slice('strava:'.length) : null);
		if (sid) seen.set(String(sid), r);
		const ms = Date.parse(r.started_at ?? '');
		if (!Number.isFinite(ms)) continue;
		(r.source === 'strava' ? fromStrava : fromElsewhere).push({
			startedAtMs: ms,
			distanceM: Number(r.distance_m ?? 0),
			durationS: Number(r.duration_s ?? 0),
		});
	}

	// Resume where the last walk stopped. A stored cursor is honoured only when
	// the caller has not asked to reach FURTHER BACK than it does: a runner
	// widening `lookbackDays` is asking for history the cursor's window does
	// not contain, and the wider walk covers the cursor's remainder anyway, so
	// silently narrowing them to it would answer a different question. When it
	// is honoured the window is strictly larger than the request, which is the
	// point — the job gets finished rather than restarted.
	const { data: integrationRow } = await supabase
		.from('integrations')
		.select('sync_cursor')
		.eq('user_id', userId)
		.eq('provider', 'strava')
		.maybeSingle();
	const storedCursor = parseSyncCursor(integrationRow?.sync_cursor);
	const resumedFrom = storedCursor && requestedAfter >= storedCursor.from ? storedCursor : null;
	const window: WalkWindow = resumedFrom ??
		{ from: requestedAfter, after: requestedAfter, before: null };

	// The frontier a resume measures from, accumulated across every page the
	// walk got through — every activity on the page, not just the run-family
	// ones, because the cursor describes what was FETCHED rather than what was
	// ingested.
	let walked: WalkedSpan | null = null;

	let rateLimited = false;
	// Only an end-of-window exit may claim the lookback window was walked to
	// its end. Every other `break` below — Strava throttling us, an upstream
	// error, a transport failure, a malformed page, the 20-page safety cap —
	// leaves activities in the window unfetched.
	// The window is relative to `Date.now()`, so the unfetched activities stay
	// reachable by a re-sync ONLY until they age past `lookbackDays`: a sync
	// that reports "complete" when it is not is a data loss on a 90-day fuse,
	// because the runner has been told there is nothing left to fetch.
	let windowDone = false;
	// Strava throttled a per-activity request. The activities already listed are
	// still inserted, as owed their tracks, because that costs Strava nothing;
	// nothing further is asked for in this sync.
	let throttled = false;
	let widerThanStrava = 0;
	const outOfTime = () => now() >= deadline;
	let limitResetsAt: number | null = null;
	const onThrottled = (resp: Response) => {
		limitResetsAt = stravaLimitResetsAt(resp.headers, now());
	};
	const gear = writer ? new StravaGearLinker(writer.client, accessToken, onThrottled) : null;
	while (walk.complete) {
		if (outOfTime()) break;
		const beforeParam = window.before === null ? '' : `&before=${window.before}`;
		const url =
			`https://www.strava.com/api/v3/athlete/activities?after=${window.after}${beforeParam}` +
			`&per_page=${pageSize}&page=${page}`;
		// A transport failure is a truncation like any other, not a reason to
		// throw away the walk. `fetch` rejects on DNS / TLS / a dropped
		// connection and `resp.json()` on an HTML error page served by
		// anything sitting in front of Strava; both used to propagate past
		// `handleSync` into `withSentry`, which answers 500 `internal_error`.
		// The activities ingested so far are in the database either way, so
		// the only thing that changes is whether the runner is told about
		// them — and a 500 tells them the sync failed outright.
		let activities: StravaActivity[];
		try {
			const resp = await fetch(url, { headers: { Authorization: `Bearer ${accessToken}` } });
			if (resp.status === 429 || resp.status === 503) {
				// Strava rate-limit / maintenance — surface to the caller so
				// the client can say Strava is limiting requests, and for how
				// long, rather than treating partial as success.
				console.warn('strava backfill rate-limited', { page, status: resp.status });
				onThrottled(resp);
				rateLimited = true;
				break;
			}
			if (!resp.ok) {
				// Bail on the first non-rate-limit failure rather than looping
				// forever — a partial import is still useful, but it is a PARTIAL
				// one: `complete` stays false so the caller says so.
				console.warn('strava backfill upstream error', { page, status: resp.status });
				break;
			}
			activities = (await resp.json()) as StravaActivity[];
		} catch (err) {
			console.warn('strava backfill transport error', {
				page,
				error: err instanceof Error ? err.name : 'unknown',
			});
			break;
		}
		// A non-array body is a malformed page, not the end of the window.
		if (!Array.isArray(activities)) break;
		if (activities.length === 0) {
			windowDone = true;
			break;
		}
		walked = extendWalkedSpan(walked, activities);

		for (const act of activities) {
			// Restrict to run-family activities (Run / TrailRun / VirtualRun
			// / Walk / Hike). Strava's `sport_type` is the modern field;
			// `type` is the legacy fallback. Routed through the shared
			// helper so the allowlist stays in one place — ingestActivity
			// now also rejects defensively (persona-hunt Pro #3).
			if (!isStravaRunFamily(stravaSport(act))) continue;
			const already = seen.get(String(act.id));
			if (already) {
				skipped++;
				if (runExceedsStravaAudience(already, act)) widerThanStrava++;
				if (!already.strava_audience && !outOfTime() && stravaAudienceRecordableAtSync(already, act)) {
					try {
						await recordStravaAudienceAtSync(writer?.client ?? supabase, userId, act);
					} catch (e) {
						console.warn('strava backfill: audience not recorded', {
							activityId: act.id,
							error: e instanceof Error ? e.name : 'unknown',
						});
					}
				}
				if (gear && !throttled && act.gear_id && (already.run_gear?.length ?? 0) === 0) {
					throttled = (await gear.link(already.id, act.gear_id)) === 'rate_limited';
				}
				continue;
			}
			const startMs = Date.parse(act.start_date);
			const effort: TimedEffort = {
				startedAtMs: startMs,
				distanceM: Math.round(act.distance),
				durationS: storedStravaDurationS(act) || 0,
			};
			if (
				Number.isFinite(startMs) &&
				(isStoredCopy(effort, fromElsewhere) || isOtherStravaUpload(effort, fromStrava))
			) {
				// Already here under another source, or under another Strava id.
				skipped++;
				continue;
			}
			try {
				const ingested = await ingestActivity(
					writer?.client ?? supabase,
					userId,
					accessToken,
					act,
					audience.isPublic,
					audience.followersOnly,
					writer?.callerId,
					throttled || outOfTime(),
					onThrottled,
				);
				imported++;
				if (Number.isFinite(startMs)) fromStrava.push(effort);
				if (ingested.track === 'rate_limited') throttled = true;
				if (gear && !throttled) {
					throttled = (await gear.link(ingested.runId, act.gear_id)) === 'rate_limited';
				}
			} catch (e) {
				if (e instanceof ActivityNotKept) {
					skipped++;
					if (e.deleted) skippedDeleted++;
				} else {
					failed++;
				}
			}
		}

		if (activities.length < pageSize) {
			windowDone = true;
			break;
		}
		if (throttled) break;
		page++;
		if (page > 20) break; // safety cap — 1000 activities per sync
	}

	const owed = await fillOwedTracks(writer?.client ?? supabase, userId, accessToken, {
		stop: () => throttled || rateLimited || outOfTime(),
		onThrottled,
	});
	rateLimited ||= throttled || owed.rateLimited;
	const complete = windowDone && !rateLimited && !owed.unread && owed.remaining === 0;

	// `last_sync_at` is the moment the whole window was last walked, and both
	// tiles render it as "Last synced <ago>". Stamping it after a truncated
	// backfill is the second sentence telling the runner the import finished;
	// leaving it alone keeps the previous, true value — or, on a first connect
	// that never completed, the honest "waiting for first sync".
	// A finished window subsumes any resume point inside it, even while tracks
	// are still owed: those are found by `strava_tracks_owed`, not the walk.
	const nextCursor = windowDone ? null : nextWalkWindow(window, walked);
	const patch: { last_sync_at?: string; sync_cursor?: string | null } = {};
	if (complete) patch.last_sync_at = new Date(now()).toISOString();
	if (windowDone) {
		patch.sync_cursor = null;
	} else if (nextCursor) {
		patch.sync_cursor = serialiseSyncCursor(nextCursor);
	}
	// A truncation that got nowhere writes nothing, so a cursor this walk
	// resumed from and failed to advance survives for the next attempt.
	if (Object.keys(patch).length > 0) {
		await supabase
			.from('integrations')
			.update(patch)
			.eq('user_id', userId)
			.eq('provider', 'strava');
	}

	return {
		imported,
		skipped,
		skipped_deleted: skippedDeleted,
		failed,
		rate_limited: rateLimited,
		retry_after_s: secondsUntil(limitResetsAt, now()),
		complete,
		resumable: !complete &&
			(nextCursor !== null || (resumedFrom !== null && !windowDone) || owed.unread || owed.remaining > 0),
		tracks_owed: owed.remaining,
		tracks_filled: owed.filled,
		wider_than_strava: widerThanStrava,
	};
}

/// Ask Strava again for the tracks earlier imports left owed: the marked runs
/// first, then older Strava runs without a track that nobody marked. Stops at
/// the first throttle. `remaining` counts marked runs only, so an old run
/// Strava may have nothing for never holds a sync open; one that fails now is
/// tried again next time. `unread` is a failed read of the owed list: the
/// count is unknown, which is not the same as none.
async function fillOwedTracks(
	client: DbClient,
	userId: string,
	accessToken: string,
	opts: { stop: () => boolean; onThrottled: (resp: Response) => void },
): Promise<{ filled: number; remaining: number; rateLimited: boolean; unread: boolean }> {
	const { data, error } = await client.rpc('strava_tracks_owed', { p_user_id: userId, p_limit: 1000 });
	if (error) {
		console.warn('strava backfill: owed tracks not read');
		return { filled: 0, remaining: 0, rateLimited: false, unread: true };
	}
	const runs = data ?? [];
	let remaining = runs.filter((r) => r.marked).length;
	let filled = 0;
	let rateLimited = false;
	if (runs.length === 0 || opts.stop()) return { filled, remaining, rateLimited, unread: false };
	const { data: consented } = await client.rpc('health_data_consented', { p_user_id: userId });
	for (const run of runs) {
		if (rateLimited || opts.stop()) break;
		const outcome = await fetchAndStoreStravaTrack(client, accessToken, {
			runId: run.run_id,
			userId,
			stravaId: run.strava_id,
			activityType: run.activity_type,
			startIso: run.started_at,
			keepHeartRate: consented === true,
			onThrottled: opts.onThrottled,
		});
		if (outcome === 'stored') filled++;
		if (run.marked && (outcome === 'stored' || outcome === 'none')) remaining--;
		rateLimited = outcome === 'rate_limited';
	}
	return { filled, remaining, rateLimited, unread: false };
}

function extendWalkedSpan(
	current: WalkedSpan | null,
	activities: StravaActivity[],
): WalkedSpan | null {
	const stamps: number[] = [];
	for (const act of activities) {
		const ms = Date.parse(act.start_date);
		if (Number.isFinite(ms)) stamps.push(Math.floor(ms / 1000));
	}
	if (stamps.length === 0) return current;
	const min = Math.min(...stamps);
	const max = Math.max(...stamps);
	// Direction off THIS page: Strava orders the list oldest-first when
	// `after` is set and newest-first otherwise, and a page of one cannot say
	// which, so a tie reads as oldest-first — the shape the walk always
	// requests. Later pages overwrite the reading; the frontier is only ever
	// consulted for the last page a walk got through.
	const ascending = stamps[stamps.length - 1] >= stamps[0];
	return current === null
		? { min, max, ascending }
		: { min: Math.min(current.min, min), max: Math.max(current.max, max), ascending };
}
