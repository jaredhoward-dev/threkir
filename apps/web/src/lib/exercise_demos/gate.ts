/**
 * What the exercise demonstrations gate answers once a read has come back
 * (docs/features/exercise_demos.md § The gate), and the one thing a browser
 * remembers about it.
 *
 * The content ships with the app, so the figure should still show with no
 * connection. The last answer the server gave a signed-in user is kept under
 * that user's own key and used only when a later read fails. Nothing is
 * stored as on unless the server said so for that user, a server "off"
 * removes it, and no user reads another's key. Signed out, nothing is kept.
 * Storage that cannot be reached means no memory: a failed read is off.
 */

export type GateRead = { ok: true; enabled: boolean } | { ok: false };

export type GateStore = Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>;

const KEY_PREFIX = 'run_app.exercise_demos_gate_v1';
const STORED_ON = '1';

export function exerciseDemosGateKey(userId: string): string {
	return `${KEY_PREFIX}:${userId}`;
}

export function settleExerciseDemosGate(read: GateRead, userId: string | null, store: GateStore | null): boolean {
	if (!userId || !store) return read.ok && read.enabled;
	const key = exerciseDemosGateKey(userId);
	try {
		if (!read.ok) return store.getItem(key) === STORED_ON;
		if (read.enabled) store.setItem(key, STORED_ON);
		else store.removeItem(key);
	} catch {
		return read.ok && read.enabled;
	}
	return read.enabled;
}
