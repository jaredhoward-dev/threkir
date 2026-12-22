// The record of every course that is waiting: built and held out by the
// go-live gate, or scouted and never built (issue #1648, decisions § 3098).
// A park's waits are in `catalogue/<region>/<park>/waits.json`; a scouted park
// with no catalogue folder yet has its waits in `unbuilt_parks.json` beside the
// catalogue, because every folder under a region is a built park.
//
// The manifest stays the authority on what a built course fails today: the
// build writes it and `build.mjs --check` compares it byte for byte, so it
// cannot carry what only a person or a job knows (when the wait was written
// down, which issue it came from, a course nobody could build). This record
// carries those, and `reconcileParkWaits` keeps the two in step: every course
// the gate holds has an open entry naming the same checks, and no open entry
// names a course that now loads.

import { MAX_STAGED_REASON_LENGTH, parseRelease } from './catalogue_release.mjs';
import { GATE_CHECKS, MAX_LAPS } from './golive_gate.mjs';

export const WAITS_FILE = 'waits.json';
export const UNBUILT_PARKS_FILE = 'unbuilt_parks.json';
export const RACE_DISTANCES = Object.freeze(Object.keys(MAX_LAPS));

/**
 * @typedef {{ issue?: number, decision?: number }} WaitSource
 * @typedef {{ region: string, slug: string, name: string, osm_boundary: string | null }} UnbuiltPark
 * @typedef {{
 *   id: string,
 *   course: string | null,
 *   race_distance: string | null,
 *   checks: string[],
 *   reason: string,
 *   recorded_at: string,
 *   source: WaitSource,
 *   cleared_at: string | null,
 *   park?: UnbuiltPark,
 * }} CourseWait
 * @typedef {{ slug: string, race_distance?: string, gate_failures?: { check: string, detail: string }[] }} ManifestCourse
 * @typedef {{
 *   park: { slug: string, name: string, osm_boundary?: string },
 *   release: unknown,
 *   gate: { park_failures: { check: string, detail: string }[] },
 *   courses?: ManifestCourse[],
 *   race_courses?: ManifestCourse[],
 * }} WaitsManifest
 * @typedef {{
 *   region: string,
 *   park: string,
 *   park_built: boolean,
 *   park_name: string,
 *   osm_boundary: string | null,
 *   id: string,
 *   state: 'held' | 'unbuilt',
 *   course: string | null,
 *   race_distance: string | null,
 *   checks: string[],
 *   details: string[],
 *   reason: string,
 *   recorded_at: string,
 *   source: WaitSource,
 * }} ListedWait
 */

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const OSM_ELEMENT = /^(way|relation)\/\d+$/;
const PARK_KEYS = ['checks', 'cleared_at', 'course', 'id', 'race_distance', 'reason', 'recorded_at', 'source'];
const UNBUILT_PARK_KEYS = [...PARK_KEYS, 'park'].sort();
const REGION = /^[a-z]{2}(-[a-z0-9]+)?$/;

/**
 * @param {unknown} value
 * @param {string} where
 */
function checkedDate(value, where) {
	if (typeof value !== 'string' || !DATE.test(value) || Number.isNaN(Date.parse(`${value}T00:00:00Z`))) {
		throw new Error(`${where} must be a YYYY-MM-DD date`);
	}
	return value;
}

/**
 * @param {unknown} json
 * @param {string} where
 * @returns {WaitSource}
 */
function checkedSource(json, where) {
	if (typeof json !== 'object' || json === null || Array.isArray(json)) throw new Error(`${where} source must be an object`);
	const source = /** @type {Record<string, unknown>} */ (json);
	const keys = Object.keys(source);
	if (keys.length === 0 || keys.some((k) => k !== 'issue' && k !== 'decision')) {
		throw new Error(`${where} source takes an issue number, a decision number or both`);
	}
	for (const k of keys) {
		if (!Number.isInteger(source[k]) || /** @type {number} */ (source[k]) <= 0) throw new Error(`${where} source ${k} must be a positive whole number`);
	}
	return /** @type {WaitSource} */ (source);
}

/**
 * @param {unknown} json
 * @param {string} where
 * @returns {UnbuiltPark}
 */
function checkedPark(json, where) {
	const park = /** @type {Record<string, unknown>} */ (json ?? {});
	if (typeof json !== 'object' || json === null || Array.isArray(json) || Object.keys(park).sort().join(',') !== 'name,osm_boundary,region,slug') {
		throw new Error(`${where} park takes exactly region, slug, name and osm_boundary`);
	}
	if (typeof park.region !== 'string' || !REGION.test(park.region)) throw new Error(`${where} park region must be a catalogue region folder such as us-va`);
	if (typeof park.slug !== 'string' || !SLUG.test(park.slug)) throw new Error(`${where} park slug is not a slug`);
	if (typeof park.name !== 'string' || park.name.trim().length === 0) throw new Error(`${where} park name is empty`);
	if (park.osm_boundary !== null && (typeof park.osm_boundary !== 'string' || !OSM_ELEMENT.test(park.osm_boundary))) {
		throw new Error(`${where} park osm_boundary must be way/<id>, relation/<id> or null`);
	}
	return { region: park.region, slug: park.slug, name: park.name, osm_boundary: park.osm_boundary };
}

/**
 * A waits file, checked. `scope` is `park` for a park folder's `waits.json`
 * and `unbuilt_park` for `unbuilt_parks.json`, whose entries are all unbuilt
 * and each name the park they were scouted in.
 *
 * @param {string} text
 * @param {string} where names the file in the error
 * @param {'park' | 'unbuilt_park'} scope
 * @returns {CourseWait[]}
 */
export function parseWaits(text, where, scope) {
	/** @type {unknown} */
	const json = JSON.parse(text);
	const file = /** @type {Record<string, unknown>} */ (json ?? {});
	if (typeof json !== 'object' || json === null || Array.isArray(json) || Object.keys(file).join(',') !== 'waits' || !Array.isArray(file.waits)) {
		throw new Error(`${where} must be { "waits": [...] }`);
	}
	if (file.waits.length === 0) throw new Error(`${where} lists no waits: delete the file instead`);
	const expectedKeys = (scope === 'unbuilt_park' ? UNBUILT_PARK_KEYS : PARK_KEYS).join(',');
	/** @type {CourseWait[]} */
	const waits = file.waits.map((w, i) => {
		const entry = /** @type {Record<string, unknown>} */ (w ?? {});
		const at = `${where} wait ${i + 1}`;
		if (typeof w !== 'object' || w === null || Array.isArray(w) || Object.keys(entry).sort().join(',') !== expectedKeys) {
			throw new Error(`${at} takes exactly ${expectedKeys}`);
		}
		if (typeof entry.id !== 'string' || !SLUG.test(entry.id)) throw new Error(`${at} id is not a slug`);
		const named = `${where} wait ${entry.id}`;
		if (entry.course !== null && (typeof entry.course !== 'string' || !SLUG.test(entry.course))) throw new Error(`${named} course must be a course slug, or null while it is unbuilt`);
		if (scope === 'unbuilt_park' && entry.course !== null) throw new Error(`${named} names a built course: a built park's waits go in its own folder`);
		if (entry.course === null) {
			if (typeof entry.race_distance !== 'string' || !RACE_DISTANCES.includes(entry.race_distance)) {
				throw new Error(`${named} race_distance must be one of ${RACE_DISTANCES.join(', ')}`);
			}
			if (entry.cleared_at !== null) throw new Error(`${named} is cleared but names no course: set course to the slug that went live`);
		} else if (entry.race_distance !== null) {
			throw new Error(`${named} race_distance must be null for a built course: the manifest has it`);
		}
		if (!Array.isArray(entry.checks) || entry.checks.length === 0 || new Set(entry.checks).size !== entry.checks.length) {
			throw new Error(`${named} checks must be a non-empty list without repeats`);
		}
		for (const check of entry.checks) {
			if (!GATE_CHECKS.includes(check)) throw new Error(`${named} check ${JSON.stringify(check)} is not one the go-live gate emits (${GATE_CHECKS.join(', ')})`);
		}
		const reason = typeof entry.reason === 'string' ? entry.reason.trim() : '';
		if (reason.length === 0 || reason.length > MAX_STAGED_REASON_LENGTH) throw new Error(`${named} reason must be 1-${MAX_STAGED_REASON_LENGTH} characters`);
		/** @type {CourseWait} */
		const wait = {
			id: entry.id,
			course: entry.course,
			race_distance: /** @type {string | null} */ (entry.race_distance),
			checks: /** @type {string[]} */ (entry.checks),
			reason,
			recorded_at: checkedDate(entry.recorded_at, `${named} recorded_at`),
			source: checkedSource(entry.source, named),
			cleared_at: entry.cleared_at === null ? null : checkedDate(entry.cleared_at, `${named} cleared_at`),
		};
		if (wait.cleared_at !== null && wait.cleared_at < wait.recorded_at) throw new Error(`${named} was cleared before it was recorded`);
		if (scope === 'unbuilt_park') wait.park = checkedPark(entry.park, named);
		return wait;
	});
	if (new Set(waits.map((w) => w.id)).size !== waits.length) throw new Error(`${where} uses an id twice`);
	const courses = waits.flatMap((w) => (w.course === null || w.cleared_at !== null ? [] : [w.course]));
	if (new Set(courses).size !== courses.length) throw new Error(`${where} has two open waits for one course`);
	return waits;
}

/** @param {WaitsManifest} manifest */
function manifestCourses(manifest) {
	return [...(manifest.courses ?? []), ...(manifest.race_courses ?? [])];
}

/**
 * The courses of a manifest the release sync does not load, each with the
 * checks that keep it out: a held course's own failures, and in a staged park
 * every course, with the park-wide failures on one that fails nothing itself.
 *
 * @param {WaitsManifest} manifest
 * @param {string} where
 * @returns {Map<string, { race_distance: string | null, checks: string[], details: string[] }>}
 */
export function waitingCourses(manifest, where) {
	const release = parseRelease(manifest.release, where);
	const held = new Set(release.status === 'live' ? (release.held ?? []).map((h) => h.course) : []);
	/** @type {Map<string, { race_distance: string | null, checks: string[], details: string[] }>} */
	const out = new Map();
	for (const course of manifestCourses(manifest)) {
		if (release.status === 'live' && !held.has(course.slug)) continue;
		const own = course.gate_failures ?? [];
		const failures = own.length > 0 ? own : manifest.gate.park_failures;
		out.set(course.slug, {
			race_distance: course.race_distance ?? null,
			checks: [...new Set(failures.map((f) => f.check))],
			details: failures.map((f) => `${f.check}: ${f.detail}`),
		});
	}
	return out;
}

/**
 * Where a park's record and its manifest disagree; empty when they are in
 * step.
 *
 * @param {CourseWait[]} waits the park's `waits.json`, or none when it has no file
 * @param {WaitsManifest} manifest
 * @param {string} where
 * @returns {string[]}
 */
export function reconcileParkWaits(waits, manifest, where) {
	/** @type {string[]} */
	const problems = [];
	const waiting = waitingCourses(manifest, where);
	const built = new Set(manifestCourses(manifest).map((c) => c.slug));
	const open = waits.filter((w) => w.cleared_at === null);
	for (const [slug, course] of waiting) {
		if (!open.some((w) => w.course === slug)) {
			problems.push(`${where}: ${slug} is held by the gate (${course.checks.join(', ')}) and has no open entry in ${WAITS_FILE}`);
		}
	}
	for (const wait of waits) {
		if (wait.course === null) {
			if (built.has(wait.id)) problems.push(`${where}: wait ${wait.id} is recorded as unbuilt and the manifest has that course: set its course`);
			continue;
		}
		if (!built.has(wait.course)) {
			problems.push(`${where}: wait ${wait.id} names ${wait.course}, which the manifest does not have`);
			continue;
		}
		const course = waiting.get(wait.course);
		if (wait.cleared_at !== null) {
			if (course !== undefined) problems.push(`${where}: wait ${wait.id} is cleared and ${wait.course} is still held (${course.checks.join(', ')})`);
			continue;
		}
		if (course === undefined) {
			problems.push(`${where}: wait ${wait.id} is open and ${wait.course} is now live: set its cleared_at`);
		} else if ([...wait.checks].sort().join(',') !== [...course.checks].sort().join(',')) {
			problems.push(`${where}: wait ${wait.id} records ${wait.checks.join(', ')} and the manifest holds ${wait.course} on ${course.checks.join(', ')}`);
		}
	}
	return problems;
}

/**
 * Every open wait of one park, as the scheduled job reads it. Call after
 * `reconcileParkWaits` returns nothing.
 *
 * @param {string} region
 * @param {string} park the park's folder name
 * @param {CourseWait[]} waits
 * @param {WaitsManifest} manifest
 * @returns {ListedWait[]}
 */
export function listParkWaits(region, park, waits, manifest) {
	const waiting = waitingCourses(manifest, `${region}/${park}`);
	return waits
		.filter((w) => w.cleared_at === null)
		.map((w) => {
			const course = w.course === null ? undefined : waiting.get(w.course);
			return {
				region,
				park,
				park_built: true,
				park_name: manifest.park.name,
				osm_boundary: manifest.park.osm_boundary ?? null,
				id: w.id,
				state: /** @type {'held' | 'unbuilt'} */ (w.course === null ? 'unbuilt' : 'held'),
				course: w.course,
				race_distance: course?.race_distance ?? w.race_distance,
				checks: w.checks,
				details: course?.details ?? [],
				reason: w.reason,
				recorded_at: w.recorded_at,
				source: w.source,
			};
		});
}

/**
 * The waits of scouted parks that have no catalogue folder.
 *
 * @param {CourseWait[]} waits `unbuilt_parks.json`
 * @returns {ListedWait[]}
 */
export function listUnbuiltParkWaits(waits) {
	return waits.map((w) => {
		const park = /** @type {UnbuiltPark} */ (w.park);
		return {
			region: park.region,
			park: park.slug,
			park_built: false,
			park_name: park.name,
			osm_boundary: park.osm_boundary,
			id: w.id,
			state: /** @type {const} */ ('unbuilt'),
			course: null,
			race_distance: w.race_distance,
			checks: w.checks,
			details: [],
			reason: w.reason,
			recorded_at: w.recorded_at,
			source: w.source,
		};
	});
}
