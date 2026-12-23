// The official content catalogue (issue #1190, decisions § 2446): what a
// committed item under scripts/official/catalogue/ may say, and the stage SQL
// that loads the whole catalogue through `private.load_official_catalogue` on
// every backend release. Pure: ../sync.mjs reads the files and
// scripts/prod_sync/ holds the connection.
//
// The checks mirror the database's CHECK constraints and enums, so a bad item
// fails the PR rather than the release. The set-shaped lists below are rails
// of apps/web/scripts/check_constraint_unions.mjs, and the three Postgres
// enums are compared with database.types.ts by this module's tests.
//
// Park collections (issue #1586, decisions § 2890) are the one kind with a
// loader of its own, `private.load_park_collections`, which the stage calls
// first: a collection is not published by the club, and a later kind may name
// one.

import { PARK_AGENCIES, PARK_DESIGNATIONS, PARK_KINDS, unitsMissingName } from '../../parks/lib/catalogue_payload.mjs';

/** @typedef {{ clubSlug: string, clubId: string }} Publisher */
/**
 * @typedef {{
 *   plans: any[],
 *   gym_routines: any[],
 *   park_collections: any[],
 *   challenges: any[],
 *   race_courses: any[],
 * }} Catalogue
 */
/**
 * A live catalogue park as a collection's rule reads it: the payload's park,
 * and the length of each course the sync loads.
 *
 * @typedef {{
 *   slug: string, agency: string, kind: string, region_code: string, nps_park_code: string | null,
 *   designation: string | null, unit_name: string | null, course_distances_m: number[],
 * }} CataloguePark
 */

/** In load order: a kind loads after every kind it may name. */
export const KINDS = /** @type {const} */ (['plans', 'gym_routines', 'park_collections', 'challenges', 'race_courses']);

export const GOAL_EVENTS = ['distance_5k', 'distance_10k', 'distance_half', 'distance_full', 'custom'];
export const PLAN_PHASES = ['base', 'build', 'peak', 'taper', 'race', 'graduation'];
export const PLAN_WEEK_ADVICE = ['step_back'];
export const PLAN_WORKOUT_ADVICE = ['back_to_back'];
export const WORKOUT_KINDS = ['easy', 'long', 'recovery', 'tempo', 'interval', 'marathon_pace', 'race', 'rest', 'walk_run'];
export const PLAN_SOURCES = ['generated', 'imported', 'manual'];
export const PERIODISATIONS = ['none', 'linear', 'block', 'conjugate'];
export const MODALITIES = ['weight_reps', 'time', 'distance', 'bodyweight_reps'];
export const PROGRESSIONS = ['none', 'linear', 'double_progression', 'five_by_five', 'percent_cycle', 'rpe_autoreg'];
export const SET_TYPES = ['warmup', 'working', 'dropset', 'amrap', 'failure', 'backoff'];
export const CHALLENGE_METRICS = ['distance', 'duration', 'vert', 'activity_count', 'streak_days', 'park_courses', 'parks'];
export const CHALLENGE_ACTIVITY_TYPES = ['run', 'walk', 'hike', 'cycle', 'stroller'];
export const RECURRENCES = ['monthly', 'yearly'];
export const ROUTE_SURFACES = ['road', 'trail', 'mixed'];
export const RACE_PROVIDERS = ['runsignup', 'manual', 'chronotrack', 'raceresult', 'ultrasignup'];

/** The rule columns of `park_collections`, each with the vocabulary its values come from (null: checked by shape). */
const COLLECTION_RULES = /** @type {const} */ ({
	rule_agencies: PARK_AGENCIES,
	rule_kinds: PARK_KINDS,
	rule_region_codes: null,
	rule_designations: PARK_DESIGNATIONS,
	rule_park_slugs: null,
});
/** The slug the clients route the list a device computes under; `park_collections_slug_chk` refuses it too. */
export const RESERVED_COLLECTION_SLUG = 'near-you';
/** A checklist of fewer units is not a collection, and its badge ladder has no rungs. */
export const MIN_COLLECTION_UNITS = 3;

/** The shortest window a recurrence can have, in days, which caps a streak goal. */
const SHORTEST_WINDOW_DAYS = { monthly: 28, yearly: 365 };

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;
/** ISO 3166-2, as `challenges_park_region_code_ck` and `parks.region_code` hold it. */
const REGION_CODE = /^[A-Z]{2}-[A-Z0-9]{1,3}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The columns the stage's result set carries, in order. */
export const SYNC_COLUMNS = ['kind', 'slug', 'action', 'target_id', 'published_by'];

class CatalogueError extends Error {}

/**
 * @param {string} where
 * @param {string} message
 * @returns {never}
 */
function fail(where, message) {
	throw new CatalogueError(`${where}: ${message}`);
}

/**
 * @param {string} where
 * @param {any} obj
 * @param {string[]} required
 * @param {string[]} optional
 */
function keys(where, obj, required, optional = []) {
	if (!obj || typeof obj !== 'object' || Array.isArray(obj)) fail(where, 'must be an object');
	for (const k of required) if (!(k in obj)) fail(where, `is missing ${k}`);
	const known = new Set([...required, ...optional]);
	for (const k of Object.keys(obj)) if (!known.has(k)) fail(where, `has an unknown key ${k}`);
}

/** @param {string} where @param {any} v @param {number} min @param {number} max */
function text(where, v, min, max) {
	if (typeof v !== 'string' || v.trim().length < min || v.length > max) {
		fail(where, `must be text of ${min} to ${max} characters`);
	}
}

/** @param {string} where @param {any} v @param {number} max */
function optionalText(where, v, max) {
	if (v === null || v === undefined) return;
	text(where, v, 0, max);
}

/** @param {string} where @param {any} v @param {number} min @param {number} [max] */
function int(where, v, min, max = Number.MAX_SAFE_INTEGER) {
	if (!Number.isInteger(v) || v < min || v > max) fail(where, `must be a whole number from ${min} to ${max}`);
}

/** @param {string} where @param {any} v @param {number} min @param {number} [max] */
function optionalInt(where, v, min, max) {
	if (v === null || v === undefined) return;
	int(where, v, min, max);
}

/** @param {string} where @param {any} v @param {number} min @param {number} [max] */
function optionalNumber(where, v, min, max = Number.MAX_VALUE) {
	if (v === null || v === undefined) return;
	if (typeof v !== 'number' || !Number.isFinite(v) || v < min || v > max) {
		fail(where, `must be a number from ${min} to ${max}`);
	}
}

/** @param {string} where @param {any} v @param {readonly string[]} allowed */
function oneOf(where, v, allowed) {
	if (!allowed.includes(v)) fail(where, `must be one of ${allowed.join(', ')}, got ${JSON.stringify(v)}`);
}

/** @param {string} where @param {any} slug */
function slugOf(where, slug) {
	if (typeof slug !== 'string' || !SLUG.test(slug) || slug.length > 100) {
		fail(where, `slug ${JSON.stringify(slug)} is not a lowercase slug of at most 100 characters`);
	}
}

/** @param {string} where @param {any} min @param {any} max */
function ordered(where, min, max) {
	if (min !== null && min !== undefined && max !== null && max !== undefined && min > max) {
		fail(where, 'has a minimum above its maximum');
	}
}

/**
 * A library plan: its design only. The library drops paces, notes, race names
 * and HR targets on every copy (decisions § 2340), so an item that carries
 * one is refused rather than silently thinned.
 *
 * @param {any} plan
 */
export function checkPlan(plan) {
	const where = `plan ${plan?.slug ?? '?'}`;
	keys(where, plan, ['slug', 'name', 'goal_event', 'goal_distance_m', 'days_per_week', 'end_day', 'weeks'], [
		'source',
		'preset',
	]);
	slugOf(where, plan.slug);
	text(`${where} name`, plan.name, 1, 120);
	oneOf(`${where} goal_event`, plan.goal_event, GOAL_EVENTS);
	optionalNumber(`${where} goal_distance_m`, plan.goal_distance_m, 1);
	if (plan.goal_distance_m == null) fail(where, 'needs a goal_distance_m');
	int(`${where} days_per_week`, plan.days_per_week, 2, 7);
	if (plan.source !== undefined) oneOf(`${where} source`, plan.source, PLAN_SOURCES);
	int(`${where} end_day`, plan.end_day, 0);
	if (!Array.isArray(plan.weeks) || plan.weeks.length === 0) fail(where, 'needs at least one week');
	const weekIndexes = new Set();
	const days = new Set();
	const longDays = new Set();
	/** @type {[string, any][]} */
	const firstOfTwo = [];
	for (const week of plan.weeks) {
		const w = `${where} week ${week?.week_index ?? '?'}`;
		keys(w, week, ['week_index', 'phase', 'workouts'], ['target_volume_m', 'advice']);
		int(`${w} week_index`, week.week_index, 0, 32767);
		if (weekIndexes.has(week.week_index)) fail(w, 'repeats a week_index');
		weekIndexes.add(week.week_index);
		oneOf(`${w} phase`, week.phase, PLAN_PHASES);
		optionalNumber(`${w} target_volume_m`, week.target_volume_m, 0);
		if (week.advice !== undefined) oneOf(`${w} advice`, week.advice, PLAN_WEEK_ADVICE);
		if (!Array.isArray(week.workouts)) fail(w, 'needs a workouts list');
		for (const wo of week.workouts) {
			const o = `${w} day ${wo?.day ?? '?'}`;
			keys(o, wo, ['day', 'kind'], [
				'target_distance_m',
				'target_duration_seconds',
				'pace_zone',
				'structure',
				'target_rpe_min',
				'target_rpe_max',
				'advice',
			]);
			int(`${o} day`, wo.day, 0, plan.end_day);
			if (days.has(wo.day)) fail(o, 'is a second workout on one day');
			days.add(wo.day);
			oneOf(`${o} kind`, wo.kind, WORKOUT_KINDS);
			optionalNumber(`${o} target_distance_m`, wo.target_distance_m, 0);
			optionalInt(`${o} target_duration_seconds`, wo.target_duration_seconds, 0);
			if (wo.target_distance_m != null && wo.target_duration_seconds != null) {
				fail(o, 'sets a duration beside a distance, which the library drops (they make a pace)');
			}
			optionalText(`${o} pace_zone`, wo.pace_zone, 40);
			optionalInt(`${o} target_rpe_min`, wo.target_rpe_min, 1, 10);
			optionalInt(`${o} target_rpe_max`, wo.target_rpe_max, 1, 10);
			ordered(`${o} rpe`, wo.target_rpe_min, wo.target_rpe_max);
			if (wo.advice !== undefined) oneOf(`${o} advice`, wo.advice, PLAN_WORKOUT_ADVICE);
			if (wo.kind === 'long') longDays.add(wo.day);
			if (wo.advice === 'back_to_back') firstOfTwo.push([o, wo]);
			if (wo.kind === 'rest' && (wo.target_rpe_min != null || wo.target_rpe_max != null)) {
				fail(o, 'is a rest day with an effort target');
			}
			if (wo.structure != null && JSON.stringify(wo.structure).includes('"pace_sec_per_km"')) {
				fail(o, 'carries an absolute pace in its structure, which the library drops');
			}
		}
	}
	for (const [o, wo] of firstOfTwo) {
		if (wo.kind !== 'long' || !longDays.has(wo.day + 1)) {
			fail(o, 'is marked back_to_back without a long run that day and the next, which the database clears');
		}
	}
}

/** @param {any} routine */
export function checkRoutine(routine) {
	const where = `gym routine ${routine?.slug ?? '?'}`;
	keys(where, routine, ['slug', 'title', 'exercises'], ['notes', 'periodisation']);
	slugOf(where, routine.slug);
	text(`${where} title`, routine.title, 1, 120);
	optionalText(`${where} notes`, routine.notes, 1000);
	if (routine.periodisation !== undefined) oneOf(`${where} periodisation`, routine.periodisation, PERIODISATIONS);
	if (!Array.isArray(routine.exercises) || routine.exercises.length === 0) fail(where, 'needs at least one exercise');
	for (const [i, ex] of routine.exercises.entries()) {
		const e = `${where} exercise ${i + 1}`;
		keys(e, ex, ['name', 'modality', 'sets'], [
			'notes',
			'progression',
			'progression_params',
			'superset_group',
			'superset_order',
		]);
		text(`${e} name`, ex.name, 1, 120);
		oneOf(`${e} modality`, ex.modality, MODALITIES);
		if (ex.progression !== undefined) oneOf(`${e} progression`, ex.progression, PROGRESSIONS);
		optionalText(`${e} notes`, ex.notes, 500);
		if ((ex.superset_group == null) !== (ex.superset_order == null)) {
			fail(e, 'sets one of superset_group and superset_order without the other');
		}
		optionalInt(`${e} superset_order`, ex.superset_order, 0);
		if (!Array.isArray(ex.sets) || ex.sets.length === 0) fail(e, 'needs at least one set');
		for (const [j, set] of ex.sets.entries()) {
			const s = `${e} set ${j + 1}`;
			keys(s, set, [], [
				'set_type',
				'target_reps_min',
				'target_reps_max',
				'target_weight_kg',
				'target_percent_1rm',
				'target_rpe',
				'rest_s',
				'tempo',
				'target_duration_s',
				'target_distance_m',
			]);
			if (set.set_type !== undefined) oneOf(`${s} set_type`, set.set_type, SET_TYPES);
			optionalInt(`${s} target_reps_min`, set.target_reps_min, 0);
			optionalInt(`${s} target_reps_max`, set.target_reps_max, 0);
			ordered(`${s} reps`, set.target_reps_min, set.target_reps_max);
			optionalNumber(`${s} target_weight_kg`, set.target_weight_kg, 0, 99999.99);
			optionalNumber(`${s} target_percent_1rm`, set.target_percent_1rm, 0.01, 200);
			if (set.target_weight_kg != null && set.target_percent_1rm != null) fail(s, 'sets both a weight and a %1RM');
			optionalNumber(`${s} target_rpe`, set.target_rpe, 0, 10);
			optionalInt(`${s} rest_s`, set.rest_s, 0, 3600);
			if (set.tempo != null && !/^[0-9X]{3,4}$/.test(set.tempo)) fail(s, 'has a tempo that is not 3 or 4 of 0-9 / X');
			optionalInt(`${s} target_duration_s`, set.target_duration_s, 0);
			optionalNumber(`${s} target_distance_m`, set.target_distance_m, 0);
		}
	}
}

/** @param {any} challenge */
export function checkChallenge(challenge) {
	const where = `challenge ${challenge?.slug ?? '?'}`;
	keys(where, challenge, ['slug', 'recurrence', 'title', 'metric', 'goal_value'], [
		'description',
		'activity_type',
		'park_region_code',
		'park_collection_slug',
	]);
	slugOf(where, challenge.slug);
	oneOf(`${where} recurrence`, challenge.recurrence, RECURRENCES);
	if (typeof challenge.title !== 'string' || !challenge.title.includes('{period}')) {
		fail(where, 'title must name its {period}, so each board says which month or year it is');
	}
	const longest = challenge.title.replace('{period}', 'September 2027');
	text(`${where} title`, longest, 1, 120);
	optionalText(`${where} description`, challenge.description, 2000);
	oneOf(`${where} metric`, challenge.metric, CHALLENGE_METRICS);
	const parkMetric = challenge.metric === 'park_courses' || challenge.metric === 'parks';
	if (!parkMetric) {
		if (challenge.park_region_code !== undefined) fail(where, 'only a park_courses or parks board takes a park_region_code');
		if (challenge.park_collection_slug !== undefined) fail(where, 'only a park_courses or parks board takes a park_collection_slug');
	}
	if (challenge.park_region_code !== undefined && (typeof challenge.park_region_code !== 'string' || !REGION_CODE.test(challenge.park_region_code))) {
		fail(where, 'park_region_code must be an ISO 3166-2 code such as US-VA');
	}
	if (challenge.park_collection_slug !== undefined) slugOf(`${where} park_collection_slug`, challenge.park_collection_slug);
	if (challenge.metric === 'park_courses' && challenge.park_region_code === undefined && challenge.park_collection_slug === undefined) {
		fail(where, 'a park_courses board needs a park_region_code (an ISO 3166-2 code such as US-VA) or a park_collection_slug');
	}
	optionalNumber(`${where} goal_value`, challenge.goal_value, Number.MIN_VALUE);
	if (challenge.goal_value == null) fail(where, 'needs a goal_value, so a runner can finish it');
	if (challenge.metric === 'streak_days') {
		const cap = SHORTEST_WINDOW_DAYS[/** @type {'monthly' | 'yearly'} */ (challenge.recurrence)];
		if (challenge.goal_value > cap) fail(where, `streak goal ${challenge.goal_value} is longer than its shortest window (${cap} days)`);
	}
	if (challenge.activity_type != null) oneOf(`${where} activity_type`, challenge.activity_type, CHALLENGE_ACTIVITY_TYPES);
}

/**
 * A race course traced from the race's published map. Loaded only while the
 * `official_race_courses` flag is on; the geometry must be the reviewed
 * trace, never a placeholder.
 *
 * @param {any} course
 */
export function checkRaceCourse(course) {
	const where = `race course ${course?.slug ?? '?'}`;
	keys(where, course, ['slug', 'name', 'description', 'source_ref', 'distance_m', 'waypoints'], [
		'listing',
		'listing_id',
		'surface',
		'elevation_m',
	]);
	slugOf(where, course.slug);
	text(`${where} name`, course.name, 1, 120);
	text(`${where} description`, course.description, 1, 2000);
	if (typeof course.source_ref !== 'string' || !/^https:\/\/\S+$/.test(course.source_ref)) {
		fail(where, 'source_ref must be the https URL of the published course map it was traced from');
	}
	if (('listing' in course) === ('listing_id' in course)) fail(where, 'needs exactly one of listing and listing_id');
	if ('listing_id' in course && (typeof course.listing_id !== 'string' || !UUID.test(course.listing_id))) {
		fail(where, 'listing_id must be a uuid');
	}
	if ('listing' in course) {
		keys(`${where} listing`, course.listing, ['provider', 'provider_race_id']);
		oneOf(`${where} listing provider`, course.listing.provider, RACE_PROVIDERS);
		text(`${where} listing provider_race_id`, course.listing.provider_race_id, 1, 200);
	}
	if (course.surface !== undefined) oneOf(`${where} surface`, course.surface, ROUTE_SURFACES);
	optionalNumber(`${where} distance_m`, course.distance_m, 1);
	optionalNumber(`${where} elevation_m`, course.elevation_m, 0);
	if (!Array.isArray(course.waypoints) || course.waypoints.length < 2) fail(where, 'needs at least two waypoints');
	for (const [i, p] of course.waypoints.entries()) {
		keys(`${where} waypoint ${i + 1}`, p, ['lat', 'lng'], ['ele']);
		optionalNumber(`${where} waypoint ${i + 1} lat`, p.lat, -90, 90);
		optionalNumber(`${where} waypoint ${i + 1} lng`, p.lng, -180, 180);
	}
}

/**
 * Whether a park satisfies every rule a collection sets: the JavaScript copy
 * of `private.park_in_collection` (20280128100000), over live catalogue parks.
 *
 * @param {any} collection
 * @param {CataloguePark} park
 */
export function parkInCollection(collection, park) {
	/** @param {string} rule @param {string | null} value */
	const allows = (rule, value) => collection[rule] == null || (value !== null && collection[rule].includes(value));
	return (
		allows('rule_agencies', park.agency) &&
		allows('rule_kinds', park.kind) &&
		allows('rule_region_codes', park.region_code) &&
		allows('rule_designations', park.designation) &&
		allows('rule_park_slugs', park.slug)
	);
}

/**
 * The units of a collection and the parks of each: a park is a member when
 * the rule names it and one of its courses is inside the distance window, as
 * `private.park_collection_courses` decides it. The park id the database keys
 * a unit without an NPS park code by is not known here, so its slug stands in.
 *
 * @param {any} collection
 * @param {CataloguePark[]} parks
 * @returns {Map<string, CataloguePark[]>}
 */
export function collectionUnits(collection, parks) {
	const min = collection.min_course_distance_m ?? 0;
	const max = collection.max_course_distance_m ?? Infinity;
	/** @type {Map<string, CataloguePark[]>} */
	const units = new Map();
	for (const park of parks) {
		if (!parkInCollection(collection, park) || !park.course_distances_m.some((m) => m >= min && m <= max)) continue;
		const key = park.nps_park_code ? `nps:${park.nps_park_code}` : `park:${park.slug}`;
		units.set(key, [...(units.get(key) ?? []), park]);
	}
	return units;
}

/**
 * A park collection: a rule over the live park catalogue. Refused when the
 * rule names nothing the catalogue has, so a typo cannot ship an empty list.
 *
 * @param {any} collection
 * @param {CataloguePark[]} parks the live catalogue parks
 */
export function checkParkCollection(collection, parks) {
	const where = `park collection ${collection?.slug ?? '?'}`;
	keys(where, collection, ['slug', 'title'], [
		'description',
		'sort_order',
		...Object.keys(COLLECTION_RULES),
		'min_course_distance_m',
		'max_course_distance_m',
	]);
	slugOf(where, collection.slug);
	if (collection.slug.length > 48) fail(where, 'slug is longer than 48 characters');
	if (collection.slug === RESERVED_COLLECTION_SLUG) {
		fail(where, `the slug ${RESERVED_COLLECTION_SLUG} is reserved for the list a device computes`);
	}
	text(`${where} title`, collection.title, 1, 80);
	optionalText(`${where} description`, collection.description, 500);
	optionalInt(`${where} sort_order`, collection.sort_order, 0, 100000);
	const rules = /** @type {(keyof typeof COLLECTION_RULES)[]} */ (Object.keys(COLLECTION_RULES));
	for (const rule of rules) {
		const list = collection[rule];
		if (list === undefined) continue;
		if (!Array.isArray(list) || list.length === 0 || new Set(list).size !== list.length) {
			fail(`${where} ${rule}`, 'must be a non-empty list with no repeats; leave the key out for no rule');
		}
		const allowed = COLLECTION_RULES[rule];
		for (const value of list) {
			if (allowed) oneOf(`${where} ${rule}`, value, allowed);
			else if (rule === 'rule_region_codes') {
				if (typeof value !== 'string' || !REGION_CODE.test(value)) fail(`${where} ${rule}`, `${JSON.stringify(value)} is not an ISO 3166-2 code such as US-VA`);
			} else if (!parks.some((p) => p.slug === value)) {
				fail(`${where} ${rule}`, `${JSON.stringify(value)} is not a live park in scripts/parks/catalogue`);
			}
		}
	}
	if (rules.every((rule) => collection[rule] === undefined)) fail(where, 'needs at least one rule, or it would list every park');
	optionalInt(`${where} min_course_distance_m`, collection.min_course_distance_m, 1);
	optionalInt(`${where} max_course_distance_m`, collection.max_course_distance_m, 1);
	ordered(`${where} course distance`, collection.min_course_distance_m, collection.max_course_distance_m);

	const units = collectionUnits(collection, parks);
	if (units.size < MIN_COLLECTION_UNITS) {
		fail(where, `resolves to ${units.size} park unit(s) in the live catalogue; a collection needs at least ${MIN_COLLECTION_UNITS}`);
	}
	const unnamed = unitsMissingName(parks).filter((code) => units.has(`nps:${code}`));
	if (unnamed.length > 0) {
		fail(where, `lists unit(s) loaded as several parks with no shared unit_name to show: ${unnamed.join(', ')}`);
	}
}

const CHECKS = { plans: checkPlan, gym_routines: checkRoutine, challenges: checkChallenge, race_courses: checkRaceCourse };

/**
 * Checks every item and that slugs are unique within a kind.
 *
 * @param {Catalogue} catalogue
 * @param {CataloguePark[]} [parks] the live catalogue parks a collection's rule is resolved against
 * @returns {Catalogue}
 */
export function checkCatalogue(catalogue, parks = []) {
	for (const kind of KINDS) {
		const items = catalogue[kind];
		if (!Array.isArray(items)) fail(kind, 'must be a list');
		const slugs = new Set();
		for (const item of items) {
			if (kind === 'park_collections') checkParkCollection(item, parks);
			else CHECKS[kind](item);
			if (kind === 'challenges' && item.park_collection_slug !== undefined
				&& !catalogue.park_collections.some((c) => c.slug === item.park_collection_slug)) {
				fail(`challenge ${item.slug}`, `names a park collection ${JSON.stringify(item.park_collection_slug)} the catalogue does not have`);
			}
			if (slugs.has(item.slug)) fail(kind, `repeats the slug ${item.slug}`);
			slugs.add(item.slug);
		}
	}
	return catalogue;
}

/**
 * The item as `private.load_official_catalogue` reads it: a plan's `preset`
 * (the generator inputs its weeks were built from, read by the web test that
 * pins them) stays out of the payload, and so do the park collections, which
 * `private.load_park_collections` takes as they are.
 *
 * @param {Catalogue} catalogue
 */
export function payloadOf(catalogue) {
	return {
		plans: catalogue.plans.map(({ preset: _preset, ...plan }) => plan),
		gym_routines: catalogue.gym_routines,
		challenges: catalogue.challenges,
		race_courses: catalogue.race_courses,
	};
}

/**
 * A JSON value as a dollar-quoted jsonb literal, under a tag the value cannot close.
 *
 * @param {unknown} value
 * @param {string} name
 */
function jsonLiteral(value, name) {
	const json = JSON.stringify(value);
	let tag = `$${name}$`;
	for (let n = 1; json.includes(tag); n++) tag = `$${name}_${n}$`;
	return `${tag}${json}${tag}::jsonb`;
}

/**
 * The stage body: resolves the club's publishing account the way the park
 * stage does (`private.resolve_club_publisher`), loads the park collections,
 * then the rest of the catalogue as that account in one call, and selects a
 * row per item in load order. The caller wraps it in the transaction that
 * commits or, on a dry run, rolls back.
 *
 * @param {Catalogue} catalogue
 * @param {Publisher} publisher
 * @param {CataloguePark[]} [parks] the live catalogue parks
 */
export function officialCatalogueSql(catalogue, publisher, parks = []) {
	if (!SLUG.test(publisher.clubSlug) || !UUID.test(publisher.clubId)) throw new Error('the publisher is not a club slug and id');
	checkCatalogue(catalogue, parks);
	const club = `'${publisher.clubId}'::uuid`;
	return (
		// Every function here is granted to service_role only (decisions § 2429, § 2446, § 2890).
		'set local role service_role;\n' +
		'create temp table official_catalogue_publisher on commit drop as\n' +
		`  select private.resolve_club_publisher('${publisher.clubSlug}', ${club}) as author_id;\n` +
		'create temp table official_catalogue_sync (\n' +
		'  seq bigint generated always as identity,\n' +
		'  kind text not null, slug text not null, action text not null, target_id uuid\n' +
		') on commit drop;\n' +
		'insert into pg_temp.official_catalogue_sync (kind, slug, action, target_id)\n' +
		"select 'park_collection', l.slug, l.action, l.collection_id\n" +
		'  from private.load_park_collections(\n' +
		`    ${jsonLiteral(catalogue.park_collections, 'park_collections')}\n` +
		'  ) with ordinality l(slug, collection_id, action, n)\n' +
		' order by l.n;\n' +
		'insert into pg_temp.official_catalogue_sync (kind, slug, action, target_id)\n' +
		'select l.kind, l.slug, l.action, l.target_id\n' +
		'  from private.load_official_catalogue(\n' +
		`    ${jsonLiteral(payloadOf(catalogue), 'official_catalogue')},\n` +
		`    ${club},\n` +
		'    (select author_id from pg_temp.official_catalogue_publisher)\n' +
		'  ) with ordinality l(kind, slug, target_id, action, n)\n' +
		' order by l.n;\n' +
		`select s.${SYNC_COLUMNS.slice(0, -1).join(', s.')}, p.author_id as published_by\n` +
		'  from pg_temp.official_catalogue_sync s cross join pg_temp.official_catalogue_publisher p order by s.seq;\n'
	);
}

/**
 * One line for the step summary.
 *
 * @param {Catalogue} catalogue
 */
export function catalogueNote(catalogue) {
	return KINDS.map((k) => `${catalogue[k].length} ${k.replace('_', ' ')}`).join(', ') +
		(catalogue.race_courses.length > 0 ? ' (race courses load only while official_race_courses is on)' : '');
}
