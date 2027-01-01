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
	type GymSaveSent,
	type GymWorkoutCopy,
	type MergeSet,
} from './gym_workout_merge.ts';
import type { PendingFirstSave } from './pending_first_save.ts';

export type StoredGymWorkout = GymWorkoutCopy & {
	row: { last_modified_at: string; started_at: string };
};

export type GymEditAnswer =
	| { status: 'gone' }
	| {
			status: 'saved' | 'changed';
			copy: StoredGymWorkout;
			/// Which of the saves asked about are stored; absent from a database
			/// that does not note them (decisions § 3533).
			landed?: readonly string[] | null;
	  };

export interface GymEditServer {
	/// Without `seen` it only reads: `changed` or `gone`.
	save(
		id: string,
		seen: StoredGymWorkout | null,
		patch: JsonObject,
		sets: readonly MergeSet[] | null,
		/// This save's own id, and those of the ones with no answer yet.
		saves?: { id: string | null; sent: string[] },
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
		sent: GymSaveSent[];
		keptBoth: boolean;
	} | null;
	/// Every first save sent, oldest first: any one of them may be the one the
	/// account made the workout from, and its id says which (decisions § 3658).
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
	let landed: readonly string[] | null = null;
	let noted = true;
	const ids = () => [...(next ? [] : trail.created), ...sent].flatMap((c) => c.saveId ?? []);
	const over = (was: GymWorkoutCopy | null, mine: GymWorkoutCopy, theirs: GymWorkoutCopy) => {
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
			const read = await server.save(id, null, {}, null, { id: null, sent: ids() });
			if (read.status !== 'gone') {
				held = read.copy;
				landed = read.landed ?? null;
				noted = landed !== null;
			} else if (!edit.bringBack()) {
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
			const made = trail.created.length
				? landedGymCreate(trail.created, held, held.row.last_modified_at, landed)
				: { base: from, unsure: false };
			next = over(made.base, local, held);
			keptBoth ||= made.unsure;
		} else if (!sameVersion(base, held)) {
			const before = sentGymBase(base, sent, held, landed);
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
		const before = sent;
		const earlier = ids();
		const patch = gymWorkoutPatch(held, next);
		const sets = identicalGymSets(held.sets, next.sets) ? null : next.sets;
		let answer: GymEditAnswer | null = null;
		while (!answer) {
			const saveId: string | null = noted ? crypto.randomUUID() : null;
			sent = [...before, { ...next, saveId }];
			trail.out = { local, base, sent, keptBoth };
			try {
				answer = await server.save(id, held, patch, sets, { id: saveId, sent: earlier });
			} catch (e) {
				// A database that notes no ids refused this one unread, so it goes
				// again as a save nobody can ask about.
				if (!saveId || (e as { code?: unknown }).code !== 'PGRST202') throw e;
				noted = false;
			}
		}
		if (answer.status === 'saved') {
			trail.out = null;
			return { stored: answer.copy, keptBoth, broughtBack };
		}
		held = null;
		if (answer.status === 'changed') {
			held = answer.copy;
			landed = answer.landed ?? null;
		}
	}
	throw new Error('gym workout keeps changing');
}

/// Sends a first save under an id of its own, noted in `trail` before it
/// leaves. A database from before those ids refuses it unread, so it goes again
/// without one: noted first, since that one may be stored with its answer lost.
export async function sendGymCreate(
	trail: GymTrail,
	made: GymWorkoutCopy & { at: string },
	send: (saveId: string | null) => Promise<unknown>,
	noted: () => void = () => {},
): Promise<void> {
	const at = trail.created.length;
	for (const saveId of [crypto.randomUUID() as string, null]) {
		trail.created[at] = { ...made, saveId };
		noted();
		try {
			await send(saveId);
			return;
		} catch (e) {
			if (!saveId || (e as { code?: unknown }).code !== 'PGRST202') throw e;
		}
	}
}

/// Whether a session kept for a reload is to be shown: not once it was finished
/// in another tab or on another device. It only reads. With no such workout
/// there it may have been deleted, or its first save never arrived; the account
/// cannot say which, so it is shown and the runner decides (decisions § 3658).
export async function keptSessionOpen(server: Pick<GymEditServer, 'save'>, kept: PendingFirstSave): Promise<boolean> {
	const read = await server.save(kept.id, null, {}, null);
	// A Finish sent from this tab with its answer lost is not someone else's.
	const finishSent = kept.created.some((c) => !hasSessionDraft(c.row.metadata));
	return read.status === 'gone' || finishSent || hasSessionDraft(read.copy.row.metadata);
}

/// Sends the last first save in `trail` again as it was, under the id it had,
/// so that a duplicated tab doing the same finds its own save stored and not
/// another's. One the account refuses is left to the edit that follows, which
/// brings the workout back.
export async function resendFirstSave(
	trail: GymTrail,
	send: (made: GymCreateSent) => Promise<unknown>,
	noted: () => void,
): Promise<void> {
	const at = trail.created.length - 1;
	for (;;) {
		const made = trail.created[at];
		try {
			await send(made);
			return;
		} catch (e) {
			const code = (e as { code?: unknown }).code;
			if (code === 'PGRST116') return;
			if (code !== 'PGRST202' || !made.saveId) throw e;
			trail.created[at] = { ...made, saveId: null };
			noted();
		}
	}
}

/// Older apps stamp the row before they replace its sets.
const sameVersion = (a: StoredGymWorkout, b: StoredGymWorkout) =>
	a.row.last_modified_at === b.row.last_modified_at && identicalGymSets(a.sets, b.sets);

/// Whether a session deleted on another device is wanted here: once a set was
/// logged after it, not because a forgotten tab saved itself again.
export function sessionStillWanted(from: GymWorkoutCopy, local: GymWorkoutCopy): boolean {
	return !hasSessionDraft(local.row.metadata) || !identicalGymSets(from.sets, local.sets);
}
