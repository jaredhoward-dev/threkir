// Cross-provider near-duplicate guard for the Garmin importer. Pre-fix the
// Garmin ZIP importer only deduped against source='garmin' rows, so the same
// activity already present under another source (a Garmin watch auto-uploaded
// to Strava) re-imported as a duplicate.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import {
	isDeletedRun,
	CROSS_PROVIDER_DISTANCE_FRACTION,
	CROSS_PROVIDER_START_TOLERANCE_S,
	isCrossProviderDuplicate,
	isStoredCopy,
	type RunIdentity,
} from './garmin_dedupe';

const ms = (iso: string) => Date.parse(iso);

test('isCrossProviderDuplicate — exact same start + distance matches', () => {
	const existing: RunIdentity[] = [{ startedAtMs: ms('2026-01-01T09:00:00Z'), distanceM: 10000 }];
	assert.equal(
		isCrossProviderDuplicate({ startedAtMs: ms('2026-01-01T09:00:00Z'), distanceM: 10000 }, existing),
		true,
	);
});

test('isCrossProviderDuplicate — same effort across providers (start + distance drift) matches', () => {
	// Strava row from an auto-upload; the Garmin ZIP re-import stamps a
	// slightly different start + total distance.
	const existing: RunIdentity[] = [{ startedAtMs: ms('2026-01-01T09:00:00Z'), distanceM: 10000 }];
	assert.equal(
		isCrossProviderDuplicate({ startedAtMs: ms('2026-01-01T09:02:00Z'), distanceM: 10300 }, existing),
		true,
	);
});

test('isCrossProviderDuplicate — start beyond tolerance is a distinct run', () => {
	const existing: RunIdentity[] = [{ startedAtMs: ms('2026-01-01T09:00:00Z'), distanceM: 10000 }];
	assert.equal(
		isCrossProviderDuplicate({ startedAtMs: ms('2026-01-01T09:05:00Z'), distanceM: 10000 }, existing),
		false,
	);
});

test('isCrossProviderDuplicate — distance beyond fraction is a distinct run', () => {
	const existing: RunIdentity[] = [{ startedAtMs: ms('2026-01-01T09:00:00Z'), distanceM: 10000 }];
	assert.equal(
		isCrossProviderDuplicate({ startedAtMs: ms('2026-01-01T09:00:20Z'), distanceM: 12000 }, existing),
		false,
	);
});

test('isCrossProviderDuplicate — empty history + non-finite start never matches', () => {
	assert.equal(
		isCrossProviderDuplicate({ startedAtMs: ms('2026-01-01T09:00:00Z'), distanceM: 10000 }, []),
		false,
	);
	assert.equal(
		isCrossProviderDuplicate({ startedAtMs: NaN, distanceM: 10000 }, [
			{ startedAtMs: ms('2026-01-01T09:00:00Z'), distanceM: 10000 },
		]),
		false,
	);
});

test('cross-provider tolerances match the Deno twin', () => {
	assert.equal(CROSS_PROVIDER_START_TOLERANCE_S, 180);
	assert.equal(CROSS_PROVIDER_DISTANCE_FRACTION, 0.05);
});

test('isCrossProviderDuplicate answers the case table the worker, the sync and the phone replay', () => {
	type Held = { start_s: number; distance_m: number };
	const { cross_provider_cases: cases } = JSON.parse(
		readFileSync(new URL('../../../../../fixtures/strava_other_upload_cases.json', import.meta.url), 'utf8'),
	) as { cross_provider_cases: { name: string; candidate: Held; held: Held[]; same_run: boolean }[] };
	assert.ok(cases.length >= 14);
	const t0 = ms('2026-04-15T07:00:00Z');
	const identity = (r: Held): RunIdentity => ({ startedAtMs: t0 + r.start_s * 1000, distanceM: r.distance_m });
	for (const c of cases) {
		assert.equal(isCrossProviderDuplicate(identity(c.candidate), c.held.map(identity)), c.same_run, c.name);
	}
});

test('isStoredCopy answers the case table the worker, the sync and the phone replay', () => {
	type Held = { start_s: number; distance_m: number; duration_s: number };
	const { stored_copy_cases: cases } = JSON.parse(
		readFileSync(new URL('../../../../../fixtures/strava_other_upload_cases.json', import.meta.url), 'utf8'),
	) as { stored_copy_cases: { name: string; candidate: Held; held: Held[]; stored_copy: boolean }[] };
	assert.ok(cases.length >= 23);
	const t0 = ms('2026-04-15T07:00:00Z');
	const effort = (r: Held) => ({
		startedAtMs: t0 + r.start_s * 1000,
		distanceM: r.distance_m,
		durationS: r.duration_s,
	});
	for (const c of cases) {
		assert.equal(isStoredCopy(effort(c.candidate), c.held.map(effort)), c.stored_copy, c.name);
	}
});

test('a deleted run is known by its second, or by its start and distance', () => {
	const at = ms('2026-04-09T07:00:00Z');
	const file = { startedAt: new Date(at).toISOString(), distancesM: [5000], durationS: 1800 };
	const deleted = (laterMs: number, distanceM: number | null) =>
		isDeletedRun(file, [{ itemDate: new Date(at + laterMs).toISOString(), distanceM, durationS: 1800 }]);
	assert.equal(deleted(900, 9000), true);
	assert.equal(deleted(900, null), true);
	assert.equal(deleted(1000, null), false);
	assert.equal(deleted(180_000, 5200), true);
	assert.equal(deleted(180_000, 5300), false);
	assert.equal(deleted(181_000, 5000), false);
	assert.equal(isDeletedRun(file, [{ itemDate: null, distanceM: 5000, durationS: 1800 }]), false);
});

test('isDeletedRun answers the case table the phone replays', () => {
	type Known = { start_s: number; distance_m: number | null; duration_s: number | null };
	const cases = JSON.parse(
		readFileSync(new URL('../../../../../fixtures/strava_other_upload_cases.json', import.meta.url), 'utf8'),
	).deleted_run_cases as Array<{
		name: string;
		candidate: { start_s: number; distance_m: number; duration_s: number };
		deleted: Known;
		deleted_run: boolean;
	}>;
	assert.ok(cases.length >= 15);
	const at = (s: number) => new Date(ms('2026-04-09T07:00:00Z') + s * 1000).toISOString();
	for (const { name, candidate, deleted, deleted_run } of cases) {
		assert.equal(
			isDeletedRun(
				{ startedAt: at(candidate.start_s), distancesM: [candidate.distance_m], durationS: candidate.duration_s },
				[{ itemDate: at(deleted.start_s), distanceM: deleted.distance_m, durationS: deleted.duration_s }],
			),
			deleted_run,
			name,
		);
	}
});
