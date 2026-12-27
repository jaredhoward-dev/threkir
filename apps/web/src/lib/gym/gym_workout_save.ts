/// Saves an edit of a logged gym workout over the version it was made on
/// (decisions § 3420). When the account holds another, made on another device,
/// only what changed here is laid over it and that is sent, checked the same
/// way. The phone's half is `LocalGymStore`'s push.

import type { JsonObject } from '#lib/types.ts';
import { hasSessionDraft } from './gym_session_draft.ts';
import {
	gymWorkoutPatch,
	identicalGymSets,
	identicalGymWorkout,
	landedGymCreate,
	mergeGymWorkout,
	sentGymBase,
	takesFromGymSets,
	type GymCreateSent,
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
	/// Unused after a first save, which `trail.created` holds.
	from: GymWorkoutCopy;
	local: GymWorkoutCopy;
	/// The account's version last seen, to save a read.
	seen: StoredGymWorkout | null;
	trail: GymTrail;
	startedAt: string;
	/// Asked when the workout was deleted on another device meanwhile.
	bringBack: () => boolean;
}

/// A save sent with no answer yet. The caller keeps one per workout, so that a
/// save sent again knows what the one before may have stored.
export interface GymTrail {
	out: {
		/// The caller's values when it was sent.
		local: GymWorkoutCopy;
		base: StoredGymWorkout;
		sent: GymWorkoutCopy[];
		keptBoth: boolean;
	} | null;
	/// Every first save sent, oldest first: any one of them may be the one the
	/// account made the workout from.
	created: GymCreateSent[];
}

/// Null: it was deleted elsewhere and stays deleted.
export async function saveGymEdit(
	server: GymEditServer,
	id: string,
	edit: GymEdit,
): Promise<{ stored: StoredGymWorkout; keptBoth: boolean; broughtBack: boolean } | null> {
	const { from, local, trail } = edit;
	let base = trail.out?.base ?? edit.seen;
	let sent = trail.out?.sent ?? [];
	let keptBoth = trail.out?.keptBoth ?? false;
	let broughtBack = false;
	const over = (was: GymWorkoutCopy, mine: GymWorkoutCopy, theirs: GymWorkoutCopy) => {
		const merged = mergeGymWorkout(was, mine, theirs);
		keptBoth ||= merged.keptBoth;
		return merged.copy;
	};
	let next = trail.out
		? over(trail.out.local, local, trail.out.sent.at(-1)!)
		: base && over(from, local, base);
	// Read first when a save may have landed, or when this one takes a set away:
	// were its answer lost, a set another device logs like it could not be told
	// from the one taken.
	let held = sent.length || (base && next && takesFromGymSets(base.sets, next.sets)) ? null : base;
	for (let tries = 0; tries < 8; tries++) {
		if (!held) {
			const read = await server.save(id, null, {}, null);
			if (read.status !== 'gone') held = read.copy;
			else if (!edit.bringBack()) {
				trail.out = null;
				return null;
			} else {
				await server.bringBack(id, { ...local.row, started_at: edit.startedAt });
				broughtBack = true;
				continue;
			}
		}
		// Nothing stored since the last one went out: it may still arrive.
		const awaited = sent.length > 0 && base?.row.last_modified_at === held.row.last_modified_at;
		if (!base || !next) {
			const made = trail.created.length ? landedGymCreate(trail.created, held, held.row.last_modified_at) : null;
			next = over(made?.base ?? from, local, held);
			keptBoth ||= made?.unsure ?? false;
		} else if (!sameVersion(base, held)) {
			const before = sentGymBase(base, sent, held);
			next = over(before.base, next, held);
			keptBoth ||= before.unsure;
			sent = [];
		}
		base = held;
		// One still on its way would undo this, so the version is moved past it
		// even when the account already matches.
		if (!awaited && identicalGymWorkout(held, next)) {
			trail.out = null;
			return { stored: held, keptBoth, broughtBack };
		}
		sent = [...sent, next];
		trail.out = { local, base, sent, keptBoth };
		const answer: GymEditAnswer = await server.save(
			id,
			held,
			gymWorkoutPatch(held, next),
			identicalGymSets(held.sets, next.sets) ? null : next.sets,
		);
		if (answer.status === 'saved') {
			trail.out = null;
			return { stored: answer.copy, keptBoth, broughtBack };
		}
		held = answer.status === 'changed' ? answer.copy : null;
	}
	throw new Error('gym workout keeps changing');
}

/// Older apps stamp the row before they replace its sets.
const sameVersion = (a: StoredGymWorkout, b: StoredGymWorkout) =>
	a.row.last_modified_at === b.row.last_modified_at && identicalGymSets(a.sets, b.sets);

/// Whether a session deleted on another device is wanted here: once a set was
/// logged after it, not because a forgotten tab saved itself again.
export function sessionStillWanted(from: GymWorkoutCopy, local: GymWorkoutCopy): boolean {
	return !hasSessionDraft(local.row.metadata) || !identicalGymSets(from.sets, local.sets);
}
