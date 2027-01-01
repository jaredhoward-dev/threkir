// The in-flight snapshot behind the gym-session resume path: the runner's
// ordered per-step outcomes, stamped onto the draft `gym_workouts` row's
// metadata under `gym_session_draft` (registered in docs/backend/metadata.md).
//
// The wire shape is a cross-platform contract, not a web convention: mobile
// writes and replays the same key (decisions.md § 483), so a draft left on one
// platform has to resume on the other. `results` is DENSE and in step order,
// because both sides replay it positionally, and the current step is DERIVED
// from the replay rather than stored. `steps` is what those positions mean:
// the session's own steps, so the replay never depends on the routine as it is
// now (§ 3161). Drafts saved before it existed have none, and are resumed only
// when `draftFitsSteps` finds nothing would move.
//
// Pure — no Svelte, no Supabase — so it runs under `npx tsx --test`.

import type { GymSetType, JsonObject } from '../types';
import { normaliseExerciseName } from './gym_prs';
import type { RoutineStep } from './gym_routine';
import type { EnteredSet, StepOutcome } from './gym_session_types';

export const GYM_SESSION_DRAFT_KEY = 'gym_session_draft';

/// Declared as type ALIASES rather than interfaces: only an alias of an
/// object type gets TypeScript's implicit index signature, and without it a
/// shape whose every field is JSON is still refused by `Json` (decisions
/// § 1363). These two are written straight into `gym_workouts.metadata`.
export type GymSessionDraftResult = {
	step_index: number;
	status: 'completed' | 'skipped';
	reps: number | null;
	weight_kg: number | null;
	rpe: number | null;
	duration_s: number | null;
	distance_m: number | null;
};

/// One step of the session as it was started, prefilled targets included.
export type GymSessionDraftStep = {
	exercise_name: string;
	exercise_key: string;
	set_index: number;
	set_type: string;
	target_reps_min: number | null;
	target_reps_max: number | null;
	target_weight_kg: number | null;
	target_percent_1rm: number | null;
	target_rpe: number | null;
	rest_s: number | null;
	target_duration_s: number | null;
	target_distance_m: number | null;
	superset_group: number | null;
};

export type GymSessionDraft = {
	saved_at: string;
	steps: GymSessionDraftStep[];
	results: GymSessionDraftResult[];
};

export interface RestoredSession {
	outcomes: (StepOutcome | undefined)[];
	currentIndex: number;
}

function num(v: unknown): number | null {
	return typeof v === 'number' && Number.isFinite(v) ? v : null;
}

/// The outcomes of every step the runner has already left behind. Steps at or
/// after `currentIndex` are excluded: the step being worked on has no outcome
/// yet, and storing one would make the resume land a step ahead of the runner.
export function draftResults(
	outcomes: readonly (StepOutcome | undefined)[],
	currentIndex: number,
): GymSessionDraftResult[] {
	const out: GymSessionDraftResult[] = [];
	const end = Math.max(0, Math.min(currentIndex, outcomes.length));
	for (let i = 0; i < end; i++) {
		const o = outcomes[i];
		if (!o || o.kind === 'skipped') {
			out.push({
				step_index: i,
				status: 'skipped',
				reps: null,
				weight_kg: null,
				rpe: null,
				duration_s: null,
				distance_m: null,
			});
			continue;
		}
		const e = o.entered;
		out.push({
			step_index: i,
			status: 'completed',
			reps: e.reps,
			weight_kg: e.weightKg,
			rpe: e.rpe,
			duration_s: e.durationS,
			distance_m: e.distanceM,
		});
	}
	return out;
}

/// The whole metadata bag a durable save writes: the routine link plus the
/// snapshot, which carries the steps so a resume needs nothing else. Finish replaces this with the execution trio, which is what
/// clears the draft marker.
export function draftMetadata(
	routineId: string,
	steps: readonly RoutineStep[],
	outcomes: readonly (StepOutcome | undefined)[],
	currentIndex: number,
	savedAtIso: string,
): JsonObject {
	return {
		routine_id: routineId,
		[GYM_SESSION_DRAFT_KEY]: {
			saved_at: savedAtIso,
			steps: steps.map((s) => ({
				exercise_name: s.exerciseName,
				exercise_key: s.exerciseKey,
				set_index: s.setIndex,
				set_type: s.setType,
				target_reps_min: s.targetRepsMin,
				target_reps_max: s.targetRepsMax,
				target_weight_kg: s.targetWeightKg,
				target_percent_1rm: s.targetPercent1rm,
				target_rpe: s.targetRpe,
				rest_s: s.restS,
				target_duration_s: s.targetDurationS,
				target_distance_m: s.targetDistanceM,
				superset_group: s.supersetGroup,
			})),
			results: draftResults(outcomes, currentIndex),
		} satisfies GymSessionDraft,
	};
}

// `typeof x === 'object'` is true for null AND for arrays, so it is not the
// "is this a JSON object" test it reads as. The marker's shape is a
// cross-platform contract: Dart asks `is Map` and the `gym_routine_history`
// RPC asks `jsonb_typeof(...) = 'object'`, so an array under the key has to
// answer "not a draft" here too, or a row three rails call performed reads as
// in-flight on one of them.
export function isJsonObject(v: unknown): v is JsonObject {
	return typeof v === 'object' && v !== null && !Array.isArray(v);
}

function draftOf(metadata: unknown): { results: unknown; steps?: unknown } | null {
	if (!isJsonObject(metadata)) return null;
	const snap = metadata[GYM_SESSION_DRAFT_KEY];
	if (!isJsonObject(snap)) return null;
	return snap as { results: unknown; steps?: unknown };
}

export function hasSessionDraft(metadata: unknown): boolean {
	return draftOf(metadata) !== null;
}

/// The routine a draft belongs to, or null when the bag carries no usable link
/// — a draft whose routine is unknown can't be replayed against anything.
export function draftRoutineId(metadata: unknown): string | null {
	if (!hasSessionDraft(metadata)) return null;
	const id = (metadata as JsonObject)['routine_id'];
	return typeof id === 'string' && id !== '' ? id : null;
}

/// Sets the runner actually logged, for the resume card's summary. Skipped
/// steps are outcomes but not sets.
export function draftLoggedCount(metadata: unknown): number {
	const snap = draftOf(metadata);
	if (!snap || !Array.isArray(snap.results)) return 0;
	return snap.results.filter(
		(r) => r && typeof r === 'object' && (r as { status?: unknown }).status === 'completed',
	).length;
}

/// Rebuild the runner's position from a snapshot. Null when the bag carries no
/// draft; an unreadable `results` degrades to a fresh start on the same row
/// rather than forking a second draft.
export function restoreSessionDraft(metadata: unknown, stepCount: number): RestoredSession | null {
	const snap = draftOf(metadata);
	if (!snap) return null;
	const outcomes: (StepOutcome | undefined)[] = new Array(stepCount).fill(undefined);
	if (!Array.isArray(snap.results)) return { outcomes, currentIndex: 0 };

	let i = 0;
	for (const raw of snap.results) {
		if (i >= stepCount) break;
		if (!raw || typeof raw !== 'object') break;
		const r = raw as Record<string, unknown>;
		if (r.status === 'completed') {
			const entered: EnteredSet = {
				reps: num(r.reps),
				weightKg: num(r.weight_kg),
				rpe: num(r.rpe),
				durationS: num(r.duration_s),
				distanceM: num(r.distance_m),
			};
			outcomes[i] = { kind: 'logged', entered };
		} else {
			outcomes[i] = { kind: 'skipped' };
		}
		i++;
	}
	return { outcomes, currentIndex: i };
}

/// The steps the session was started with, or null for a draft saved before
/// drafts carried them (or one whose copy is unreadable). A resume runs these
/// and never the routine as it is now, so an edit or a delete made meanwhile
/// cannot move a logged set (decisions § 3161). All or nothing: one unusable
/// step would shift every result after it.
export function draftSteps(metadata: unknown): RoutineStep[] | null {
	const snap = draftOf(metadata);
	const raw = snap?.steps;
	if (!Array.isArray(raw) || raw.length === 0) return null;
	if (Array.isArray(snap?.results) && snap.results.length > raw.length) return null;
	const out: RoutineStep[] = [];
	for (const [i, r] of raw.entries()) {
		if (!isJsonObject(r)) return null;
		const name = r.exercise_name;
		const key = r.exercise_key;
		const setIndex = num(r.set_index);
		if (typeof name !== 'string' || typeof key !== 'string' || key === '' || setIndex == null) {
			return null;
		}
		out.push({
			exerciseName: name,
			exerciseKey: key,
			position: i,
			supersetGroup: num(r.superset_group),
			supersetOrder: null,
			setIndex,
			setType: typeof r.set_type === 'string' ? (r.set_type as GymSetType) : 'working',
			targetRepsMin: num(r.target_reps_min),
			targetRepsMax: num(r.target_reps_max),
			targetWeightKg: num(r.target_weight_kg),
			targetPercent1rm: num(r.target_percent_1rm),
			targetRpe: num(r.target_rpe),
			restS: num(r.rest_s),
			targetDurationS: num(r.target_duration_s),
			targetDistanceM: num(r.target_distance_m),
		});
	}
	return out;
}

/// Whether a draft with no steps of its own can be replayed onto the routine
/// as it is now without putting a logged set under another exercise. The
/// replay is positional, so once the routine is edited a set logged as a squat
/// would come back as whatever now sits at that step, and the next durable
/// save would write it there.
///
/// The draft row's own sets say which exercise each completed step was: the
/// runner writes them in step order, leaving out a step with no value a set
/// row can hold. A distance alone leaves no row, so that step fits only while
/// the routine is untouched since the session started. A step that should have
/// a row and has none does not fit: a durable save writes the snapshot before
/// the sets, so a failed second write leaves a result nothing vouches for. Sets
/// past the ones the snapshot covers (a rewind leaves them) are ignored.
///
/// Twin of `draftFitsSteps` in apps/mobile_android/lib/gym_session_draft.dart.
export function draftFitsSteps(
	metadata: unknown,
	loggedSets: readonly { exercise_name: string }[],
	steps: readonly { exerciseKey: string }[],
	changedSinceStart: boolean,
): boolean {
	const snap = draftOf(metadata);
	if (!snap || !Array.isArray(snap.results)) return true;
	let logged = 0;
	for (const [i, raw] of snap.results.entries()) {
		if (!raw || typeof raw !== 'object') break;
		const r = raw as Record<string, unknown>;
		if (r.status !== 'completed') continue;
		if (i >= steps.length) return false;
		const hasRow = num(r.reps) != null || num(r.weight_kg) != null || num(r.duration_s) != null;
		if (!hasRow) {
			if (changedSinceStart) return false;
			continue;
		}
		const set = loggedSets[logged++];
		if (!set || normaliseExerciseName(set.exercise_name) !== steps[i].exerciseKey) return false;
	}
	return true;
}

/// Whether the routine was saved after the session began. Two clocks are
/// compared (the server stamps an edit, the device a start), and an unreadable
/// one counts as changed: the cost is a save-as-is that was not needed.
export function routineChangedSince(
	routineModifiedAt: string | null | undefined,
	sessionStartedAt: string | null | undefined,
): boolean {
	const modified = Date.parse(routineModifiedAt ?? '');
	const started = Date.parse(sessionStartedAt ?? '');
	return !(modified <= started);
}

/// Re-anchor elapsed to `now − saved duration_s` so resuming continues from the
/// last durable save instead of billing the runner for the time the tab was
/// closed. Mirrors `resumeSession` on the run side.
export function resumedStartedAt(durationS: number | null | undefined, nowMs: number): string {
	const s = num(durationS);
	const back = s != null && s > 0 ? s * 1000 : 0;
	return new Date(nowMs - back).toISOString();
}

/// "Save as is": keep the logged sets as a plain workout by dropping only the
/// draft marker. `routine_id` stays (the link is real); no adherence verdict is
/// claimed, because the session never ran to completion.
export function stripSessionDraft(metadata: unknown): JsonObject {
	if (!isJsonObject(metadata)) return {};
	const out = { ...metadata };
	delete out[GYM_SESSION_DRAFT_KEY];
	return out;
}

/// How long a draft write holds its turn. The save runs every 10 s and a
/// request that never settles has no end of its own (the browser client sets
/// no timeout), so past this the next writer goes ahead.
export const DRAFT_WRITE_TURN_MS = 15_000;

export interface WriteTurn {
	/// True once a later write has started while this one was still out. A
	/// write that finds it true on landing has to undo what it wrote late.
	overtaken(): boolean;
}

/// Every write to a session's draft row, in the order asked for and one at a
/// time. An autosave can still be on its way when the runner discards or
/// finishes; the row it is creating has no id yet, so a discard that did not
/// wait its turn deleted nothing and the row landed afterwards as a draft to
/// resume (decisions § 3245). A write that fails does not hold up the next,
/// and neither does one that stalls: after `turnMs` the next goes ahead, and
/// the stalled one learns from `overtaken()` that it was passed.
export function serialWrites(
	turnMs: number = DRAFT_WRITE_TURN_MS,
): <T>(write: (turn: WriteTurn) => Promise<T>) => Promise<T> {
	let tail: Promise<void> = Promise.resolve();
	let started = 0;
	return (write) => {
		const turn = tail.then(() => {
			const mine = ++started;
			return write({ overtaken: () => started > mine });
		});
		tail = tail.then(
			() =>
				new Promise<void>((next) => {
					const timer = setTimeout(next, turnMs);
					const settled = () => {
						clearTimeout(timer);
						next();
					};
					turn.then(settled, settled);
				}),
		);
		return turn;
	};
}

export interface SessionRow<F> {
	readonly id: string;
	/// A create was sent, whether or not it was answered.
	sent(): boolean;
	/// The row is known to be stored.
	stored(): boolean;
	save(fields: F): Promise<void>;
}

/// The one row a session saves to, under an id chosen before the first save.
/// A create that stalls past its turn can still reach the server after the
/// tab has gone; under the same id it is refused as a duplicate instead of
/// becoming a second row (decisions § 3390).
///
/// `create` answers an id that is taken with the row already there, unchanged
/// (`createGymWorkout`), so once an earlier create has gone out the fields are
/// written again as an update.
///
/// `unanswered` is a session taken up again after a reload, whose earlier
/// creates may be stored or still on their way.
export function sessionRow<F>(
	draftId: string | null,
	writes: {
		create: (id: string, fields: F) => Promise<unknown>;
		update: (id: string, fields: F) => Promise<unknown>;
	},
	unanswered = false,
): SessionRow<F> {
	const id = draftId ?? crypto.randomUUID();
	let stored = draftId !== null && !unanswered;
	let sent = draftId !== null;
	return {
		id,
		sent: () => sent,
		stored: () => stored,
		async save(fields) {
			if (!stored) {
				const mayExist = sent;
				sent = true;
				await writes.create(id, fields);
				if (!mayExist) {
					stored = true;
					return;
				}
			}
			await writes.update(id, fields);
			stored = true;
		},
	};
}
