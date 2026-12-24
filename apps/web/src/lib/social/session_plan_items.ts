import type { Translate } from './session_step_label';
import { MAX_SESSION_REPEATS, type SessionItemKind, type SessionSideOrder } from './session_steps';

/// The editor rows a save keeps: a named move, or a rest whatever its name.
/// A rest needs none: an empty name reads as the localized "Rest" on every
/// read path (`sessionStepName`, the mobile twin, the connector), so dropping
/// an unnamed rest would silently delete the step the author added.
export function savableSessionItems<T extends { movement_name: string; kind: SessionItemKind }>(
	items: T[]
): T[] {
	return items.filter((it) => it.kind === 'rest' || it.movement_name.trim() !== '');
}

export const MAX_SESSION_REPEAT_REST_S = 600;

/// What the editor's three repeat fields save, inside the database's limits:
/// 1 to 20 times, a rest of 1 to 600 s or none. A rest item is done once, and
/// a movement done once has nothing to rest between.
export function sessionRepeatFields(it: {
	kind: SessionItemKind;
	repeats: number | string | null | undefined;
	rest_s: number | string | null | undefined;
	side_order: SessionSideOrder;
}): { repeats: number; rest_s: number | null; side_order: SessionSideOrder } {
	if (it.kind === 'rest') return { repeats: 1, rest_s: null, side_order: it.side_order };
	const times = Math.floor(Number(it.repeats));
	const repeats = Number.isFinite(times) ? Math.min(Math.max(times, 1), MAX_SESSION_REPEATS) : 1;
	const rest = Number.parseInt(String(it.rest_s ?? ''), 10);
	const rest_s =
		repeats > 1 && Number.isFinite(rest) && rest >= 1
			? Math.min(rest, MAX_SESSION_REPEAT_REST_S)
			: null;
	return { repeats, rest_s, side_order: it.side_order };
}

/// A movement's repeats in words, for the plan page and the share page:
/// "3 times, 10 s rest · left then right each time". Empty for a movement
/// done once, whose amount already says everything.
export function sessionRepeatLine(
	t: Translate,
	item: {
		kind: SessionItemKind;
		per_side: boolean;
		repeats: number;
		rest_s: number | null;
		side_order: SessionSideOrder;
	}
): string {
	const { repeats, rest_s } = sessionRepeatFields(item);
	if (repeats <= 1) return '';
	const parts = [
		rest_s === null
			? t('session.repeatTimes', { n: repeats })
			: t('session.repeatTimesRest', { n: repeats, seconds: rest_s })
	];
	if (item.per_side) {
		parts.push(
			t(item.side_order === 'halfway' ? 'session.repeatHalfway' : 'session.repeatAlternate')
		);
	}
	return parts.join(' · ');
}
