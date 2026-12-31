// The scheduled re-check of waiting courses (issue #1648, decisions § 3104):
// what a park's fresh rebuild means for each of its courses, what the job may
// write, and the report it leaves. Pure, except `recheckPark`, which works in
// a temporary copy of one park through an injected fetch and build, so the
// committed park is read and never written here.
//
// A course of a rechecked park lands in one of three lists:
//   newly_passes    it was held (or its park staged) and the fresh build loads it
//   still_held      it was held and still is, on the same or other checks
//   live_now_fails  it loads today and the fresh build would hold it, or the
//                   fresh build is refused outright
// A live course is never closed, held or edited by the job: a park with one
// that would now fail is reported and none of its files are written.
//
// A run takes two windows of parks (decisions § 3134): parks with a held
// course, and parks with none, whose courses are all live. Both move by the
// week number, so nothing is stored between runs. Ahead of both go the parks
// named in the live-failures record (decisions § 3139), which is committed
// state the run already keeps, so a recorded failure is looked at again every
// week and not when its park's turn returns.

import fs from 'node:fs';
import path from 'node:path';

import { WAITS_FILE, parseWaits, reconcileParkWaits, waitingCourses } from './course_waits.mjs';
import { readIfExists } from './read_if_exists.mjs';

export const LIVE_FAILURES_FILE = 'recheck_live_failures.json';
export const DEFAULT_MAX_PARKS = 5;
export const DEFAULT_MAX_LIVE_PARKS = 10;
export const DEFAULT_MAX_RECORDED_PARKS = 5;
const MS_PER_WEEK = 7 * 24 * 60 * 60 * 1000;

/**
 * @typedef {import('./course_waits.mjs').ListedWait} ListedWait
 * @typedef {import('./course_waits.mjs').WaitsManifest} WaitsManifest
 * @typedef {{ region: string, park: string }} ParkRef
 * @typedef {{
 *   region: string,
 *   park: string,
 *   course: string,
 *   wait_id: string | null,
 *   checks_before: string[],
 *   checks_now: string[],
 *   details: string[],
 * }} CourseOutcome
 * @typedef {{
 *   region: string,
 *   park: string,
 *   build_error: string | null,
 *   newly_passes: CourseOutcome[],
 *   still_held: CourseOutcome[],
 *   live_now_fails: CourseOutcome[],
 * }} ParkOutcome
 * @typedef {{ region: string, park: string, course: string, checks: string[], details: string[], first_seen: string }} LiveFailure
 * @typedef {'recorded' | 'held' | 'live'} VisitWindow
 * @typedef {{ region: string, park: string, window: VisitWindow }} PlannedVisit
 * @typedef {{ region: string, park: string, window: VisitWindow, seconds: number }} Visit
 * @typedef {{
 *   generated_at: string,
 *   changed: boolean,
 *   only_park: string | null,
 *   recorded_rechecked: ParkRef[],
 *   recorded_deferred: ParkRef[],
 *   recorded_missing: ParkRef[],
 *   visits: Visit[],
 *   parks_with_held_courses: number,
 *   rechecked: ParkRef[],
 *   deferred: ParkRef[],
 *   parks_without_held_courses: number,
 *   live_rechecked: ParkRef[],
 *   live_deferred: ParkRef[],
 *   written: ParkRef[],
 *   newly_passes: CourseOutcome[],
 *   still_held: CourseOutcome[],
 *   live_now_fails: CourseOutcome[],
 *   live_failures_cleared: { region: string, park: string, course: string }[],
 *   not_rechecked: { region: string, park: string, id: string, why: string }[],
 *   errors: { region: string, park: string, error: string }[],
 * }} RecheckReport
 */

/** @param {ParkRef} p */
const key = (p) => `${p.region}/${p.park}`;

/** @param {string[]} checks */
const checkKey = (checks) => [...checks].sort().join(',');

/**
 * The whole weeks since the epoch, which moves the window `selectParks` takes
 * on by one cap each week with nothing stored between runs. The epoch began
 * on a Thursday, so the number turns over at 00:00 UTC each Thursday: a
 * Monday run and a rerun before Thursday take the same parks.
 *
 * @param {Date} now
 */
export function weekIndex(now) {
	return Math.floor(now.getTime() / MS_PER_WEEK);
}

/**
 * A window of `maxParks` over the sorted parks that moves by one whole window
 * a week and wraps, so every park is reached within ceil(parks / maxParks)
 * weeks while the list stays the same.
 *
 * @param {ParkRef[]} parks
 * @param {{ maxParks: number, week: number }} opts
 * @returns {{ rechecked: ParkRef[], deferred: ParkRef[] }}
 */
function weekWindow(parks, { maxParks, week }) {
	const sorted = [...parks].sort((a, b) => key(a).localeCompare(key(b)));
	const take = Math.min(maxParks, sorted.length);
	const start = sorted.length === 0 ? 0 : (week * maxParks) % sorted.length;
	const rechecked = Array.from({ length: take }, (_, i) => sorted[(start + i) % sorted.length]);
	const taken = new Set(rechecked.map(key));
	return { rechecked, deferred: sorted.filter((p) => !taken.has(key(p))) };
}

/**
 * @param {ListedWait[]} waits
 * @returns {Map<string, ParkRef>}
 */
function parksWithHeldCourse(waits) {
	/** @type {Map<string, ParkRef>} */
	const parks = new Map();
	for (const w of waits) {
		if (w.state === 'held' && w.park_built) parks.set(key(w), { region: w.region, park: w.park });
	}
	return parks;
}

/**
 * The parks with a held course one run re-checks. Only a park with a built,
 * held course can clear a wait: an unbuilt course has no spec to build, so it
 * is listed in the report as waiting on a scout.
 *
 * @param {ListedWait[]} waits
 * @param {{ maxParks: number, week: number }} opts
 * @returns {{ rechecked: ParkRef[], deferred: ParkRef[], notRechecked: RecheckReport['not_rechecked'] }}
 */
export function selectParks(waits, { maxParks, week }) {
	if (!Number.isInteger(maxParks) || maxParks < 1) throw new Error('maxParks must be a whole number of at least 1');
	return {
		...weekWindow([...parksWithHeldCourse(waits).values()], { maxParks, week }),
		notRechecked: waits
			.filter((w) => w.state === 'unbuilt')
			.map((w) => ({
				region: w.region,
				park: w.park,
				id: w.id,
				why: w.park_built ? 'unbuilt course: nothing to rebuild until it is scouted into park.json' : 'unbuilt park: no catalogue folder to rebuild',
			})),
	};
}

/**
 * The parks with no held course one run re-checks, to find a live course that
 * would now fail. They are a second window with a cap of its own, so the
 * parks with a held course keep every one of their places: a park is in
 * exactly one of the two lists, and moves to the other when its last wait
 * clears or its first is recorded. `maxParks` may be 0, which takes none.
 *
 * @param {ParkRef[]} builtParks every park with a manifest
 * @param {ListedWait[]} waits
 * @param {{ maxParks: number, week: number }} opts
 * @returns {{ rechecked: ParkRef[], deferred: ParkRef[] }}
 */
export function selectLiveParks(builtParks, waits, { maxParks, week }) {
	if (!Number.isInteger(maxParks) || maxParks < 0) throw new Error('maxParks must be a whole number of at least 0');
	const held = parksWithHeldCourse(waits);
	return weekWindow(builtParks.filter((p) => !held.has(key(p))), { maxParks, week });
}

/**
 * The parks named in the live-failures record that one run re-checks before
 * either window, so a failure the map has since fixed clears on the next run
 * and one that lasts is confirmed weekly (its entry is kept byte for byte, so
 * confirming it writes nothing). They have a cap of their own and take no
 * place from the windows. Past the cap they rotate by the week like the
 * windows do. A recorded park with no manifest any more cannot be rebuilt
 * and is handed back as `missing`, for `mergeLiveFailures` to drop its
 * entries. `maxParks` may be 0, which takes none. `onlyPark` narrows the
 * parks to rebuild to that `<region>/<slug>` and leaves `missing` whole: an
 * entry with no park behind it is wrong whichever park the run was asked for.
 *
 * @param {LiveFailure[]} failures the committed record
 * @param {ParkRef[]} builtParks every park with a manifest
 * @param {{ maxParks: number, week: number, onlyPark?: string | null }} opts
 * @returns {{ rechecked: ParkRef[], deferred: ParkRef[], missing: ParkRef[] }}
 */
export function selectRecordedParks(failures, builtParks, { maxParks, week, onlyPark = null }) {
	if (!Number.isInteger(maxParks) || maxParks < 0) throw new Error('maxParks must be a whole number of at least 0');
	const built = new Set(builtParks.map(key));
	/** @type {Map<string, ParkRef>} */
	const named = new Map();
	for (const f of failures) named.set(key(f), { region: f.region, park: f.park });
	const refs = [...named.values()].sort((a, b) => key(a).localeCompare(key(b)));
	const rebuildable = refs.filter((p) => built.has(key(p)) && (onlyPark === null || key(p) === onlyPark));
	return { ...weekWindow(rebuildable, { maxParks, week }), missing: refs.filter((p) => !built.has(key(p))) };
}

/**
 * The order one run visits its parks in: the recorded ones first, then the
 * held window, then the live window, each park once under the first reason
 * that takes it.
 *
 * @param {{ rechecked: ParkRef[] }} recorded
 * @param {{ rechecked: ParkRef[] }} selection
 * @param {{ rechecked: ParkRef[] }} liveSelection
 * @returns {PlannedVisit[]}
 */
export function visitOrder(recorded, selection, liveSelection) {
	/** @type {Map<string, PlannedVisit>} */
	const visits = new Map();
	for (const [window, parks] of /** @type {[VisitWindow, ParkRef[]][]} */ ([['recorded', recorded.rechecked], ['held', selection.rechecked], ['live', liveSelection.rechecked]])) {
		for (const p of parks) if (!visits.has(key(p))) visits.set(key(p), { region: p.region, park: p.park, window });
	}
	return [...visits.values()];
}

/**
 * What the fresh manifest means for each course of one park.
 *
 * @param {ParkRef} ref
 * @param {WaitsManifest} oldManifest the committed manifest
 * @param {WaitsManifest} newManifest the manifest built from the fresh snapshot
 * @param {import('./course_waits.mjs').CourseWait[]} waits the park's `waits.json`
 * @returns {ParkOutcome}
 */
export function classifyPark(ref, oldManifest, newManifest, waits) {
	const where = key(ref);
	const before = waitingCourses(oldManifest, where);
	const now = waitingCourses(newManifest, where);
	/** @type {ParkOutcome} */
	const out = { ...ref, build_error: null, newly_passes: [], still_held: [], live_now_fails: [] };
	const slugs = [...(newManifest.courses ?? []), ...(newManifest.race_courses ?? [])].map((c) => c.slug);
	for (const course of slugs) {
		const was = before.get(course);
		const is = now.get(course);
		if (was === undefined && is === undefined) continue;
		/** @type {CourseOutcome} */
		const outcome = {
			...ref,
			course,
			wait_id: waits.find((w) => w.course === course && w.cleared_at === null)?.id ?? null,
			checks_before: was?.checks ?? [],
			checks_now: is?.checks ?? [],
			details: is?.details ?? [],
		};
		if (was !== undefined && is === undefined) out.newly_passes.push(outcome);
		else if (was !== undefined) out.still_held.push(outcome);
		else out.live_now_fails.push(outcome);
	}
	return out;
}

/**
 * A park whose fresh snapshot the build refuses (a way deleted or retagged so
 * a course can no longer be traced): every course that loads today is one
 * that would now fail, and the held ones stay held as they were.
 *
 * @param {ParkRef} ref
 * @param {WaitsManifest} oldManifest
 * @param {import('./course_waits.mjs').CourseWait[]} waits
 * @param {string} error
 * @returns {ParkOutcome}
 */
export function classifyRefusedBuild(ref, oldManifest, waits, error) {
	const before = waitingCourses(oldManifest, key(ref));
	/** @type {ParkOutcome} */
	const out = { ...ref, build_error: error, newly_passes: [], still_held: [], live_now_fails: [] };
	for (const { slug: course } of [...(oldManifest.courses ?? []), ...(oldManifest.race_courses ?? [])]) {
		const was = before.get(course);
		if (was === undefined) {
			out.live_now_fails.push({ ...ref, course, wait_id: null, checks_before: [], checks_now: ['source_data'], details: [`source_data: the build refused the fresh snapshot: ${error}`] });
		} else {
			out.still_held.push({
				...ref,
				course,
				wait_id: waits.find((w) => w.course === course && w.cleared_at === null)?.id ?? null,
				checks_before: was.checks,
				checks_now: was.checks,
				details: was.details,
			});
		}
	}
	return out;
}

/**
 * Whether the job writes a park's rebuilt files: only when a wait cleared and
 * no live course of the park would now fail. A snapshot that moved without
 * releasing a course is not a change.
 *
 * @param {ParkOutcome} outcome
 */
export function shouldWritePark(outcome) {
	return outcome.build_error === null && outcome.newly_passes.length > 0 && outcome.live_now_fails.length === 0;
}

/**
 * The park's `waits.json` after a rebuild that is being written: `cleared_at`
 * on each wait whose course now loads, and the fresh checks on a wait whose
 * course is still held on other ones, which the reconcile guard requires. The
 * `reason` of a still-held wait is left for a person. Entries keep their order
 * and every other field.
 *
 * @param {string} text the committed `waits.json`
 * @param {ParkOutcome} outcome
 * @param {string} today YYYY-MM-DD
 * @returns {string}
 */
export function updatedWaitsText(text, outcome, today) {
	const file = /** @type {{ waits: { course: string | null, checks: string[], cleared_at: string | null }[] }} */ (JSON.parse(text));
	const passed = new Set(outcome.newly_passes.map((c) => c.course));
	const held = new Map(outcome.still_held.map((c) => [c.course, c.checks_now]));
	for (const wait of file.waits) {
		if (wait.course === null || wait.cleared_at !== null) continue;
		if (passed.has(wait.course)) wait.cleared_at = today;
		const checks = held.get(wait.course);
		if (checks !== undefined && checkKey(checks) !== checkKey(wait.checks)) wait.checks = checks;
	}
	return `${JSON.stringify(file, null, 2)}\n`;
}

/**
 * The record of live courses that fail on fresh map data, after this run: the
 * rechecked parks' entries are replaced by what this run found, and a park
 * the run did not reach (or could not fetch) keeps its entries. A failure
 * already recorded on the same checks keeps its entry byte for byte, so a
 * course that fails week after week is one change, not one a week. A park
 * with no catalogue folder any more has no course left to fail, so its
 * entries are dropped, on a run narrowed to another park too.
 *
 * @param {LiveFailure[]} existing
 * @param {ParkOutcome[]} outcomes one per park this run rebuilt
 * @param {string} today YYYY-MM-DD
 * @param {ParkRef[]} [missing] the recorded parks `selectRecordedParks` found no manifest for
 * @returns {{ failures: LiveFailure[], cleared: RecheckReport['live_failures_cleared'] }}
 */
export function mergeLiveFailures(existing, outcomes, today, missing = []) {
	const rechecked = new Set(outcomes.map(key));
	const gone = new Set(missing.map(key));
	const failures = existing.filter((f) => !rechecked.has(key(f)) && !gone.has(key(f)));
	/** @type {RecheckReport['live_failures_cleared']} */
	const cleared = [];
	const found = outcomes.flatMap((o) => o.live_now_fails);
	for (const f of existing) {
		if (rechecked.has(key(f)) && !found.some((c) => key(c) === key(f) && c.course === f.course)) {
			cleared.push({ region: f.region, park: f.park, course: f.course });
		}
	}
	for (const c of found) {
		const prior = existing.find((f) => key(f) === key(c) && f.course === c.course && checkKey(f.checks) === checkKey(c.checks_now));
		failures.push(prior ?? { region: c.region, park: c.park, course: c.course, checks: c.checks_now, details: c.details, first_seen: today });
	}
	failures.sort((a, b) => `${key(a)}/${a.course}`.localeCompare(`${key(b)}/${b.course}`));
	return { failures, cleared };
}

/**
 * @param {string | null} text the committed record, or null when there is none
 * @returns {LiveFailure[]}
 */
export function parseLiveFailures(text) {
	if (text === null) return [];
	const json = /** @type {{ live_failures?: unknown }} */ (JSON.parse(text));
	if (!Array.isArray(json.live_failures)) throw new Error(`${LIVE_FAILURES_FILE} must be { "live_failures": [...] }`);
	return /** @type {LiveFailure[]} */ (json.live_failures);
}

/**
 * The record's file text, or null when no live course fails and the file
 * should not exist.
 *
 * @param {LiveFailure[]} failures
 */
export function liveFailuresText(failures) {
	return failures.length === 0 ? null : `${JSON.stringify({ live_failures: failures }, null, 2)}\n`;
}

/**
 * Rebuild one park from fresh map data in a temporary copy and say what it
 * means. The fetch is the catalogue's own (`fetch_snapshot.mjs`, then its
 * `--course-ends-only` pass once the manifest is rebuilt, then the build
 * again), injected so a test never reaches a network. Returns the outcome
 * and, when the park is to be written, the files to put in its folder.
 *
 * @param {{
 *   ref: ParkRef,
 *   parkDir: string,
 *   workDir: string,
 *   today: string,
 *   fetchSnapshot: (dir: string, mode: 'full' | 'course-ends') => Promise<void>,
 *   build: (dir: string) => Map<string, string>,
 * }} opts `workDir` is an empty directory this call may fill
 * @returns {Promise<{ outcome: ParkOutcome, files: Map<string, string> | null }>}
 */
export async function recheckPark({ ref, parkDir, workDir, today, fetchSnapshot, build }) {
	const where = key(ref);
	fs.cpSync(parkDir, workDir, { recursive: true });
	const waitsText = readIfExists(path.join(parkDir, WAITS_FILE));
	const waits = waitsText === null ? [] : parseWaits(waitsText, `${where}/${WAITS_FILE}`, 'park');
	/** @type {WaitsManifest} */
	const oldManifest = JSON.parse(fs.readFileSync(path.join(parkDir, 'manifest.json'), 'utf8'));

	/** @param {unknown} err */
	const refused = (err) => ({
		outcome: classifyRefusedBuild(ref, oldManifest, waits, (err instanceof Error ? err.message : String(err)).replaceAll(workDir, where)),
		files: null,
	});
	await fetchSnapshot(workDir, 'full');
	try {
		for (const [file, contents] of build(workDir)) fs.writeFileSync(file, contents);
	} catch (err) {
		return refused(err);
	}
	await fetchSnapshot(workDir, 'course-ends');
	/** @type {Map<string, string>} */
	let outputs;
	try {
		outputs = build(workDir);
	} catch (err) {
		return refused(err);
	}
	const manifestText = outputs.get(path.join(workDir, 'manifest.json'));
	if (manifestText === undefined) throw new Error(`${where}: the build wrote no manifest.json`);
	/** @type {WaitsManifest} */
	const newManifest = JSON.parse(manifestText);
	const outcome = classifyPark(ref, oldManifest, newManifest, waits);
	if (!shouldWritePark(outcome)) return { outcome, files: null };
	if (waitsText === null) throw new Error(`${where}: a held course now passes and the park has no ${WAITS_FILE} to clear it in`);

	const newWaitsText = updatedWaitsText(waitsText, outcome, today);
	const problems = reconcileParkWaits(parseWaits(newWaitsText, `${where}/${WAITS_FILE}`, 'park'), newManifest, where);
	if (problems.length > 0) throw new Error(`the rebuilt park and its waits record disagree: ${problems.join('; ')}`);
	/** @type {Map<string, string>} */
	const files = new Map([[WAITS_FILE, newWaitsText]]);
	for (const [file, contents] of outputs) files.set(path.relative(workDir, file), contents);
	return { outcome, files };
}

/**
 * @param {{
 *   generatedAt: string,
 *   onlyPark: string | null,
 *   recorded: ReturnType<typeof selectRecordedParks>,
 *   visits: Visit[],
 *   selection: ReturnType<typeof selectParks>,
 *   liveSelection: ReturnType<typeof selectLiveParks>,
 *   outcomes: ParkOutcome[],
 *   written: ParkRef[],
 *   liveFailuresCleared: RecheckReport['live_failures_cleared'],
 *   liveFailuresChanged: boolean,
 *   errors: RecheckReport['errors'],
 * }} run
 * @returns {RecheckReport}
 */
export function buildReport({ generatedAt, onlyPark, recorded, visits, selection, liveSelection, outcomes, written, liveFailuresCleared, liveFailuresChanged, errors }) {
	return {
		generated_at: generatedAt,
		changed: written.length > 0 || liveFailuresChanged,
		only_park: onlyPark,
		recorded_rechecked: recorded.rechecked,
		recorded_deferred: recorded.deferred,
		recorded_missing: recorded.missing,
		visits,
		parks_with_held_courses: selection.rechecked.length + selection.deferred.length,
		rechecked: selection.rechecked,
		deferred: selection.deferred,
		parks_without_held_courses: liveSelection.rechecked.length + liveSelection.deferred.length,
		live_rechecked: liveSelection.rechecked,
		live_deferred: liveSelection.deferred,
		written,
		newly_passes: outcomes.flatMap((o) => o.newly_passes),
		still_held: outcomes.flatMap((o) => o.still_held),
		live_now_fails: outcomes.flatMap((o) => o.live_now_fails),
		live_failures_cleared: liveFailuresCleared,
		not_rechecked: selection.notRechecked,
		errors,
	};
}

/** @param {string} text */
const cell = (text) => text.replaceAll('|', '\\|').replaceAll('\n', ' ');

/** @param {ParkRef[]} parks */
const names = (parks) => parks.map((p) => `\`${key(p)}\``).join(', ');

const WINDOW_LABEL = { recorded: 'live failure on record', held: 'held course', live: 'no held course' };

/**
 * Each park of the run in one place: visited, under the reason that took it,
 * or waiting, under the first list that names it (a park with a live failure
 * on record waits there and not in its window as well). The counts the
 * summary states are the lengths of these lists.
 *
 * @param {RecheckReport} report
 * @returns {Record<VisitWindow, { visited: number, waiting: ParkRef[] }>}
 */
function summaryLists(report) {
	const placed = new Set(report.visits.map(key));
	/** @param {VisitWindow} window @param {ParkRef[]} deferred */
	const list = (window, deferred) => {
		const waiting = deferred.filter((p) => !placed.has(key(p)));
		for (const p of waiting) placed.add(key(p));
		return { visited: report.visits.filter((v) => v.window === window).length, waiting };
	};
	return { recorded: list('recorded', report.recorded_deferred), held: list('held', report.deferred), live: list('live', report.live_deferred) };
}

/**
 * What the run visited, how long each park took and what it left for a later
 * run, which is what the caps and the job's timeout are revised from.
 *
 * @param {RecheckReport} report
 * @returns {string[]}
 */
function runLines(report) {
	const written = new Set(report.written.map(key));
	const failed = new Set(report.errors.map(key));
	/** @param {CourseOutcome[]} list @param {ParkRef} p */
	const count = (list, p) => list.filter((c) => key(c) === key(p)).length;
	const total = report.visits.reduce((sum, v) => sum + v.seconds, 0);
	const lines = ['', '## This run', ''];
	if (report.only_park !== null) lines.push(`Narrowed to \`${report.only_park}\`: every other park was left out by the \`park\` input.`, '');
	if (report.visits.length === 0) lines.push('No park was visited.');
	else lines.push(`Visited ${report.visits.length} parks in ${total} s, in this order.`, '', '| Park | Taken as | Seconds | Result |', '|---|---|---|---|');
	for (const v of report.visits) {
		const result = failed.has(key(v))
			? 'fetch failed, skipped'
			: `${count(report.newly_passes, v)} now pass, ${count(report.still_held, v)} still held, ${count(report.live_now_fails, v)} live would now fail${written.has(key(v)) ? '; written' : ''}`;
		lines.push(`| \`${key(v)}\` | ${WINDOW_LABEL[v.window]} | ${v.seconds} | ${result} |`);
	}
	const lists = summaryLists(report);
	/** @type {[ParkRef[], string][]} */
	const skipped = [
		[lists.recorded.waiting, 'with a live failure on record, past this run\'s cap; a later run takes them'],
		[report.recorded_missing, `named in \`${LIVE_FAILURES_FILE}\` with no catalogue folder to rebuild; this run removes their entries`],
		[lists.held.waiting, 'with a held course, past this run\'s cap; a later run takes them'],
		[lists.live.waiting, 'with no held course, past this run\'s cap; a later run takes them'],
	];
	lines.push('', '### Not visited', '');
	const before = lines.length;
	for (const [parks, why] of skipped) if (parks.length > 0) lines.push(`- ${parks.length} ${why}: ${names(parks)}`);
	for (const n of report.not_rechecked) lines.push(`- \`${key(n)}\` \`${n.id}\`: ${n.why}`);
	if (lines.length === before) lines.push('Nothing: every park in scope was visited.');
	return lines;
}

/**
 * The report as the pull request's body and the run's summary.
 *
 * @param {RecheckReport} report
 * @returns {string}
 */
export function reportMarkdown(report) {
	const written = new Set(report.written.map(key));
	const { recorded, held, live } = summaryLists(report);
	const lines = [
		'The weekly re-check rebuilt each park below from fresh OpenStreetMap and elevation data and ran the go-live gate (issue #1648).',
		'',
		`Rechecked first ${recorded.visited} of ${recorded.visited + recorded.waiting.length} parks with a live failure on record; ${recorded.waiting.length} wait for a later run.`,
		`Rechecked ${held.visited} of ${held.visited + held.waiting.length} other parks with a held course; ${held.waiting.length} wait for a later run.`,
		`Rechecked ${live.visited} of ${live.visited + live.waiting.length} other parks with no held course, for a live course that would now fail; ${live.waiting.length} wait for a later run.`,
		'',
		'## Courses that now pass',
		'',
	];
	if (report.newly_passes.length === 0) lines.push('None.');
	for (const c of report.newly_passes) {
		const note = written.has(key(c))
			? 'rebuilt park and cleared wait in this pull request'
			: 'not written: a live course of the same park would now fail, see below';
		lines.push(`- \`${key(c)}\` \`${c.course}\`: was held on ${c.checks_before.join(', ')}; ${note}`);
	}
	lines.push('', '## Live courses that would now fail', '');
	if (report.live_now_fails.length === 0) lines.push('None.');
	else lines.push('These courses stay live and their files are unchanged. Each needs a person to look at the map change.', '', '| Park | Course | Checks | Detail |', '|---|---|---|---|');
	for (const c of report.live_now_fails) {
		lines.push(`| \`${key(c)}\` | \`${c.course}\` | ${c.checks_now.join(', ')} | ${cell(c.details.join('; '))} |`);
	}
	if (report.live_failures_cleared.length > 0) {
		lines.push('', '## Live courses that pass again', '');
		for (const c of report.live_failures_cleared) lines.push(`- \`${key(c)}\` \`${c.course}\`: removed from \`${LIVE_FAILURES_FILE}\``);
	}
	const moved = report.still_held.filter((c) => checkKey(c.checks_before) !== checkKey(c.checks_now));
	lines.push('', '## Still held', '', `Courses still held: ${report.still_held.length}. On different checks than before: ${moved.length}.`);
	for (const c of moved) {
		lines.push(`- \`${key(c)}\` \`${c.course}\`: ${c.checks_before.join(', ')} -> ${c.checks_now.join(', ')}${written.has(key(c)) ? ' (checks updated in its wait; its reason needs rewording by a person)' : ''}`);
	}
	if (report.errors.length > 0) {
		lines.push('', '## Parks the run could not fetch', '');
		for (const e of report.errors) lines.push(`- \`${key(e)}\`: ${cell(e.error)}`);
	}
	lines.push(...runLines(report), '');
	return lines.join('\n');
}
