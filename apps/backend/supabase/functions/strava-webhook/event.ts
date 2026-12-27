/// What a Strava activity event does once the request is authenticated.
///
/// The event is written to the `jobs` queue before anything acknowledges it
/// (decisions § 3171). Strava redelivers after about two seconds without a
/// 200, and that second delivery is acknowledged from the `webhook_events`
/// row alone, so the row may only exist once the event can no longer be lost.
/// The order is therefore: queue a `strava_event` job due after this
/// request must have ended, reserve the dedupe row, do the work here, then
/// take the job back. Work that could not be finished, or a request that dies
/// part-way, leaves the job to the Go worker
/// (`apps/job_worker/internal/handler_strava_event.go`), which checks for the
/// run before it writes and never widens who can see one.

import type { DbClient } from '../_shared/database.ts';
import {
	fetchStravaActivityWithGrant,
	ingestActivity,
	ActivityNotKept,
	isAlreadyImported,
	isStravaRunFamily,
	narrowRunOnStravaUpdate,
	StravaGearLinker,
	stravaGrantFromRead,
	type StravaFetchResult,
	stravaSport,
} from '../_shared/strava.ts';
import { resolveImportAudience } from '../_shared/privacy_default.ts';
import { disconnectDeauthorizedAthlete, resolveStravaAthleteOwner } from '../_shared/strava_disconnect.ts';

/// The `strava_event` payload (`StravaEventPayload` in the worker's types.go).
/// `updates` is left out for an activity: it carries the new title, and the
/// worker reads the activity again whatever it says.
export type StravaEventJob = {
	object_type: 'activity' | 'athlete';
	object_id: number;
	aspect_type: 'create' | 'update' | 'delete';
	owner_id: number;
	event_time: number;
	updates?: { authorized: 'false' };
	/// The run already here for the activity. The worker does not import the
	/// activity again when it finds this run deleted.
	imported_run_id?: string;
};

export type StravaActivityEvent = StravaEventJob & { object_type: 'activity' };

export type CaptureFailure = (
	err: unknown,
	alert: 'strava_ingest_failure' | 'strava_privacy_failure',
) => void;

/// Past the platform's 400 s limit on a function's wall clock, so the worker
/// never starts on an event this function is still working on.
export const JOB_HOLD_MS = 10 * 60_000;
export const HANDOVER_DELAY_MS = 30_000;
/// Lockstep with StravaEventMaxAttempts in the worker, whose growing waits
/// between that many attempts span more than a day.
export const STRAVA_EVENT_MAX_ATTEMPTS = 12;

/// Queue a `strava_event` job due in `delayMs`. Null when it was not queued.
export async function queueStravaEvent(
	supabase: DbClient,
	payload: StravaEventJob,
	delayMs: number,
): Promise<number | null> {
	const { data, error } = await supabase
		.from('jobs')
		.insert({
			kind: 'strava_event',
			payload,
			scheduled_at: new Date(Date.now() + delayMs).toISOString(),
			max_attempts: STRAVA_EVENT_MAX_ATTEMPTS,
		})
		.select('id')
		.single();
	if (error || !data) {
		// The code only: a PostgREST message can echo row values into the logs.
		console.error('strava-webhook: event not queued (code):', error?.code ?? 'unknown');
		return null;
	}
	return data.id;
}

/// A job that cannot be taken back runs once more in the worker, which finds
/// the work done.
async function takeBackJob(supabase: DbClient, jobId: number): Promise<void> {
	const { error } = await supabase.from('jobs').delete().eq('id', jobId).eq('status', 'queued');
	if (error) console.warn('strava-webhook: finished event left queued (code):', error.code ?? 'unknown');
}

/// A job that cannot be brought forward is still due when its hold ends.
async function handToWorker(
	supabase: DbClient,
	jobId: number,
	payload?: StravaEventJob,
): Promise<Response> {
	const { error } = await supabase
		.from('jobs')
		.update({
			scheduled_at: new Date(Date.now() + HANDOVER_DELAY_MS).toISOString(),
			...(payload ? { payload } : {}),
		})
		.eq('id', jobId)
		.eq('status', 'queued');
	if (error) console.warn('strava-webhook: queued event not brought forward (code):', error.code ?? 'unknown');
	return Response.json({ ok: true, queued: true });
}

/// Act on the athlete revoking our access. Not deduped: disconnecting is
/// idempotent. What could not be done here, or not decided, goes to the queue.
export async function handleStravaDeauthorization(
	supabase: DbClient,
	athleteId: number,
	eventTime: number,
	captureFailed: (failed: number) => void,
): Promise<Response> {
	const { failed, undecided } = await disconnectDeauthorizedAthlete(supabase, athleteId, eventTime);
	if (failed > 0) captureFailed(failed);
	if (failed + undecided === 0) return new Response('OK');
	const jobId = await queueStravaEvent(supabase, {
		object_type: 'athlete',
		object_id: athleteId,
		aspect_type: 'update',
		owner_id: athleteId,
		event_time: eventTime,
		updates: { authorized: 'false' },
	}, HANDOVER_DELAY_MS);
	if (jobId === null) return Response.json({ error: 'queue_failed' }, { status: 500 });
	return new Response('OK');
}

export async function handleStravaActivityEvent(
	supabase: DbClient,
	event: StravaActivityEvent,
	capture: CaptureFailure,
): Promise<Response> {
	if (event.aspect_type === 'delete') {
		// Kept apart from the job until a worker takes the deletion up: one older
		// than this function ends the job having done nothing (decisions § 3412).
		const { error } = await supabase.rpc('report_strava_deletion', {
			p_athlete_id: event.owner_id,
			p_activity_id: event.object_id,
			p_event_time: event.event_time,
		});
		if (error) {
			console.error('strava-webhook: deletion not recorded (code):', error.code ?? 'unknown');
			return Response.json({ error: 'record_failed' }, { status: 500 });
		}
	}
	const jobId = await queueStravaEvent(supabase, event, JOB_HOLD_MS);
	if (jobId === null) {
		// No delivery of this event has been acknowledged, so Strava still has it.
		return Response.json({ error: 'queue_failed' }, { status: 500 });
	}

	const { error: dedupeErr } = await supabase.from('webhook_events').insert({
		provider: 'strava',
		event_id: `${event.owner_id}:${event.object_id}:${event.aspect_type}:${event.event_time}`,
	});
	if (dedupeErr?.code === '23505') {
		await takeBackJob(supabase, jobId);
		return Response.json({ ok: true, skipped: 'duplicate_event' });
	}
	if (dedupeErr) {
		console.error('strava-webhook: dedupe insert failed (code):', dedupeErr.code ?? 'unknown');
		return await handToWorker(supabase, jobId);
	}
	// Only the worker removes a run: it is one decision, asked of Strava first
	// (decisions § 3412).
	if (event.aspect_type === 'delete') return await handToWorker(supabase, jobId);

	let finished = false;
	const imported: { runId?: string } = {};
	try {
		finished = await processEvent(supabase, event, imported);
	} catch (err) {
		const alert = event.aspect_type === 'update' ? 'strava_privacy_failure' : 'strava_ingest_failure';
		console.error('strava-webhook: event not finished', {
			alert,
			activityId: event.object_id,
			error: err instanceof Error ? err.message : 'unknown',
		});
		capture(err, alert);
	}
	if (!finished) {
		const { runId } = imported;
		return await handToWorker(supabase, jobId, runId ? { ...event, imported_run_id: runId } : undefined);
	}
	await takeBackJob(supabase, jobId);
	return new Response('OK');
}

/// Whether there is nothing left to do for the event. False, or a throw,
/// leaves it to the worker.
async function processEvent(
	supabase: DbClient,
	event: StravaActivityEvent,
	imported: { runId?: string },
): Promise<boolean> {
	const activityId = event.object_id;

	// None: the athlete is not connected, or disconnected since the event was
	// sent. Several predate integrations_live_external_id_uniq (decisions
	// § 2622): the most recently updated link takes the event.
	const owner = await resolveStravaAthleteOwner(supabase, String(event.owner_id));
	if (owner.status === 'lookup_failed') return false;
	if (owner.status === 'none') return true;
	if (owner.status === 'many') {
		console.warn('strava-webhook: athlete linked to several live integrations', {
			alert: 'strava_duplicate_athlete_link',
			holders: owner.holders,
		});
	}
	const userId = owner.userId;

	// Null: the user disconnected Strava but the integration row outlived the
	// disconnect. A token read that failed throws instead, and a refresh that
	// failed for now turns a refused read into a retry.
	let accessToken = '';
	const fetchActivity = async (): Promise<StravaFetchResult | null> => {
		const { data: tokenRows, error: tokenErr } = await supabase.rpc(
			'get_integration_tokens',
			{ p_user_id: userId, p_provider: 'strava' },
		);
		const tokenRow = stravaGrantFromRead(tokenRows, tokenErr);
		if (tokenRow === null) return null;
		const read = await fetchStravaActivityWithGrant(supabase, userId, tokenRow, activityId);
		accessToken = read.accessToken;
		return read.result;
	};

	if (event.aspect_type === 'update') {
		const outcome = await narrowRunOnStravaUpdate(supabase, userId, activityId, fetchActivity);
		if (outcome === 'retry') return false;
		if (outcome === 'no_grant' || outcome === 'unreadable') return true;
		// Who can see the run is settled here at once. A new name, type or crop
		// is the worker's to take, for a run the link imported.
		const { data: followed, error } = await supabase.rpc('follows_strava_activity', {
			p_user_id: userId,
			p_activity_id: activityId,
		});
		if (error) throw error;
		return followed !== true;
	}

	// A backfill running concurrently may have already written this activity.
	if (await isAlreadyImported(supabase, userId, activityId)) return true;

	const fetched = await fetchActivity();
	if (fetched === null || fetched.status === 'not_found') return true;
	if (fetched.status === 'rate_limited') return false;
	const activity = fetched.activity;
	if (!isStravaRunFamily(stravaSport(activity))) return true;

	// Capped to who can see the activity on Strava inside ingestActivity.
	const audience = await resolveImportAudience(supabase, userId);
	let ingested;
	try {
		ingested = await ingestActivity(
			supabase,
			userId,
			accessToken,
			activity,
			audience.isPublic,
			audience.followersOnly,
		);
	} catch (e) {
		if (e instanceof ActivityNotKept) return true;
		throw e;
	}
	const { runId, track } = ingested;
	imported.runId = runId;
	await new StravaGearLinker(supabase, accessToken).link(runId, activity.gear_id);
	// The run is marked as owed its track; the worker finds it and fetches that.
	return track !== 'rate_limited' && track !== 'failed';
}
