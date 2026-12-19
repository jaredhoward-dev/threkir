import type { SessionItemKind } from './session_steps';

/// The editor rows a save keeps: a named move, or a rest whatever its name.
/// A rest needs none: an empty name reads as the localized "Rest" on every
/// read path (`sessionStepName`, the mobile twin, the connector), so dropping
/// an unnamed rest would silently delete the step the author added.
export function savableSessionItems<T extends { movement_name: string; kind: SessionItemKind }>(
	items: T[]
): T[] {
	return items.filter((it) => it.kind === 'rest' || it.movement_name.trim() !== '');
}
