/// One run uploaded to Strava twice, told from two runs: the case table the
/// worker (`strava_other_upload_test.go`) replays too, so the linked account's
/// sync and the webhook path answer the same for the same pair.
///
/// Run with `cd apps/backend && deno test --no-check --allow-read --allow-env
/// supabase/functions/strava-import/other_upload.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
	isCrossProviderDuplicate,
	isDeletedRun,
	isOtherStravaUpload,
	isStoredCopy,
	storedStravaDurationS,
	type TimedEffort,
} from '../_shared/strava.ts';

interface CaseEffort {
	start_s: number;
	distance_m: number;
	duration_s: number;
}
interface Case {
	name: string;
	candidate: CaseEffort;
	held: CaseEffort[];
	other_upload: boolean;
}

const T0 = Date.parse('2026-04-15T07:00:00Z');
const effort = (e: CaseEffort): TimedEffort => ({
	startedAtMs: T0 + e.start_s * 1000,
	distanceM: e.distance_m,
	durationS: e.duration_s,
});

Deno.test('isOtherStravaUpload answers the shared case table', async () => {
	const raw = await Deno.readTextFile(
		new URL('../../../../../fixtures/strava_other_upload_cases.json', import.meta.url),
	);
	const cases = JSON.parse(raw).cases as Case[];
	assert(cases.length >= 16);
	assert(cases.some((c) => c.other_upload) && cases.some((c) => !c.other_upload));
	for (const c of cases) {
		assertEquals(isOtherStravaUpload(effort(c.candidate), c.held.map(effort)), c.other_upload, c.name);
	}
});

Deno.test('isStoredCopy answers the shared case table', async () => {
	const raw = await Deno.readTextFile(
		new URL('../../../../../fixtures/strava_other_upload_cases.json', import.meta.url),
	);
	const cases = JSON.parse(raw).stored_copy_cases as (Omit<Case, 'other_upload'> & { stored_copy: boolean })[];
	assert(cases.length >= 23);
	for (const c of cases) {
		assertEquals(isStoredCopy(effort(c.candidate), c.held.map(effort)), c.stored_copy, c.name);
	}
});

Deno.test('isDeletedRun answers the shared case table', async () => {
	const raw = await Deno.readTextFile(
		new URL('../../../../../fixtures/strava_other_upload_cases.json', import.meta.url),
	);
	type Run = { start_s: number; distance_m: number | null; duration_s: number | null };
	const cases = JSON.parse(raw).deleted_run_cases as { name: string; candidate: Run; deleted: Run; deleted_run: boolean }[];
	assert(cases.length >= 15);
	const run = (r: Run) => effort({ start_s: r.start_s, distance_m: r.distance_m ?? 0, duration_s: r.duration_s ?? 0 });
	for (const c of cases) {
		assertEquals(isDeletedRun(run(c.candidate), run(c.deleted)), c.deleted_run, c.name);
	}
});

Deno.test('isCrossProviderDuplicate answers the shared case table', async () => {
	const raw = await Deno.readTextFile(
		new URL('../../../../../fixtures/strava_other_upload_cases.json', import.meta.url),
	);
	const cases = JSON.parse(raw).cross_provider_cases as {
		name: string;
		candidate: { start_s: number; distance_m: number };
		held: { start_s: number; distance_m: number }[];
		same_run: boolean;
	}[];
	assert(cases.length >= 14);
	const identity = (r: { start_s: number; distance_m: number }) => ({
		startedAtMs: T0 + r.start_s * 1000,
		distanceM: r.distance_m,
	});
	for (const c of cases) {
		assertEquals(isCrossProviderDuplicate(identity(c.candidate), c.held.map(identity)), c.same_run, c.name);
	}
});

Deno.test('isOtherStravaUpload: a candidate with no distance or no readable start is never a copy', () => {
	const held: TimedEffort[] = [{ startedAtMs: T0, distanceM: 0, durationS: 600 }];
	assertEquals(isOtherStravaUpload({ startedAtMs: T0 + 10_000, distanceM: 0, durationS: 600 }, held), false);
	const real: TimedEffort[] = [{ startedAtMs: T0, distanceM: 5000, durationS: 1800 }];
	assertEquals(isOtherStravaUpload({ startedAtMs: NaN, distanceM: 5000, durationS: 1800 }, real), false);
});

Deno.test('storedStravaDurationS is the moving time, else the elapsed time', () => {
	assertEquals(storedStravaDurationS({ moving_time: 1800, elapsed_time: 1900 }), 1800);
	assertEquals(storedStravaDurationS({ moving_time: 0, elapsed_time: 1900 }), 1900);
	assertEquals(storedStravaDurationS({ moving_time: 0, elapsed_time: 0 }), 0);
});
