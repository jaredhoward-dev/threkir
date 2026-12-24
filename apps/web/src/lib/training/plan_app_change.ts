// A plan change a connected app made or drafted, read for display (issue
// #1672 J4, decisions § 3116). Parity pair with mobile `plan_app_change.dart`
// (docs/architecture/parity_pairs.md).
//
// `plan_changes.changes` and `plan_change_drafts.changes` are lists of
// `{id, before, after}` workout images (private.plan_workout_image); `before`
// is null for an added workout. Undo is refused with an English database
// message, mapped here to a reason the app can say in the runner's language.

export interface PlanAppWorkoutState {
	scheduledDate: string;
	kind: string;
	distanceM: number | null;
	durationS: number | null;
	skipped: boolean;
	raceName: string | null;
	racePriority: string | null;
}

export type PlanAppChangeLine =
	| { kind: 'added'; after: PlanAppWorkoutState }
	| { kind: 'skipped'; after: PlanAppWorkoutState }
	| { kind: 'unskipped'; after: PlanAppWorkoutState }
	| { kind: 'moved'; before: PlanAppWorkoutState; after: PlanAppWorkoutState }
	| { kind: 'changed'; before: PlanAppWorkoutState; after: PlanAppWorkoutState };

/// The plan's goal time before and after, when the change moved it.
export interface PlanAppGoalChange {
	beforeS: number | null;
	afterS: number | null;
	/// Coming workouts took new paces from it (a plan built from a recent 5K
	/// keeps its own).
	pacesFollow: boolean;
}

export interface PlanAppChangeLines {
	goal: PlanAppGoalChange | null;
	lines: PlanAppChangeLine[];
	/// Entries whose shape could not be read: counted, never guessed at.
	unreadable: number;
}

function isRecord(v: unknown): v is Record<string, unknown> {
	return typeof v === 'object' && v !== null && !Array.isArray(v);
}

function positive(v: unknown): number | null {
	return typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : null;
}

function workoutState(raw: unknown): PlanAppWorkoutState | null {
	if (!isRecord(raw)) return null;
	const date = raw.scheduled_date;
	const kind = raw.kind;
	if (typeof date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(date) || typeof kind !== 'string') return null;
	return {
		scheduledDate: date,
		kind,
		distanceM: positive(raw.target_distance_m),
		durationS: positive(raw.target_duration_seconds),
		skipped: raw.skipped_at != null,
		raceName: typeof raw.race_name === 'string' ? raw.race_name.trim() || null : null,
		racePriority: typeof raw.race_priority === 'string' ? raw.race_priority.trim() || null : null,
	};
}

function goalChange(raw: unknown): PlanAppGoalChange | null {
	if (!isRecord(raw) || !isRecord(raw.before) || !isRecord(raw.after)) return null;
	return {
		beforeS: positive(raw.before.goal_time_seconds),
		afterS: positive(raw.after.goal_time_seconds),
		pacesFollow: false,
	};
}

/// `goal` is the row's goal column. A goal time change only re-paces workouts,
/// which a line cannot show, so those are one `pacesFollow` and not a line each.
export function planAppChangeLines(changes: unknown, goal: unknown = null): PlanAppChangeLines {
	const lines: PlanAppChangeLine[] = [];
	const moved = goalChange(goal);
	let unreadable = 0;
	if (!Array.isArray(changes)) return { goal: moved, lines, unreadable };
	for (const entry of changes) {
		if (!isRecord(entry)) {
			unreadable++;
			continue;
		}
		const after = workoutState(entry.after);
		if (!after) {
			unreadable++;
			continue;
		}
		if (entry.before == null) {
			lines.push({ kind: 'added', after });
			continue;
		}
		const before = workoutState(entry.before);
		if (!before) {
			unreadable++;
			continue;
		}
		if (after.skipped && !before.skipped) lines.push({ kind: 'skipped', after });
		else if (!after.skipped && before.skipped) lines.push({ kind: 'unskipped', after });
		else if (after.scheduledDate !== before.scheduledDate) lines.push({ kind: 'moved', before, after });
		else if (moved) moved.pacesFollow = isRecord(goal) && goal.recent_5k === false;
		else lines.push({ kind: 'changed', before, after });
	}
	return { goal: moved, lines, unreadable };
}

export type UndoRefusal =
	| { reason: 'done'; date: string | null }
	| { reason: 'changed'; date: string | null }
	| { reason: 'goalChanged' }
	| { reason: 'removed' }
	| { reason: 'dayTaken' }
	| { reason: 'steps' }
	| { reason: 'alreadyUndone' }
	| { reason: 'notFound' };

/// The reason undo_plan_change refused, from its message, or null when the
/// failure is not one of its refusals (a network error, say).
export function undoRefusal(message: string): UndoRefusal | null {
	const date = /(\d{4}-\d{2}-\d{2})/.exec(message)?.[1] ?? null;
	if (message.includes('was done since')) return { reason: 'done', date };
	if (message.includes('goal time was changed again since')) return { reason: 'goalChanged' };
	if (message.includes('was changed again since')) return { reason: 'changed', date };
	if (message.includes('was removed since')) return { reason: 'removed' };
	if (message.includes('taken by another workout')) return { reason: 'dayTaken' };
	if (message.includes('no longer accepts')) return { reason: 'steps' };
	if (message.includes('already undone')) return { reason: 'alreadyUndone' };
	if (message.includes('No saved plan change of yours')) return { reason: 'notFound' };
	return null;
}

/// Whether discard_plan_change_draft refused because the draft is no longer
/// open: saved, discarded or replaced meanwhile.
export function discardDraftGone(message: string): boolean {
	return message.includes('No open draft of yours');
}

/// The name the runner gave a connected app's change: the stored client name,
/// else the name another change from the same client recorded, else null.
export function appNameFor(
	clientId: string | null,
	clientName: string | null,
	knownNames: ReadonlyMap<string, string>,
): string | null {
	const own = clientName?.trim();
	if (own) return own;
	if (clientId) return knownNames.get(clientId) ?? null;
	return null;
}
