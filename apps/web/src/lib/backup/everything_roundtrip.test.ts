// The "Everything" download of one account, as the Go builder writes it,
// through the web restore into another account (issue #1638). The archive is
// `apps/job_worker/internal/dataexport/testdata/everything_export.zip`, which
// `everything_fixture_test.go` holds to the builder's own output, so this
// reads what the server sends and not a copy of it written here.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

import type { JsonObject } from '../types';
import { DbError } from '../core/supabase_error';
import { openZip } from '../core/zip_archive';
import { parseBackupArchive } from './backup_reader';
import { restoreOrchestrate, RUN_FILL_COLUMNS, type RestoreBackend } from './restore_orchestrator';
import { buildRunsCsv, RUNS_CSV_COLUMNS } from './runs_csv';

const ARCHIVE = new Uint8Array(
	readFileSync(
		fileURLToPath(
			new URL('../../../../job_worker/internal/dataexport/testdata/everything_export.zip', import.meta.url)
		)
	)
);
const ALICE = '00000000-0000-4000-8000-00000000000a';
const BEN = '00000000-0000-4000-8000-00000000000b';
const LOST_TRACK_RUN = '22222222-2222-4222-8222-000000000004';

/// A stand-in database with the rules a restore meets in the real one: a row
/// id belongs to one account, a run's route has to exist, and an
/// `external_id` is used once per account.
class Database {
	runs = new Map<string, JsonObject>();
	routes = new Map<string, JsonObject>();
	gym = new Map<string, JsonObject>();
	food = new Map<string, JsonObject>();
	files = new Map<string, Uint8Array>();
	profiles = new Map<string, JsonObject>();

	private put(table: Map<string, JsonObject>, row: JsonObject, uid: string) {
		const held = table.get(row.id as string);
		if (held && held.user_id !== uid) throw new DbError('new row violates row-level security', '42501');
		table.set(row.id as string, { ...held, ...row });
	}

	owned(table: Map<string, JsonObject>, uid: string): JsonObject[] {
		return [...table.values()].filter((r) => r.user_id === uid);
	}

	as(uid: string, consented = true): RestoreBackend {
		const ids = (t: Map<string, JsonObject>) => new Set(this.owned(t, uid).map((r) => r.id as string));
		return {
			upsertProfile: async (row) => void this.profiles.set(uid, row),
			upsertSettings: async () => {},
			healthDataConsented: async () => consented,
			uploadTrack: async (path, bytes) => void this.files.set(path, bytes),
			uploadHeartRate: async (path, bytes) => void this.files.set(path, bytes),
			fetchValidEventIds: async () => new Set(),
			fetchGoneOnStrava: async () => new Set(),
			fetchOwned: async () => ({
				runIds: ids(this.runs),
				runIdByExternalId: new Map(
					this.owned(this.runs, uid)
						.filter((r) => typeof r.external_id === 'string')
						.map((r) => [r.external_id as string, r.id as string])
				),
				trashedRuns: new Map(),
				filledByRunId: new Map(
					this.owned(this.runs, uid).map(
						(r) => [r.id as string, new Set(RUN_FILL_COLUMNS.filter((key) => r[key]))] as const
					)
				),
				restoredAtByRunId: new Map(
					this.owned(this.runs, uid).flatMap((r) => {
						const at = (r.metadata as JsonObject | undefined)?.restored_at;
						return typeof at === 'string' ? [[r.id as string, at] as const] : [];
					})
				),
				runIdentities: this.owned(this.runs, uid).map((r) => ({
					startedAtMs: Date.parse(String(r.started_at)),
					distanceM: Number(r.distance_m ?? 0),
					durationS: Number(r.duration_s ?? 0)
				})),
				routeIds: ids(this.routes),
				gymWorkoutIds: ids(this.gym),
				gymVersionsWithoutSets: new Map(),
				foodIds: ids(this.food)
			}),
			upsertRoute: async (row) => this.put(this.routes, row, uid),
			upsertRun: async (row) => {
				if (row.route_id && !this.routes.has(row.route_id as string)) {
					throw new DbError(
						'insert or update on table "runs" violates foreign key constraint "runs_route_id_fkey"',
						'23503'
					);
				}
				const clash = this.owned(this.runs, uid).find(
					(r) => r.external_id && r.external_id === row.external_id && r.id !== row.id
				);
				if (clash) throw new DbError('duplicate key value', '23505');
				this.put(this.runs, row, uid);
				return true;
			},
			fillRun: async (id, fill) => {
				if (this.runs.get(id)?.user_id !== uid) return false;
				this.put(this.runs, { ...fill, id }, uid);
				return true;
			},
			upsertGymWorkout: async (row) => this.put(this.gym, row, uid),
			upsertGymSets: async () => {},
			fillGymSets: async () => false,
			upsertFood: async (rows) => {
				for (const r of rows) this.put(this.food, r, uid);
			}
		};
	}
}

async function restoreInto(db: Database, uid: string, consented = true) {
	return restoreOrchestrate(await parseBackupArchive(ARCHIVE), uid, db.as(uid, consented));
}

async function archivedRuns(): Promise<JsonObject[]> {
	return JSON.parse((await (await openZip(ARCHIVE)).text('runs.json')) ?? '[]') as JsonObject[];
}

/// What a runner would call the same history: each run's start, length, time,
/// kind and who may see it, oldest first.
function history(rows: JsonObject[]): JsonObject[] {
	return rows
		.map((r) => ({
			started_at: r.started_at,
			distance_m: r.distance_m,
			duration_s: r.duration_s,
			activity_type: r.activity_type,
			is_public: r.is_public,
			followers_only: r.followers_only,
			title: (r.metadata as JsonObject | null)?.title ?? null
		}))
		.sort((a, b) => String(a.started_at).localeCompare(String(b.started_at)));
}

test('the fixture is one account with public, private and followers-only runs', async () => {
	const runs = await archivedRuns();
	assert.equal(runs.length, 4);
	assert.deepEqual(new Set(runs.map((r) => r.is_public)), new Set([true, false]));
	assert.ok(runs.some((r) => r.followers_only === true));
	assert.ok(runs.every((r) => !('user_id' in r)));
});

test('Everything restored into another account gives the same history back', async () => {
	const db = new Database();
	const result = await restoreInto(db, BEN);

	assert.deepEqual(result.warnings, []);
	assert.equal(result.copied, true);
	assert.equal(result.runsImported, 4);
	assert.equal(result.routesImported, 1);
	assert.equal(result.gymWorkoutsImported, 1);
	assert.equal(result.foodLogImported, 1);

	const mine = db.owned(db.runs, BEN);
	assert.deepEqual(history(mine), history(await archivedRuns()));
	assert.equal(db.runs.size, 4);

	const archivedIds = new Set((await archivedRuns()).map((r) => r.id));
	for (const r of mine) {
		assert.ok(!archivedIds.has(r.id), 'a copy has its own id');
		for (const path of [r.track_url, r.hr_series_url]) {
			if (path === undefined) continue;
			assert.ok(String(path).startsWith(`${BEN}/${r.id}.`), `${path} is in the new owner's folder`);
			assert.ok(db.files.has(path as string), `${path} was uploaded`);
		}
		if (r.route_id) assert.equal(db.routes.get(r.route_id as string)?.user_id, BEN);
	}
	assert.equal(mine.filter((r) => r.track_url !== undefined).length, 2);
	assert.equal(mine.filter((r) => r.hr_series_url !== undefined).length, 1);
	assert.ok([...db.files.keys()].every((path) => path.startsWith(`${BEN}/`)));
});

test('nobody can see more of a restored run than the archive allowed', async () => {
	const db = new Database();
	await restoreInto(db, BEN);

	const before = new Map((await archivedRuns()).map((r) => [r.started_at, r]));
	for (const r of db.owned(db.runs, BEN)) {
		const was = before.get(r.started_at)!;
		assert.equal(r.is_public, was.is_public);
		assert.equal(r.followers_only, was.followers_only);
		assert.equal(r.safety_audience, was.safety_audience);
	}
	assert.equal(db.owned(db.runs, BEN).filter((r) => r.is_public === false).length, 3);
});

test('restoring Everything twice adds nothing the second time', async () => {
	const db = new Database();
	await restoreInto(db, BEN);
	const once = { runs: [...db.runs.keys()], routes: [...db.routes.keys()], files: [...db.files.keys()] };

	const again = await restoreInto(db, BEN);

	assert.deepEqual(again.warnings, []);
	assert.deepEqual([...db.runs.keys()], once.runs);
	assert.deepEqual([...db.routes.keys()], once.routes);
	assert.deepEqual([...db.files.keys()], once.files);
	assert.equal(db.gym.size, 1);
	assert.equal(db.food.size, 1);
	assert.equal(again.gymWorkoutsImported, 0);
	assert.equal(again.foodLogImported, 0);
});

test('restored into the account it came from, every run keeps its id', async () => {
	const db = new Database();
	const result = await restoreInto(db, ALICE);

	assert.equal(result.copied, false);
	assert.deepEqual(
		[...db.runs.keys()].sort(),
		(await archivedRuns()).map((r) => r.id as string).sort()
	);
	await restoreInto(db, ALICE);
	assert.equal(db.runs.size, 4);
});

test('a run the new account already has from Strava is left alone, not doubled', async () => {
	const db = new Database();
	const held = { id: 'held', user_id: BEN, external_id: 'strava:9001', is_public: false, metadata: { title: 'Mine' } };
	db.runs.set('held', held);

	const result = await restoreInto(db, BEN);

	assert.equal(result.runsAlreadyHere, 1);
	assert.equal(result.runsImported, 3);
	assert.equal(db.owned(db.runs, BEN).length, 4);
	assert.deepEqual(db.runs.get('held'), held);
});

test('the track the export could not fetch is said, and its run still comes back', async () => {
	const db = new Database();
	const result = await restoreInto(db, BEN);

	assert.equal(result.archiveIncomplete, true);
	assert.deepEqual(result.archiveIncompleteSections, ['tracks']);
	const parsed = await parseBackupArchive(ARCHIVE);
	assert.deepEqual(parsed.manifest.missing, [
		{ file: `tracks/${LOST_TRACK_RUN}.json.gz`, run_id: LOST_TRACK_RUN }
	]);
	const lost = db.owned(db.runs, BEN).find((r) => r.started_at === '2026-06-04T06:00:00+00:00')!;
	assert.equal(lost.distance_m, 6000);
	assert.ok(!('track_url' in lost), 'no path to a file that was never uploaded');
});

test('heart rate stays out of an account that has not agreed to keep it', async () => {
	const db = new Database();
	await restoreInto(db, BEN, false);

	assert.equal(db.owned(db.runs, BEN).length, 4);
	assert.ok(![...db.files.keys()].some((path) => path.endsWith('.hr.json.gz')));
	assert.equal(db.food.size, 0);
});

test("the profile lands on the new account without the old one's plan", async () => {
	const db = new Database();
	const result = await restoreInto(db, BEN);

	assert.equal(result.profileRestored, true);
	const profile = db.profiles.get(BEN)!;
	assert.equal(profile.id, BEN);
	assert.equal(profile.display_name, 'Alice');
	assert.ok(!('subscription_tier' in profile));
});

test('the list of runs made after a restore names every run, so a reader of it can skip them', async () => {
	const db = new Database();
	await restoreInto(db, BEN);
	const mine = db.owned(db.runs, BEN);

	const [header, ...lines] = buildRunsCsv(mine, { includeHeartRate: false }).trimEnd().split('\n');

	const idColumn = header.split(',').indexOf('run_id');
	assert.equal(idColumn, RUNS_CSV_COLUMNS.indexOf('run_id'));
	assert.equal(lines.length, 4);
	const plain = lines.filter((line) => !line.includes('"'));
	assert.equal(plain.length, 3);
	const ids = new Set(mine.map((r) => r.id));
	for (const line of plain) assert.ok(ids.has(line.split(',')[idColumn]));
	assert.ok(lines.some((line) => line.endsWith(',strava:9001')));
});

test('a run hidden since the download stays hidden when the download is restored', async () => {
	const db = new Database();
	await restoreInto(db, ALICE);
	const shown = db.owned(db.runs, ALICE).find((r) => r.is_public === true && r.followers_only === false)!;
	const route = db.owned(db.routes, ALICE)[0];
	db.runs.set(shown.id as string, { ...shown, is_public: false, metadata: { title: 'Edited' } });
	db.routes.set(route.id as string, { ...route, is_public: true });
	db.runs.delete(LOST_TRACK_RUN);

	const result = await restoreInto(db, ALICE);

	assert.deepEqual(result.warnings, []);
	const after = db.runs.get(shown.id as string)!;
	assert.equal(after.is_public, false);
	assert.equal((after.metadata as JsonObject).title, 'River, "long" loop');
	assert.equal(db.routes.get(route.id as string)!.is_public, true);
	assert.equal(db.runs.get(LOST_TRACK_RUN)!.is_public, false, 'a run put back takes the file\'s audience');
	assert.equal(db.runs.size, 4);
});
