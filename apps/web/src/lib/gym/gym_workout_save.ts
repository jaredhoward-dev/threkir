/// Saves an edit of a logged gym workout over the version it was made on
/// (decisions § 3420). When the account holds another, made on another device,
/// only what changed here is laid over it and that is sent, checked the same
/// way. The phone's half is `LocalGymStore`'s push.

import type { JsonObject } from '#lib/types.ts';
import { hasSessionDraft } from './gym_session_draft.ts';
import {
	gymWorkoutPatch,
	mergeGymWorkout,
	sameGymSets,
	type GymWorkoutCopy,
	type MergeSet,
} from './gym_workout_merge.ts';

export type StoredGymWorkout = GymWorkoutCopy & {
	row: { last_modified_at: string; started_at: string };
};

export type GymEditAnswer =
	| { status: 'gone' }
	| { status: 'saved' | 'changed'; copy: StoredGymWorkout };

export interface GymEditServer {
	/// Without `seen` it only reads: `changed` or `gone`.
	save(
		id: string,
		seen: StoredGymWorkout | null,
		patch: JsonObject,
		sets: readonly MergeSet[] | null,
	): Promise<GymEditAnswer>;
	/// Brings a deleted workout back, without its sets if it has to be made
	/// again from `was`.
	bringBack(id: string, was: GymWorkoutCopy['row'] & { started_at: string }): Promise<void>;
}

export interface GymEdit {
	/// What the form or the session last read or wrote, in its own rounding.
	from: GymWorkoutCopy;
	local: GymWorkoutCopy;
	/// The account's version last seen, to save a read.
	seen: StoredGymWorkout | null;
	startedAt: string;
	/// Asked when the workout was deleted on another device meanwhile.
	bringBack: () => boolean;
}

/// Null: it was deleted elsewhere and stays deleted.
export async function saveGymEdit(
	server: GymEditServer,
	id: string,
	edit: GymEdit,
): Promise<{ stored: StoredGymWorkout; keptBoth: boolean; broughtBack: boolean } | null> {
	let seen = edit.seen;
	let broughtBack = false;
	for (let tries = 0; tries < 5; tries++) {
		const next = seen && mergeGymWorkout(edit.from, edit.local, seen);
		const patch = seen && next ? gymWorkoutPatch(seen, next.copy) : {};
		const sets = seen && next && !sameGymSets(seen.sets, next.copy.sets) ? next.copy.sets : null;
		const answer = await server.save(id, seen, patch, sets);
		if (answer.status === 'saved') {
			return { stored: answer.copy, keptBoth: next?.keptBoth ?? false, broughtBack };
		}
		if (answer.status === 'changed') {
			seen = answer.copy;
			continue;
		}
		if (!edit.bringBack()) return null;
		await server.bringBack(id, { ...edit.local.row, started_at: edit.startedAt });
		broughtBack = true;
		seen = null;
	}
	throw new Error('gym workout keeps changing');
}

/// Whether a session deleted on another device is wanted here: once a set was
/// logged after it, not because a forgotten tab saved itself again.
export function sessionStillWanted(from: GymWorkoutCopy, local: GymWorkoutCopy): boolean {
	return !hasSessionDraft(local.row.metadata) || !sameGymSets(from.sets, local.sets);
}
