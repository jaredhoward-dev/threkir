// Unit tests for the official content catalogue and its release stage
// (issue #1190, decisions § 2446).
// Run: node --test scripts/official/lib/official_catalogue.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';

import { CATALOGUE_ROOT, officialCatalogueStage, readCatalogue, readLiveParks } from '../sync.mjs';
import {
	GOAL_EVENTS,
	KINDS,
	MIN_COLLECTION_UNITS,
	PLAN_PHASES,
	SYNC_COLUMNS,
	WORKOUT_KINDS,
	catalogueNote,
	checkCatalogue,
	checkChallenge,
	checkParkCollection,
	checkPlan,
	checkRaceCourse,
	checkRoutine,
	collectionUnits,
	officialCatalogueSql,
	parkInCollection,
	payloadOf,
} from './official_catalogue.mjs';
import { STAGES } from '../../prod_sync/run.mjs';
import { prodConfigStages } from '../../prod_sync/config.mjs';
import { parseCsv, runStages } from '../../prod_sync/lib/stages.mjs';

const REPO = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../../..');
const CLUB = '11111111-1111-4111-8111-111111111111';
const PUBLISHER = { clubSlug: 'official', clubId: CLUB };

const plan = () =>
	/** @type {any} */ ({
	slug: 'p',
	name: 'P',
	goal_event: 'distance_5k',
	goal_distance_m: 5000,
	days_per_week: 3,
	end_day: 6,
	weeks: [{ week_index: 0, phase: 'race', workouts: [{ day: 6, kind: 'race', target_distance_m: 5000 }] }],
});
const routine = () =>
	/** @type {any} */ ({
	slug: 'r',
	title: 'R',
	exercises: [{ name: 'Plank', modality: 'time', sets: [{ target_duration_s: 30 }] }],
});
const challenge = () =>
	/** @type {any} */ ({
	slug: 'c',
	recurrence: 'monthly',
	title: 'Run 50 km in {period}',
	metric: 'distance',
	goal_value: 50000,
});
const course = () =>
	/** @type {any} */ ({
	slug: 'k',
	name: 'K',
	description: 'Traced from the published course map.',
	source_ref: 'https://example.org/map.pdf',
	distance_m: 1000,
	listing: { provider: 'runsignup', provider_race_id: '1' },
	waypoints: [
		{ lat: 1, lng: 2 },
		{ lat: 1.001, lng: 2 },
	],
});
const collection = () =>
	/** @type {any} */ ({
	slug: 'national-parks',
	title: 'National parks',
	rule_agencies: ['nps'],
	rule_designations: ['national_park'],
});
/**
 * Yellowstone as two areas, two more national parks, a battlefield (an NPS
 * unit that is no national park) and a state park.
 *
 * @returns {import('./official_catalogue.mjs').CataloguePark[]}
 */
const parks = () => {
	/** @param {string} slug @param {Partial<import('./official_catalogue.mjs').CataloguePark>} [over] */
	const park = (slug, over = {}) => ({
		slug,
		agency: 'nps',
		kind: 'park',
		region_code: 'US-WY',
		nps_park_code: slug.slice(0, 4),
		designation: 'national_park',
		unit_name: null,
		course_distances_m: [5000, 10000],
		...over,
	});
	return [
		park('yellowstone-canyon', { unit_name: 'Yellowstone National Park' }),
		park('yellowstone-old-faithful', { unit_name: 'Yellowstone National Park', course_distances_m: [1500] }),
		park('grand-teton'),
		park('shenandoah', { region_code: 'US-VA' }),
		park('cold-harbor', { region_code: 'US-VA', nps_park_code: 'rich', designation: null }),
		park('pocahontas', { agency: 'state', region_code: 'US-VA', nps_park_code: null, designation: null }),
	];
};
const empty = () => ({ plans: [], gym_routines: [], park_collections: [], challenges: [], race_courses: [] });

test('the committed catalogue reads and passes every check', () => {
	const catalogue = readCatalogue();
	assert.ok(catalogue.plans.length > 0, 'plans');
	assert.ok(catalogue.gym_routines.length > 0, 'gym routines');
	assert.ok(catalogue.challenges.length > 0, 'challenges');
});

test('the three Postgres enums the plan check enumerates match the generated types', () => {
	const src = fs.readFileSync(path.join(REPO, 'apps/web/src/lib/database.types.ts'), 'utf8');
	const constants = src.slice(src.indexOf('export const Constants'));
	/** @param {string} name */
	const read = (name) => {
		const m = constants.match(new RegExp(`${name}: \\[([^\\]]*)\\]`));
		assert.ok(m, `${name} is in Constants`);
		return [...m[1].matchAll(/"([^"]+)"/g)].map((x) => x[1]);
	};
	assert.deepEqual(GOAL_EVENTS, read('goal_event'));
	assert.deepEqual(PLAN_PHASES, read('plan_phase'));
	assert.deepEqual(WORKOUT_KINDS, read('workout_kind'));
});

test('race courses are gated by a flag a migration seeds off, and the committed config leaves it off', () => {
	const migration = fs.readFileSync(
		path.join(REPO, 'apps/backend/supabase/migrations/20271211000001_official_catalogue_items.sql'),
		'utf8',
	);
	assert.match(migration, /insert into private\.feature_flags \(name, enabled\)\s*values \('official_race_courses', false\)/);
	const config = JSON.parse(fs.readFileSync(path.join(REPO, 'apps/backend/ops/prod_config.json'), 'utf8'));
	const toggle = config.feature_flags.official_race_courses;
	assert.ok(!toggle || toggle.enabled === false || typeof toggle.signoff === 'string', 'turning it on carries its sign-off');
});

test('a plan item is refused for what the database or the library would refuse', () => {
	assert.doesNotThrow(() => checkPlan(plan()));
	assert.throws(() => checkPlan({ ...plan(), goal_event: 'distance_3k' }), /goal_event: must be one of/);
	assert.throws(() => checkPlan({ ...plan(), days_per_week: 1 }), /days_per_week/);
	assert.throws(() => checkPlan({ ...plan(), notes: 'x' }), /unknown key notes/);
	const pace = plan();
	pace.weeks[0].workouts[0] = { ...pace.weeks[0].workouts[0], target_duration_seconds: 1500 };
	assert.throws(() => checkPlan(pace), /duration beside a distance/);
	const twice = plan();
	twice.weeks[0].workouts.push({ day: 6, kind: 'easy', target_distance_m: 1000 });
	assert.throws(() => checkPlan(twice), /second workout on one day/);
	const late = plan();
	late.weeks[0].workouts[0].day = 7;
	assert.throws(() => checkPlan(late), /day/);
	const structured = plan();
	Object.assign(structured.weeks[0].workouts[0], { structure: { steady: { pace_sec_per_km: 300 } } });
	assert.throws(() => checkPlan(structured), /absolute pace/);
	const rest = plan();
	rest.weeks[0].workouts[0] = { day: 6, kind: 'rest', target_rpe_min: 2 };
	assert.throws(() => checkPlan(rest), /rest day with an effort target/);
	const stepBack = plan();
	stepBack.weeks[0].advice = 'step_back';
	assert.doesNotThrow(() => checkPlan(stepBack));
	stepBack.weeks[0].advice = 'Easy week';
	assert.throws(() => checkPlan(stepBack), /advice: must be one of/);
	const pair = plan();
	pair.weeks[0].workouts = [
		{ day: 5, kind: 'long', target_distance_m: 20000, advice: 'back_to_back' },
		{ day: 6, kind: 'long', target_distance_m: 25000 },
	];
	assert.doesNotThrow(() => checkPlan(pair));
	pair.weeks[0].workouts[1].kind = 'easy';
	assert.throws(() => checkPlan(pair), /marked back_to_back without a long run/);
	pair.weeks[0].workouts[0].advice = 'Run hard';
	assert.throws(() => checkPlan(pair), /advice: must be one of/);
});

test('a routine item is refused for what the CHECK constraints would refuse', () => {
	assert.doesNotThrow(() => checkRoutine(routine()));
	assert.throws(() => checkRoutine({ ...routine(), exercises: [] }), /at least one exercise/);
	const bad = routine();
	bad.exercises[0].modality = 'reps';
	assert.throws(() => checkRoutine(bad), /modality: must be one of/);
	const sets = routine();
	Object.assign(sets.exercises[0].sets[0], { target_reps_min: 10, target_reps_max: 8 });
	assert.throws(() => checkRoutine(sets), /minimum above its maximum/);
	const load = routine();
	Object.assign(load.exercises[0].sets[0], { target_weight_kg: 20, target_percent_1rm: 70 });
	assert.throws(() => checkRoutine(load), /both a weight and a %1RM/);
	const tempo = routine();
	Object.assign(tempo.exercises[0].sets[0], { tempo: '3-1-1' });
	assert.throws(() => checkRoutine(tempo), /tempo/);
	const superset = routine();
	Object.assign(superset.exercises[0], { superset_group: 1 });
	assert.throws(() => checkRoutine(superset), /superset_group and superset_order/);
	assert.throws(() => checkRoutine({ ...routine(), title: 'x'.repeat(121) }), /title/);
});

test('a challenge item names its period, has a goal, and a streak fits its shortest window', () => {
	assert.doesNotThrow(() => checkChallenge(challenge()));
	assert.throws(() => checkChallenge({ ...challenge(), title: 'Run 50 km' }), /\{period\}/);
	assert.throws(() => checkChallenge({ ...challenge(), recurrence: 'weekly' }), /recurrence/);
	assert.throws(() => checkChallenge({ ...challenge(), goal_value: null }), /goal_value/);
	assert.throws(() => checkChallenge({ ...challenge(), metric: 'park_courses' }), /needs a park_region_code/);
	assert.throws(() => checkChallenge({ ...challenge(), metric: 'streak_days', goal_value: 29 }), /shortest window/);
	assert.doesNotThrow(() => checkChallenge({ ...challenge(), metric: 'streak_days', goal_value: 28 }));
	assert.throws(() => checkChallenge({ ...challenge(), title: `${'x'.repeat(110)} {period}` }), /title/);
	assert.throws(() => checkChallenge({ ...challenge(), activity_type: 'swim' }), /activity_type/);
});

test('a park_courses board carries an ISO 3166-2 region, and no other board takes one', () => {
	const passport = JSON.parse(fs.readFileSync(new URL('./fixtures/virginia-park-passport.json', import.meta.url), 'utf8'));
	assert.doesNotThrow(() => checkChallenge(passport));
	assert.equal(payloadOf({ ...empty(), challenges: [passport] }).challenges[0].park_region_code, 'US-VA');
	assert.match(officialCatalogueSql({ ...empty(), challenges: [passport] }, PUBLISHER), /"park_region_code":"US-VA"/);
	for (const bad of ['us-va', 'US', 'USA-VA', 'US-VAXX', 'US_VA', '', 7, null]) {
		assert.throws(() => checkChallenge({ ...passport, park_region_code: bad }), /ISO 3166-2/, String(bad));
	}
	const { park_region_code: _region, ...noRegion } = passport;
	assert.throws(() => checkChallenge(noRegion), /needs a park_region_code/);
	assert.throws(() => checkChallenge({ ...challenge(), park_region_code: 'US-VA' }), /only a park_courses or parks board/);
	assert.throws(() => checkChallenge({ ...challenge(), park_region_code: null }), /only a park_courses or parks board/);
});

test('a parks or park_courses board may be scoped to a park collection the catalogue has', () => {
	const national = { ...challenge(), slug: 'five-parks', metric: 'parks', goal_value: 5, park_collection_slug: 'national-parks' };
	assert.doesNotThrow(() => checkChallenge(national));
	assert.doesNotThrow(() => checkChallenge({ ...national, metric: 'park_courses' }));
	assert.throws(() => checkChallenge({ ...challenge(), park_collection_slug: 'national-parks' }), /only a park_courses or parks board takes a park_collection_slug/);
	assert.throws(() => checkChallenge({ ...national, park_collection_slug: 'Not A Slug' }), /park_collection_slug/);
	const withCollection = { ...empty(), park_collections: [collection()], challenges: [national] };
	assert.doesNotThrow(() => checkCatalogue(withCollection, parks()));
	assert.match(officialCatalogueSql(withCollection, PUBLISHER, parks()), /"park_collection_slug":"national-parks"/);
	assert.throws(() => checkCatalogue({ ...withCollection, park_collections: [] }, parks()), /names a park collection "national-parks" the catalogue does not have/);
});

test('a race course names its race once, its published source, and real geometry', () => {
	assert.doesNotThrow(() => checkRaceCourse(course()));
	assert.throws(() => checkRaceCourse({ ...course(), listing_id: CLUB }), /exactly one of listing and listing_id/);
	const byId = course();
	delete (/** @type {any} */ (byId)).listing;
	assert.doesNotThrow(() => checkRaceCourse({ ...byId, listing_id: CLUB }));
	assert.throws(() => checkRaceCourse({ ...course(), source_ref: 'nyrr map' }), /source_ref/);
	assert.throws(() => checkRaceCourse({ ...course(), waypoints: [{ lat: 1, lng: 2 }] }), /two waypoints/);
	assert.throws(() => checkRaceCourse({ ...course(), waypoints: [{ lat: 91, lng: 2 }, { lat: 1, lng: 2 }] }), /lat/);
	assert.throws(() => checkRaceCourse({ ...course(), surface: 'grass' }), /surface/);
});

test('a park collection is a rule over the live parks: the units it resolves to, areas of one unit counted once', () => {
	assert.doesNotThrow(() => checkParkCollection(collection(), parks()));
	assert.deepEqual([...collectionUnits(collection(), parks()).keys()], ['nps:yell', 'nps:gran', 'nps:shen']);
	assert.deepEqual(
		collectionUnits(collection(), parks()).get('nps:yell')?.map((p) => p.slug),
		['yellowstone-canyon', 'yellowstone-old-faithful'],
	);
	const byRegion = { slug: 'virginia', title: 'Virginia', rule_region_codes: ['US-VA'] };
	assert.deepEqual([...collectionUnits(byRegion, parks()).keys()], ['nps:shen', 'nps:rich', 'park:pocahontas'], 'a park with no NPS code is its own unit');
	const battlefield = parks()[4];
	assert.equal(parkInCollection(collection(), battlefield), false, 'an nps unit with no designation is not a national park');
	assert.equal(parkInCollection({ ...collection(), rule_park_slugs: ['grand-teton'] }, parks()[3]), false, 'the rules are ANDed');
	const long = { ...collection(), min_course_distance_m: 5000 };
	assert.deepEqual(collectionUnits(long, parks()).get('nps:yell')?.map((p) => p.slug), ['yellowstone-canyon'], 'a park with no course inside the window is not a member');
});

test('a park collection is refused for what the database would refuse, or for a rule the catalogue cannot fill', () => {
	/** @param {Record<string, unknown>} over */
	const refused = (over) => () => checkParkCollection({ ...collection(), ...over }, parks());
	assert.throws(refused({ slug: 'near-you' }), /near-you is reserved/);
	assert.throws(refused({ slug: 'x'.repeat(49) }), /longer than 48/);
	assert.throws(refused({ title: 'x'.repeat(81) }), /title/);
	assert.throws(refused({ description: 'x'.repeat(501) }), /description/);
	assert.throws(refused({ rule_agencies: ['federal'] }), /rule_agencies: must be one of/);
	assert.throws(refused({ rule_kinds: ['forest'] }), /rule_kinds: must be one of/);
	assert.throws(refused({ rule_designations: ['national_monument'] }), /rule_designations: must be one of/);
	assert.throws(refused({ rule_region_codes: ['us-va'] }), /not an ISO 3166-2 code/);
	assert.throws(refused({ rule_park_slugs: ['yosemite-valley'] }), /not a live park/);
	assert.throws(refused({ rule_agencies: [] }), /non-empty list/);
	assert.throws(refused({ rule_agencies: ['nps', 'nps'] }), /no repeats/);
	assert.throws(refused({ rule_agencies: null }), /non-empty list/);
	assert.throws(refused({ min_course_distance_m: 10000, max_course_distance_m: 5000 }), /minimum above its maximum/);
	assert.throws(refused({ parks: ['shenandoah'] }), /unknown key parks/);
	assert.throws(() => checkParkCollection({ slug: 'all', title: 'All' }, parks()), /at least one rule/);

	assert.equal(MIN_COLLECTION_UNITS, 3);
	assert.throws(refused({ rule_region_codes: ['US-WY'] }), /resolves to 2 park unit\(s\) in the live catalogue; a collection needs at least 3/);
	assert.throws(refused({ min_course_distance_m: 20000 }), /resolves to 0 park unit\(s\)/);
	assert.throws(() => checkParkCollection(collection(), []), /resolves to 0 park unit\(s\)/, 'with no parks to resolve against, nothing passes');

	const unnamed = parks().map((p) => ({ ...p, unit_name: null }));
	assert.throws(() => checkParkCollection(collection(), unnamed), /no shared unit_name to show: yell/);
	const elsewhere = [...parks(), { ...parks()[4], slug: 'gaines-mill' }];
	assert.doesNotThrow(() => checkParkCollection(collection(), elsewhere), 'an unnamed unit the collection does not list is not its problem');
});

test('the catalogue refuses a repeated slug and a missing list', () => {
	assert.throws(() => checkCatalogue({ ...empty(), challenges: [challenge(), challenge()] }), /repeats the slug c/);
	assert.throws(() => checkCatalogue({ ...empty(), park_collections: [collection(), collection()] }, parks()), /repeats the slug national-parks/);
	assert.throws(() => checkCatalogue({ ...empty(), park_collections: [collection()] }), /resolves to 0 park unit/, 'a collection is never checked against nothing');
	assert.throws(() => checkCatalogue(/** @type {any} */ ({ plans: [], gym_routines: [], park_collections: [], challenges: [] })), /race_courses: must be a list/);
	assert.throws(() => checkCatalogue(/** @type {any} */ ({ plans: [], gym_routines: [], challenges: [], race_courses: [] })), /park_collections: must be a list/);
});

test('the live parks a rule is resolved against are the ones the park sync loads', () => {
	const live = readLiveParks();
	assert.ok(live.length > 0);
	const shenandoah = live.filter((p) => p.nps_park_code === 'shen');
	assert.ok(shenandoah.length > 0, 'Shenandoah is live');
	for (const park of live) {
		assert.ok(park.course_distances_m.length > 0 && park.course_distances_m.every((m) => m >= 100), `${park.slug} has its courses' lengths`);
		assert.ok('designation' in park && 'unit_name' in park, `${park.slug} carries the two columns a rule reads`);
	}
	assert.equal(new Set(live.map((p) => p.slug)).size, live.length);
});

test('the catalogue files are named by their slug, under every known kind', () => {
	const root = fs.mkdtempSync(path.join(tmpdir(), 'official-catalogue-'));
	try {
		fs.mkdirSync(path.join(root, 'challenges'));
		fs.writeFileSync(path.join(root, 'challenges', 'c.json'), JSON.stringify(challenge()));
		assert.throws(() => readCatalogue(root), /catalogue\/plans is missing/, 'a missing kind is refused, not read as empty');
		for (const kind of ['plans', 'gym_routines', 'park_collections', 'race_courses']) {
			fs.mkdirSync(path.join(root, kind));
			fs.writeFileSync(path.join(root, kind, '.gitkeep'), '');
		}
		assert.deepEqual(readCatalogue(root), { ...empty(), challenges: [challenge()] }, 'an empty kind keeps a .gitkeep');
		fs.writeFileSync(path.join(root, 'challenges', 'other.json'), JSON.stringify(challenge()));
		assert.throws(() => readCatalogue(root), /holds the slug c; name the file <slug>\.json/);
		fs.rmSync(path.join(root, 'challenges', 'other.json'));
		fs.mkdirSync(path.join(root, 'segments'));
		assert.throws(() => readCatalogue(root), /catalogue\/segments is not a kind/);
	} finally {
		fs.rmSync(root, { recursive: true, force: true });
	}
});

test('the payload drops a plan preset and the park collections, and keeps everything else', () => {
	const catalogue = { ...empty(), plans: [{ ...plan(), preset: { goalEvent: 'distance_5k' } }], park_collections: [collection()] };
	const payload = payloadOf(catalogue);
	assert.equal('preset' in payload.plans[0], false);
	assert.deepEqual(payload.plans[0], plan());
	assert.deepEqual(Object.keys(payload), ['plans', 'gym_routines', 'challenges', 'race_courses'], 'what load_official_catalogue takes');
});

test('the stage SQL resolves the author at run time and loads the whole catalogue in one call', () => {
	const sql = officialCatalogueSql({ ...empty(), challenges: [challenge()] }, PUBLISHER);
	assert.match(sql, /^set local role service_role;/);
	assert.match(sql, /private\.resolve_club_publisher\('official', '11111111-1111-4111-8111-111111111111'::uuid\)/);
	assert.equal(sql.match(/private\.load_official_catalogue\(/g)?.length, 1);
	assert.match(sql, /select s\.kind, s\.slug, s\.action, s\.target_id, p\.author_id as published_by/);
	assert.match(sql, /\(select author_id from pg_temp\.official_catalogue_publisher\)\n/);
	assert.match(sql, /order by s\.seq;\n$/);
	assert.match(sql, /\$official_catalogue\$\{"plans":\[\],/);
	assert.throws(() => officialCatalogueSql(empty(), { clubSlug: 'x', clubId: 'nope' }), /not a club slug and id/);
	assert.throws(() => officialCatalogueSql({ ...empty(), plans: [{ slug: 'x' }] }, PUBLISHER), /plan x/);
});

test('the stage loads the park collections first, through their own loader, and reports them in the one result', () => {
	assert.ok(KINDS.indexOf('park_collections') < KINDS.indexOf('challenges'), 'a challenge may name a collection');
	const sql = officialCatalogueSql({ ...empty(), park_collections: [collection()], challenges: [challenge()] }, PUBLISHER, parks());
	assert.equal(sql.match(/private\.load_park_collections\(/g)?.length, 1);
	assert.ok(sql.indexOf('private.load_park_collections(') < sql.indexOf('private.load_official_catalogue('));
	assert.match(sql, /\$park_collections\$\[\{"slug":"national-parks","title":"National parks","rule_agencies":\["nps"\],"rule_designations":\["national_park"\]\}\]\$park_collections\$::jsonb/);
	assert.match(sql, /select 'park_collection', l\.slug, l\.action, l\.collection_id\n/);
	assert.doesNotMatch(sql.slice(sql.indexOf('private.load_official_catalogue(')), /national-parks/, 'the collections stay out of the other payload');
	assert.match(officialCatalogueSql(empty(), PUBLISHER), /\$park_collections\$\[\]\$park_collections\$::jsonb/, 'an empty list still loads, so a dropped collection is retired');
	assert.throws(() => officialCatalogueSql({ ...empty(), park_collections: [collection()] }, PUBLISHER), /resolves to 0 park unit/);
	const sneaky = { ...collection(), description: 'ends with $park_collections$ here' };
	assert.match(officialCatalogueSql({ ...empty(), park_collections: [sneaky] }, PUBLISHER, parks()), /\$park_collections_1\$\[/);
});

test('a dollar tag inside the payload cannot end the literal', () => {
	const sneaky = { ...challenge(), description: 'ends with $official_catalogue$ here' };
	const sql = officialCatalogueSql({ ...empty(), challenges: [sneaky] }, PUBLISHER);
	assert.match(sql, /\$official_catalogue_1\$\{/);
	assert.match(sql, /\}\$official_catalogue_1\$::jsonb/);
});

test('the release runs the catalogue last, after the prod config, so a flag it flips is read', () => {
	assert.equal(STAGES.at(-1), officialCatalogueStage);
	assert.ok(STAGES.indexOf(prodConfigStages) < STAGES.indexOf(officialCatalogueStage));
	const stage = officialCatalogueStage();
	assert.equal(stage.id, 'official-catalogue');
	assert.match(stage.note, /\d+ plans, \d+ gym routines, \d+ park collections, \d+ challenges, 0 race courses/);
});

test('the stage summary counts each action, and a course reads as waiting on its flag', () => {
	const catalogue = { ...empty(), race_courses: [course()] };
	assert.match(catalogueNote(catalogue), /load only while official_race_courses is on/);
	const stage = { id: 'official-catalogue', title: 'Official content catalogue', sql: 'select 1;' };
	let out = '';
	const csv = `${SYNC_COLUMNS.join(',')}\nchallenge,c@2027-03,created,${CLUB},${CLUB}\nrace_course,k,gated,,${CLUB}\n`;
	const ok = runStages([stage], {
		dryRun: true,
		runSql: (script) => {
			assert.match(script, /rollback;\n$/);
			return { ok: true, stdout: csv, stderr: '' };
		},
		write: (md) => {
			out += md;
		},
	});
	assert.equal(ok, true);
	assert.match(out, /1 created, 1 gated\./);
	assert.deepEqual(parseCsv(csv).header, SYNC_COLUMNS);
});

test('the committed catalogue root is the one the stage reads', () => {
	assert.equal(path.relative(REPO, CATALOGUE_ROOT), path.join('scripts', 'official', 'catalogue'));
});
