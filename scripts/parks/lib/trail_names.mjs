// The names of the ways a course walks (issue #1647, decisions § DEC-CLOSURES),
// so the closures sweep can tell which courses an alert about a named trail
// touches. Read from the OSM `name` tags of the ways the traced line really
// uses, never from the spec's list: a listed way the trace prunes is not
// walked, and its closure closes nothing here.
//
// The names are stored as OSM writes them. What makes one specific enough to
// match an alert is the sweep's rule (park-closures-sweep/trails.ts), so a
// change to it needs no catalogue rebuild.

import { walkedWays } from './course_geometry.mjs';

export const MAX_TRAIL_NAMES = 60;
export const MAX_TRAIL_NAME_LENGTH = 120;

/**
 * @param {number[]} sequence the course's traced nodes
 * @param {import('./course_geometry.mjs').SnapshotWay[]} ways
 * @returns {string[]} each name once, sorted
 */
export function walkedTrailNames(sequence, ways) {
	/** @type {Set<string>} */
	const names = new Set();
	for (const way of walkedWays(sequence, ways)) {
		const name = (way.tags?.name ?? '').replace(/\s+/g, ' ').trim();
		if (name !== '') names.add(name);
	}
	return [...names].sort();
}

/**
 * Why `names` cannot be loaded, or null when they can.
 *
 * @param {unknown} names
 * @returns {string | null}
 */
export function trailNamesRefusal(names) {
	if (!Array.isArray(names)) return 'must be a list';
	if (names.length > MAX_TRAIL_NAMES) return `holds more than ${MAX_TRAIL_NAMES} names`;
	if (new Set(names).size !== names.length) return 'holds a name twice';
	const bad = names.find((n) => typeof n !== 'string' || n === '' || n !== n.trim() || n.length > MAX_TRAIL_NAME_LENGTH);
	return bad === undefined ? null : `holds ${JSON.stringify(bad)}, which is not a trimmed name of 1-${MAX_TRAIL_NAME_LENGTH} characters`;
}
