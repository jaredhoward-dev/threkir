/// A guided session whose first save has no answer yet, kept in this tab until
/// it has one, so a reload takes up that session instead of starting another
/// beside it (decisions § 3658). The tab's own storage, not the browser's: it
/// goes with the tab. Duplicating a tab copies it, so two tabs can hold the
/// same session: both go on as the one workout, and each lays only what was
/// logged in it over what the account has.

import { sessionStore } from '#lib/core/browser_storage.ts';
import type { JsonObject } from '#lib/types.ts';
import { draftSteps, isJsonObject } from './gym_session_draft.ts';
import type { GymCreateSent } from './gym_workout_merge.ts';

export interface PendingFirstSave {
	/// The workout's id, the same on every try.
	id: string;
	title: string | null;
	duration_s: number;
	/// The session as a draft save writes it, whatever the save itself was.
	metadata: JsonObject;
	created: GymCreateSent[];
}

type Store = Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>;
type ListedStore = Store & Pick<Storage, 'length' | 'key'>;

const keyOf = (userId: string, routineId: string) => `gym_first_save_${userId}_${routineId}`;

/// Best effort: with no storage, or a full one, a reload starts over as before.
export function keepFirstSave(
	userId: string,
	routineId: string,
	pending: PendingFirstSave,
	store: Store | null = sessionStore(),
): void {
	try {
		store?.setItem(keyOf(userId, routineId), JSON.stringify(pending));
	} catch (e) {
		console.error('gym session: first save could not be kept for a reload', e);
	}
}

export function dropFirstSave(
	userId: string,
	routineId: string,
	store: Store | null = sessionStore(),
): void {
	try {
		store?.removeItem(keyOf(userId, routineId));
	} catch (e) {
		console.error('gym session: kept first save could not be removed', e);
	}
}

/// Every session kept for a runner, or only the one that is `workoutId`: it was
/// discarded or finished somewhere other than its own page, which knows the
/// workout and not always the routine.
export function dropFirstSaves(
	userId: string,
	workoutId: string | null = null,
	store: ListedStore | null = sessionStore(),
): void {
	try {
		if (!store) return;
		const keys = Array.from({ length: store.length }, (_, i) => store.key(i));
		const own = keyOf(userId, '');
		for (const key of keys) {
			if (!key?.startsWith(own)) continue;
			if (workoutId === null || keptFirstSave(userId, key.slice(own.length), store)?.id === workoutId) {
				store.removeItem(key);
			}
		}
	} catch (e) {
		console.error('gym session: kept first saves could not be removed', e);
	}
}

/// Null when there is none, or it cannot be replayed whole.
export function keptFirstSave(
	userId: string,
	routineId: string,
	store: Store | null = sessionStore(),
): PendingFirstSave | null {
	try {
		const kept: unknown = JSON.parse(store?.getItem(keyOf(userId, routineId)) ?? 'null');
		if (!isJsonObject(kept) || typeof kept.id !== 'string') return null;
		const usable = (c: unknown) =>
			isJsonObject(c) && isJsonObject(c.row) && Array.isArray(c.sets) && typeof c.at === 'string';
		if (!Array.isArray(kept.created) || !kept.created.length || !kept.created.every(usable)) return null;
		return draftSteps(kept.metadata) ? (kept as unknown as PendingFirstSave) : null;
	} catch (e) {
		console.error('gym session: kept first save could not be read', e);
		return null;
	}
}
