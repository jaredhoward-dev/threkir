// A whole backup through the real writer, reader and restore, into a stand-in
// database that keeps the rules the real one does: a row id belongs to one
// account, a run's route has to exist, and an `external_id` is used once per
// account. Phone twin: `apps/mobile_android/test/backup_accounts_test.dart`.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import type { JsonObject } from '../types';
import { DbError } from '../core/supabase_error';
import { buildBackupZip } from './backup_writer';
import { isBackupFromAnotherAccount, parseBackupArchive } from './backup_reader';
import { restoredCopyId } from './copy_id';
import { restoreOrchestrate, RUN_FILL_COLUMNS, type RestoreBackend, type RunFill } from './restore_orchestrator';

const ALICE = '00000000-0000-4000-8000-00000000000a';
const BEN = '00000000-0000-4000-8000-00000000000b';
const ROUTE = '33333333-3333-4333-8333-000000000001';
const run = (n: number) => `22222222-2222-4222-8222-00000000000${n}`;
const WORKOUT = '44444444-4444-4444-8444-000000000001';
const FOOD = '66666666-6666-4666-8666-000000000001';

class Database {
	trash = new Set<string>();
	runs = new Map<string, JsonObject>();
	routes = new Map<string, JsonObject>();
	gym = new Map<string, JsonObject>();
	sets = new Map<string, JsonObject>();
	food = new Map<string, JsonObject>();
	files = new Map<string, Uint8Array>();
	/** What another device does between the read and the write. */
	beforeFill?: () => void;

	private put(table: Map<string, JsonObject>, row: JsonObject, uid: string) {
		const held = table.get(row.id as string);
		if (held && held.user_id !== uid) throw new DbError('new row violates row-level security', '42501');
		table.set(row.id as string, { ...held, ...row });
	}

	owned(table: Map<string, JsonObject>, uid: string): JsonObject[] {
		return [...table.values()].filter((r) => r.user_id === uid);
	}

	setsOf(workout: string): JsonObject[] {
		return [...this.sets.values()].filter((s) => s.workout_id === workout);
	}

	private refuseDeadLinks(row: JsonObject | RunFill) {
		for (const link of ['route_id', 'race_listing_id']) {
			if ((row as JsonObject)[link] && !(link === 'route_id' && this.routes.has((row as JsonObject)[link] as string))) {
				throw new DbError(
					`insert or update on table "runs" violates foreign key constraint "runs_${link}_fkey"`,
					'23503'
				);
			}
		}
	}

	as(uid: string, consented = true): RestoreBackend {
		const ids = (t: Map<string, JsonObject>) => new Set(this.owned(t, uid).map((r) => r.id as string));
		return {
			upsertProfile: async () => {},
			upsertSettings: async () => {},
			healthDataConsented: async () => consented,
			uploadTrack: async (path, bytes) => void this.files.set(path, bytes),
			uploadHeartRate: async (path, bytes) => void this.files.set(path, bytes),
			fetchValidEventIds: async () => new Set(),
			fetchGoneOnStrava: async () => new Set(),
			fetchOwned: async () => ({
				runIds: ids(this.runs),
				trashedRuns: new Map([...this.trash].map((id) => [id, { itemDate: null, distanceM: null, durationS: null }])),
				runIdByExternalId: new Map(
					this.owned(this.runs, uid)
						.filter((r) => typeof r.external_id === 'string')
						.map((r) => [r.external_id as string, r.id as string])
				),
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
				gymVersionsWithoutSets: new Map(
					this.owned(this.gym, uid)
						.filter((w) => this.setsOf(w.id as string).length === 0)
						.map((w) => [w.id as string, String(w.last_modified_at)])
				),
				foodIds: ids(this.food)
			}),
			upsertRoute: async (row) => this.put(this.routes, row, uid),
			upsertRun: async (row) => {
				this.refuseDeadLinks(row);
				const clash = this.owned(this.runs, uid).find(
					(r) => r.external_id && r.external_id === row.external_id && r.id !== row.id
				);
				if (clash) throw new DbError('duplicate key value', '23505');
				this.put(this.runs, row, uid);
				return true;
			},
			fillRun: async (id, fill) => {
				if (this.runs.get(id)?.user_id !== uid) return false;
				this.refuseDeadLinks(fill);
				this.put(this.runs, { ...fill, id }, uid);
				return true;
			},
			upsertGymWorkout: async (row) => this.put(this.gym, row, uid),
			upsertGymSets: async (rows) => {
				for (const r of rows) this.sets.set(r.id as string, r);
			},
			// As `save_gym_workout_edit` compares them.
			fillGymSets: async (id, version, sets) => {
				this.beforeFill?.();
				const held = this.gym.get(id);
				if (held?.user_id !== uid || held.last_modified_at !== version || this.setsOf(id).length > 0) return false;
				held.last_modified_at = '2027-01-01T00:00:00Z';
				sets.forEach((s, i) => this.sets.set(`${id}/${i}`, { ...s, id: `${id}/${i}`, workout_id: id, set_index: i }));
				return true;
			},
			upsertFood: async (rows) => {
				for (const r of rows) this.put(this.food, r, uid);
			}
		};
	}
}

const GZ = new Uint8Array([0x1f, 0x8b, 1]);

async function backupOf(uid = ALICE): Promise<Uint8Array> {
	const row = (n: number, over: JsonObject = {}): JsonObject => ({
		id: run(n),
		started_at: `2026-06-0${n}T06:00:00Z`,
		duration_s: 600,
		distance_m: 1000,
		source: 'app',
		activity_type: 'run',
		metadata: {},
		...over
	});
	const archive = await buildBackupZip({
		runsOut: [
			row(1, { is_public: true, route_id: ROUTE, track_url: `${uid}/${run(1)}.json.gz` }),
			row(2, { hr_series_url: `${uid}/${run(2)}.hr.json.gz` }),
			row(3, { external_id: 'strava:3', race_listing_id: '99999999-9999-4999-8999-999999999999' })
		],
		routesOut: [
			{
				id: ROUTE,
				name: 'Loop',
				slug: 'loop',
				waypoints: [
					{ lat: 1, lng: 1 },
					{ lat: 1, lng: 1.01 }
				],
				distance_m: 1000
			}
		],
		gymWorkoutsOut: [{ id: WORKOUT, title: 'Legs', started_at: '2026-06-01T06:00:00Z', set_count: 2 }],
		gymSetsOut: [
			{ id: 's1', workout_id: WORKOUT, set_index: 0, exercise_name: 'Squat', reps: 5, weight_kg: 100 },
			{ id: 's2', workout_id: WORKOUT, set_index: 1, exercise_name: 'Squat', reps: 5, weight_kg: 105 }
		],
		foodLogOut: [{ id: FOOD, item_name: 'Oats', started_at: '2026-06-01T06:00:00Z' }],
		profile: null,
		settingsPrefs: {},
		userId: uid,
		exportedFrom: 'web',
		runsWithTracks: [{ id: run(1), track_url: `${uid}/${run(1)}.json.gz` }],
		runsWithHeartRate: [{ id: run(2), hr_series_url: `${uid}/${run(2)}.hr.json.gz` }],
		fetchTrackBytes: async () => GZ
	});
	assert.deepEqual(archive.incomplete, []);
	return new Uint8Array(await archive.blob.arrayBuffer());
}

async function restoreInto(db: Database, uid: string, file: Uint8Array, consented = true) {
	return restoreOrchestrate(await parseBackupArchive(file), uid, db.as(uid, consented));
}

test('into an empty account everything lands, runs on saved routes included', async () => {
	const db = new Database();
	const result = await restoreInto(db, ALICE, await backupOf());

	assert.deepEqual(result.warnings, []);
	assert.equal(result.copied, false);
	assert.equal(result.runsImported, 3);
	assert.equal(result.routesImported, 1);
	assert.equal(db.runs.get(run(1))!.route_id, ROUTE);
	assert.equal(db.runs.get(run(1))!.is_public, true, 'a public run comes back public');
	assert.equal(db.runs.get(run(2))!.is_public, undefined, 'and nothing else is opened');
	assert.equal(db.runs.get(run(2))!.hr_series_url, `${ALICE}/${run(2)}.hr.json.gz`);
	assert.ok(db.files.has(`${ALICE}/${run(2)}.hr.json.gz`));
	assert.equal('race_listing_id' in db.runs.get(run(3))!, false, 'a race that is gone costs the link, not the run');
	assert.equal(result.gymWorkoutsImported, 1);
	assert.equal(result.foodLogImported, 1);
	assert.deepEqual([...db.sets.values()].map((s) => s.weight_kg), [100, 105]);
});

test('into another account while the first still exists, the rows land as copies', async () => {
	const db = new Database();
	const file = await backupOf();
	await restoreInto(db, ALICE, file);
	const result = await restoreInto(db, BEN, file);

	assert.deepEqual(result.warnings, []);
	assert.equal(result.copied, true);
	assert.equal(result.runsImported, 3);
	const route = db.owned(db.routes, BEN)[0];
	assert.notEqual(route.id, ROUTE);
	assert.equal('slug' in route, false, 'the public address stays with the original');
	const copied = await restoredCopyId(BEN, run(1));
	assert.equal(db.runs.get(copied)!.route_id, route.id, 'the run follows the copied route');
	assert.equal(db.runs.get(copied)!.track_url, `${BEN}/${copied}.json.gz`);
	assert.equal(db.owned(db.gym, BEN).length, 1);
	assert.equal(db.sets.size, 4);
	assert.equal(db.owned(db.food, BEN).length, 1);
	assert.equal(db.runs.get(run(1))!.user_id, ALICE, 'the original is untouched');
});

test('a run a CSV brought back first takes its map from the backup', async () => {
	for (const uid of [ALICE, BEN]) {
		const db = new Database();
		const copy = await restoredCopyId(uid, run(1));
		db.runs.set(copy, {
			id: copy,
			user_id: uid,
			external_id: 'csv:2026-06-01T06:00:00Z-1000-600',
			started_at: '2026-06-01T06:00:00Z',
			distance_m: 1000
		});
		const result = await restoreInto(db, uid, await backupOf());
		assert.deepEqual(result.warnings, []);
		assert.equal(result.runsImported, 3);
		assert.equal(db.owned(db.runs, uid).length, 3);
		assert.equal(db.runs.get(copy)!.track_url, `${uid}/${copy}.json.gz`);
	}
});

test('a copy edited since keeps every edit and only gains what it lacks', async () => {
	for (const uid of [ALICE, BEN]) {
		const db = new Database();
		const file = await backupOf();
		const copy = await restoredCopyId(uid, run(1));
		const edited = {
			id: copy,
			user_id: uid,
			external_id: 'csv:2026-06-01T06:00:00Z-1000-600',
			started_at: '2026-06-01T06:00:00Z',
			distance_m: 1200,
			duration_s: 700,
			activity_type: 'walk',
			is_dnf: true,
			is_public: false,
			metadata: { title: 'My own title', notes: 'Windy', imported_from: 'csv' }
		};
		db.runs.set(copy, edited);
		const first = await restoreInto(db, uid, file);
		const { track_url, route_id, ...rest } = db.runs.get(copy)!;
		assert.deepEqual(rest, edited);
		assert.equal(track_url, `${uid}/${copy}.json.gz`);
		assert.ok(db.routes.has(route_id as string));
		assert.equal(first.runsImported, 3);
		assert.equal(first.runsAlreadyHere, 0);

		const before = structuredClone(db.runs.get(copy));
		const again = await restoreInto(db, uid, file);
		assert.deepEqual(db.runs.get(copy), before);
		assert.equal(again.runsAlreadyHere, uid === BEN ? 3 : 1);
		assert.deepEqual(again.warnings, []);
	}
});

test('a copy with a map, a heart-rate file and links keeps its own', async () => {
	const db = new Database();
	const mine = new Uint8Array([9]);
	for (const n of [1, 2]) {
		const copy = await restoredCopyId(ALICE, run(n));
		db.runs.set(copy, {
			id: copy,
			user_id: ALICE,
			started_at: `2026-06-0${n}T06:00:00Z`,
			distance_m: 1000,
			track_url: `${ALICE}/${copy}.json.gz`,
			hr_series_url: `${ALICE}/${copy}.hr.json.gz`,
			route_id: 'my-route'
		});
		db.files.set(`${ALICE}/${copy}.json.gz`, mine);
		db.files.set(`${ALICE}/${copy}.hr.json.gz`, mine);
	}
	const before = structuredClone(db.runs);
	const result = await restoreInto(db, ALICE, await backupOf());
	for (const [id, row] of before) assert.deepEqual(db.runs.get(id), row);
	assert.ok([...db.files.values()].every((bytes) => bytes === mine));
	assert.equal(result.runsAlreadyHere, 2);
	assert.equal(result.tracksUploaded, 0);
});

test('a copy gains a heart-rate file only with consent', async () => {
	for (const consented of [true, false]) {
		const db = new Database();
		const copy = await restoredCopyId(ALICE, run(2));
		db.runs.set(copy, { id: copy, user_id: ALICE, started_at: '2026-06-02T06:00:00Z', distance_m: 1000 });
		const result = await restoreInto(db, ALICE, await backupOf(), consented);
		assert.equal('hr_series_url' in db.runs.get(copy)!, consented);
		assert.equal(result.runsAlreadyHere, consented ? 0 : 1);
	}
});

test('a copy whose race is gone gains nothing and is not refused', async () => {
	const db = new Database();
	const copy = await restoredCopyId(ALICE, run(3));
	db.runs.set(copy, { id: copy, user_id: ALICE, external_id: 'strava:3' });
	const result = await restoreInto(db, ALICE, await backupOf());
	assert.deepEqual(result.warnings, []);
	assert.equal(result.runsAlreadyHere, 1);
	assert.deepEqual(db.runs.get(copy), { id: copy, user_id: ALICE, external_id: 'strava:3' });
});

test('a route only another account holds is never linked', async () => {
	const db = new Database();
	const file = await backupOf();
	await restoreInto(db, ALICE, file);
	const archive = { ...(await parseBackupArchive(file)), routes: [] };
	const restore = () => restoreOrchestrate(archive, BEN, db.as(BEN, true));
	const copy = await restoredCopyId(BEN, run(1));
	for (const held of [true, false]) {
		db.runs.delete(copy);
		if (held) {
			db.runs.set(copy, { id: copy, user_id: BEN, started_at: '2026-06-01T06:00:00Z', distance_m: 1000 });
		}
		const result = await restore();
		assert.deepEqual(result.warnings, []);
		assert.ok(db.runs.get(copy)!.track_url);
		assert.equal(db.runs.get(copy)!.route_id, undefined);
	}
	const mine = await restoredCopyId(BEN, ROUTE);
	db.routes.set(mine, { id: mine, user_id: BEN });
	await restore();
	assert.equal(db.runs.get(copy)!.route_id, mine);
});

test('when Recently deleted cannot be read, nothing is restored', async () => {
	const db = new Database();
	const backend = db.as(ALICE, true);
	backend.fetchOwned = async () => {
		throw new Error('offline');
	};
	await assert.rejects(restoreOrchestrate(await parseBackupArchive(await backupOf()), ALICE, backend));
	assert.equal(db.runs.size + db.routes.size + db.files.size, 0);
});

test('a copy in Recently deleted is left there, not added under the first id', async () => {
	for (const uid of [ALICE, BEN]) {
		const db = new Database();
		db.trash.add(await restoredCopyId(uid, run(1)));
		const result = await restoreInto(db, uid, await backupOf());
		assert.equal(result.runsInTrash, 1);
		assert.equal(result.runsImported, 2);
		assert.equal(db.owned(db.runs, uid).length, 2);
		assert.equal(db.files.size, 1, 'only the heart-rate file of the second run');
	}
});

test('restoring the same file twice adds nothing the second time', async () => {
	const db = new Database();
	const file = await backupOf();
	for (const uid of [ALICE, ALICE, BEN, BEN]) await restoreInto(db, uid, file);
	assert.equal(db.runs.size, 6);
	assert.equal(db.routes.size, 2);
	assert.equal(db.gym.size, 2);
	assert.equal(db.sets.size, 4);
	assert.equal(db.food.size, 2);
});

test('a run the account already imported itself is skipped, not refused', async () => {
	const db = new Database();
	db.runs.set('mine', { id: 'mine', user_id: BEN, external_id: 'strava:3' });
	const result = await restoreInto(db, BEN, await backupOf());
	assert.equal(result.runsAlreadyHere, 1);
	assert.equal(result.runsImported, 2);
	assert.deepEqual(result.warnings, []);
});

test('a run the account has from another source is skipped, whatever its id', async () => {
	const db = new Database();
	db.runs.set('synced', {
		id: 'synced',
		user_id: BEN,
		external_id: 'strava:77',
		started_at: '2026-06-02T06:01:30Z',
		distance_m: 1030
	});
	const result = await restoreInto(db, BEN, await backupOf());
	assert.equal(result.runsAlreadyHere, 1);
	assert.equal(result.runsImported, 2);
	assert.equal(db.owned(db.runs, BEN).length, 3);
	assert.equal(db.files.has(`${BEN}/${await restoredCopyId(BEN, run(2))}.hr.json.gz`), false);
});

test('a lap that began after one the account holds had ended comes back', async () => {
	for (const [duration_s, already] of [[60, 0], [91, 1]]) {
		const db = new Database();
		db.runs.set('lap', { id: 'lap', user_id: BEN, started_at: '2026-06-02T05:58:30Z', distance_m: 1000, duration_s });
		const result = await restoreInto(db, BEN, await backupOf());
		assert.equal(result.runsAlreadyHere, already);
		assert.equal(result.runsImported, 3 - already);
	}
});

test('two runs the backup itself holds close together both come back', async () => {
	const db = new Database();
	const file = await backupOf();
	const parsed = await parseBackupArchive(file);
	parsed.runs.push({ ...(parsed.runs[0] as JsonObject), id: run(9), started_at: '2026-06-01T06:01:00Z' });
	const result = await restoreOrchestrate(parsed, ALICE, db.as(ALICE));
	assert.equal(result.runsImported, 4);
});

test('a run brought back is stamped, one still here keeps its own details', async () => {
	const db = new Database();
	const file = await backupOf();
	db.runs.set(run(1), { id: run(1), user_id: ALICE, started_at: '2026-06-01T06:00:00Z', distance_m: 1000 });
	await restoreInto(db, ALICE, file);
	const stamp = (n: number) => (db.runs.get(run(n))!.metadata as JsonObject).restored_at;
	assert.equal(stamp(1), undefined);
	assert.ok(Number.isFinite(Date.parse(String(stamp(2)))));
	assert.ok(Number.isFinite(Date.parse(String(stamp(3)))));
});

test('restoring the same file again keeps the stamp of the first time', async () => {
	const db = new Database();
	const file = await backupOf();
	await restoreInto(db, ALICE, file);
	const stamps = () =>
		[1, 2, 3].map((n) => (db.runs.get(run(n))!.metadata as JsonObject).restored_at);
	const first = stamps();
	assert.ok(first.every((s) => typeof s === 'string'));
	await new Promise((r) => setTimeout(r, 5));
	await restoreInto(db, ALICE, file);
	assert.deepEqual(stamps(), first);
});

test('without health-data consent the heart-rate file and the food log stay out', async () => {
	const db = new Database();
	const result = await restoreInto(db, ALICE, await backupOf(), false);
	assert.equal(result.runsImported, 3);
	assert.equal('hr_series_url' in db.runs.get(run(2))!, false);
	assert.equal(result.foodLogImported, 0);
	assert.equal(result.gymWorkoutsImported, 1);
});

test('gym and food from an older phone backup restore too', async () => {
	const { ZipWriter, BlobWriter, TextReader } = await import('@zip.js/zip.js');
	const zip = new ZipWriter(new BlobWriter());
	const add = (name: string, body: unknown) => zip.add(name, new TextReader(JSON.stringify(body)));
	await add('manifest.json', { format: 'run-app-backup', version: 1, exported_by_user_id: ALICE });
	await add('gym_workouts.json', [
		{
			row: { id: WORKOUT, title: 'Legs', started_at: '2026-06-01T06:00:00Z' },
			sets: [{ exercise_name: 'Squat', reps: 5 }],
			sync_state: 'synced'
		}
	]);
	await add('food_log.json', [{ row: { id: FOOD, item_name: 'Oats' }, sync_state: 'synced' }]);
	const db = new Database();
	const result = await restoreInto(db, ALICE, new Uint8Array(await (await zip.close()).arrayBuffer()));
	assert.deepEqual(result.warnings, []);
	assert.equal(db.gym.get(WORKOUT)!.title, 'Legs');
	assert.equal([...db.sets.values()][0].workout_id, WORKOUT);
	assert.equal(db.food.get(FOOD)!.item_name, 'Oats');
});

test('a food entry keeps the product it was logged from', async () => {
	const { ZipWriter, BlobWriter, TextReader } = await import('@zip.js/zip.js');
	const zip = new ZipWriter(new BlobWriter());
	const add = (name: string, body: unknown) => zip.add(name, new TextReader(JSON.stringify(body)));
	await add('manifest.json', { format: 'run-app-backup', version: 1, exported_by_user_id: ALICE });
	await add('food_log.json', [{ id: FOOD, item_name: 'Oats', product_ref: 'off:111' }]);
	const db = new Database();
	const result = await restoreInto(db, ALICE, new Uint8Array(await (await zip.close()).arrayBuffer()));
	assert.deepEqual(result.warnings, []);
	assert.equal(db.food.get(FOOD)!.product_ref, 'off:111');
});

test('the page can tell whose backup it is before asking', async () => {
	const file = await backupOf();
	assert.equal(await isBackupFromAnotherAccount(file, ALICE), false);
	assert.equal(await isBackupFromAnotherAccount(file, BEN), true);
});

test('a copy id is the same on every device', async () => {
	assert.equal(await restoredCopyId(BEN, run(1)), 'e313d526-1856-5c35-9acf-d6c21e100255');
});

const AT = '2026-06-01T07:00:00.123456+00:00';
const LATER = '2026-06-02T07:00:00+00:00';

/// The export worker's shape: each workout carries its own sets.
async function nestedGymBackup(over: Record<string, unknown> = {}, setsFile?: JsonObject[]): Promise<Uint8Array> {
	const { ZipWriter, BlobWriter, TextReader } = await import('@zip.js/zip.js');
	const zip = new ZipWriter(new BlobWriter());
	const add = (name: string, body: unknown) => zip.add(name, new TextReader(JSON.stringify(body)));
	await add('manifest.json', { format: 'run-app-backup', version: 1, exported_by_user_id: ALICE });
	await add('gym_workouts.json', [
		{
			id: WORKOUT,
			title: 'Legs',
			started_at: '2026-06-01T06:00:00Z',
			last_modified_at: AT,
			set_count: 2,
			sets: [
				{ id: 's1', workout_id: WORKOUT, set_index: 0, exercise_name: 'Squat', weight_kg: 100 },
				{ id: 's2', workout_id: WORKOUT, set_index: 1, exercise_name: 'Squat', weight_kg: 105 }
			],
			...over
		}
	]);
	if (setsFile) await add('gym_sets.json', setsFile);
	return new Uint8Array(await (await zip.close()).arrayBuffer());
}

function heldWithoutSets(at = AT): Database {
	const db = new Database();
	db.gym.set(WORKOUT, { id: WORKOUT, user_id: ALICE, title: 'Legs', last_modified_at: at });
	return db;
}

test('a workout an earlier restore left without sets gets them, and once only', async () => {
	const db = heldWithoutSets();
	const file = await nestedGymBackup();
	const first = await restoreInto(db, ALICE, file);
	assert.deepEqual(first.warnings, []);
	assert.equal(first.gymWorkoutsImported, 1);
	assert.deepEqual(db.setsOf(WORKOUT).map((s) => s.weight_kg), [100, 105]);

	const again = await restoreInto(db, ALICE, file);
	assert.equal(again.gymWorkoutsImported, 0);
	assert.equal(db.setsOf(WORKOUT).length, 2);
});

test('sets listed out of order in the file go back in their own order', async () => {
	// Nested in each workout, and in a file of their own.
	for (const separate of [false, true]) {
		const db = heldWithoutSets();
		const sets = [
			{ id: 's2', workout_id: WORKOUT, set_index: 1, exercise_name: 'Bench', weight_kg: 60 },
			{ id: 's1', workout_id: WORKOUT, set_index: 0, exercise_name: 'Squat', weight_kg: 100 }
		];
		const file = separate ? await nestedGymBackup({ sets: undefined }, sets) : await nestedGymBackup({ sets });
		await restoreInto(db, ALICE, file);
		assert.deepEqual(
			db.setsOf(WORKOUT).sort((a, b) => Number(a.set_index) - Number(b.set_index)).map((s) => s.exercise_name),
			['Squat', 'Bench']
		);
	}
});

test('sets the runner took away since the backup stay away', async () => {
	const db = heldWithoutSets(LATER);
	const res = await restoreInto(db, ALICE, await nestedGymBackup());
	assert.equal(res.gymWorkoutsImported, 0);
	assert.equal(db.sets.size, 0);
});

test('a workout with any set keeps just what it has', async () => {
	const db = heldWithoutSets();
	db.sets.set('mine', { id: 'mine', workout_id: WORKOUT, weight_kg: 60 });
	const res = await restoreInto(db, ALICE, await nestedGymBackup());
	assert.equal(res.gymWorkoutsImported, 0);
	assert.deepEqual([...db.sets.keys()], ['mine']);
});

test('a backup with fewer sets than it counts fills nothing', async () => {
	const db = heldWithoutSets();
	await restoreInto(db, ALICE, await nestedGymBackup({ set_count: 3 }));
	assert.equal(db.sets.size, 0);
});

test('a workout changed while the restore ran is left alone', async () => {
	const db = heldWithoutSets();
	db.beforeFill = () => void (db.gym.get(WORKOUT)!.last_modified_at = LATER);
	const res = await restoreInto(db, ALICE, await nestedGymBackup());
	assert.equal(res.gymWorkoutsImported, 0);
	assert.equal(db.sets.size, 0);
});
