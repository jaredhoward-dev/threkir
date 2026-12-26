// Unit tests for the pure backup-archive parsing helpers extracted
// from `backup.ts`. Invocation:
//   npx tsx --test src/lib/backup/backup_reader.test.ts
//
// The Supabase upserts in `restoreBackup` need a live client and
// stay covered by Playwright e2e — these tests pin the parsing +
// pure-transform logic the upsert path consumes.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import JSZip from 'jszip';

import {
	GPX_DOWNLOAD_FORMAT,
	backupRoot,
	isBackupFromAnotherAccount,
	isManifestlessGpxDownload,
	gpxCreatorIn,
	GPX_PROBE_HEAD_BYTES,
	GPX_PROBE_MAX_MEMBER_BYTES,
	parseBackupArchive,
	stripServerManagedProfileFields,
	coalesceRunActivity,
	extractEventIds
} from './backup_reader';
import { BACKUP_FORMAT, BACKUP_VERSION } from './backup_writer';
import { AppError } from '../core/app_error';
import { openZip } from '../core/zip_archive';

interface ArchiveSpec {
	manifest?: object | null;
	runs?: object[];
	routes?: object[];
	profile?: { profile?: object | null; settings_prefs?: object } | null;
	tracks?: Record<string, Uint8Array>;
	manifestSkipped?: boolean;
	/** Every member's name as the zip writes it; the default leaves it alone. */
	named?: (name: string) => string;
	extra?: Record<string, string>;
}

async function buildArchive(spec: ArchiveSpec = {}): Promise<Uint8Array> {
	const real = new JSZip();
	const named = spec.named ?? ((name: string) => name);
	const zip = { file: (name: string, data: string | Uint8Array) => real.file(named(name), data) };
	for (const [name, data] of Object.entries(spec.extra ?? {})) real.file(name, data);
	if (!spec.manifestSkipped) {
		zip.file(
			'manifest.json',
			JSON.stringify(
				spec.manifest ?? {
					format: BACKUP_FORMAT,
					version: BACKUP_VERSION,
					exported_at: '2026-05-11T10:00:00Z'
				}
			)
		);
	}
	if (spec.runs) zip.file('runs.json', JSON.stringify(spec.runs));
	if (spec.routes) zip.file('routes.json', JSON.stringify(spec.routes));
	if (spec.profile !== undefined) {
		zip.file('profile.json', JSON.stringify(spec.profile ?? {}));
	}
	if (spec.tracks) {
		for (const [runId, bytes] of Object.entries(spec.tracks)) {
			zip.file(`tracks/${runId}.json.gz`, bytes);
		}
	}
	// Uint8Array round-trip is the portable choice — Node's
	// `Blob` ↔ JSZip interop occasionally fails on the read side
	// even when the write side accepts `{ type: 'blob' }`. The
	// parser's parameter is widened to accept Uint8Array for
	// exactly this reason (see backup_reader.ts).
	return real.generateAsync({ type: 'uint8array' });
}

// ─────────────────────── parseBackupArchive ───────────────────────

function refusedAs(key: string) {
	return (e: unknown) => e instanceof AppError && e.key === key && e.params === undefined;
}

test('parseBackupArchive: a zip with no manifest is refused as not a backup', async () => {
	const blob = await buildArchive({ manifestSkipped: true, runs: [] });
	await assert.rejects(() => parseBackupArchive(blob), refusedAs('settingsAccount.restoreNotBackup'));
});

test('parseBackupArchive: a manifest naming another format, or holding no object, is refused as not a backup', async () => {
	for (const manifest of [JSON.stringify({ format: 'something-else', version: 1 }), '[]', 'not json {']) {
		const blob = await buildArchive({ manifestSkipped: true, extra: { 'manifest.json': manifest } });
		await assert.rejects(
			() => parseBackupArchive(blob),
			refusedAs('settingsAccount.restoreNotBackup'),
			`not refused as not a backup: ${manifest}`
		);
	}
});

test('parseBackupArchive: a file that is not a zip is refused as not a zip', async () => {
	const text = (body: string) => new TextEncoder().encode(body);
	for (const [label, bytes] of [
		['a GPX file', text('<?xml version="1.0"?><gpx version="1.1" creator="Threkir"></gpx>')],
		['a CSV file', text('Date,Distance\n2026-06-01,5.0\n')],
		['a photo', new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46, 0, 1, 1, 0])],
		['an empty file', new Uint8Array(0)]
	] as const) {
		await assert.rejects(
			() => parseBackupArchive(bytes),
			refusedAs('settingsAccount.restoreNotZip'),
			`${label} was not refused as not a zip`
		);
		assert.equal(await isBackupFromAnotherAccount(bytes, 'owner').catch(() => false), false);
	}
});

const RUN_ID = '0b6f1c1e-5a53-4a52-9d0b-3f1d7c9a2e11';

function gpxBy(creator: string): string {
	return `<?xml version="1.0" encoding="UTF-8"?>\n<gpx version="1.1" creator="${creator}" xmlns="http://www.topografix.com/GPX/1/1">\n  <trk><trkseg><trkpt lat="38.03" lon="-78.48"><time>2026-06-01T06:00:00Z</time></trkpt></trkseg></trk>\n</gpx>\n`;
}

for (const [label, named] of [
	['at the root', (n: string) => n],
	['one folder down', (n: string) => `run-export/${n}`],
	['written with backslashes', (n: string) => `run-export\\${n.replaceAll('/', '\\')}`]
] as const) {
	test(`parseBackupArchive: a GPX-only download from before it had a manifest, ${label}, is named`, async () => {
		const blob = await buildArchive({
			manifestSkipped: true,
			extra: { [named('runs.json')]: '[]', [named(`runs/${RUN_ID}.gpx`)]: gpxBy('Runonward') }
		});
		await assert.rejects(() => parseBackupArchive(blob), refusedAs('settingsAccount.restoreGpxOnly'));
	});
}

test('isManifestlessGpxDownload: the member name and the creator must both be this app\'s', async () => {
	const is = async (members: Record<string, string>) =>
		isManifestlessGpxDownload(await openZip(await buildArchive({ manifestSkipped: true, extra: members })));
	assert.equal(await is({ [`runs/${RUN_ID}.gpx`]: gpxBy('Runonward') }), true);
	assert.equal(await is({ [`runs/${RUN_ID}.gpx`]: gpxBy('Threkir') }), true);
	assert.equal(await is({ [`runs/${RUN_ID}.gpx`]: gpxBy('Garmin Connect') }), false);
	assert.equal(await is({ [`runs/${RUN_ID}.gpx`]: '<gpx><metadata><name>creator="Threkir"</name></metadata></gpx>' }), false);
	assert.equal(await is({ 'activities/12345678901.gpx': gpxBy('Threkir') }), false, 'a file uploaded to Strava from this app');
	assert.equal(await is({ 'DI_CONNECT/DI-Connect-Fitness/activity_1.gpx': gpxBy('Runonward') }), false);
	assert.equal(await is({ [`a/b/runs/${RUN_ID}.gpx`]: gpxBy('Runonward') }), false);
	assert.equal(await is({ 'runs/morning.gpx': gpxBy('Runonward') }), false);
	assert.equal(await is({ 'runs.json': '[]' }), false);
});

test('isManifestlessGpxDownload: a member declared over the bound is not opened and is not recognised', async () => {
	const path = `runs/${RUN_ID}.gpx`;
	const probe = async (size: number) => {
		const asked: number[] = [];
		const answer = await isManifestlessGpxDownload({
			paths: [path],
			size: () => size,
			head: async (_p, maxBytes) => {
				asked.push(maxBytes);
				return new TextEncoder().encode(gpxBy('Threkir'));
			}
		});
		return { answer, asked };
	};
	assert.deepEqual(await probe(GPX_PROBE_MAX_MEMBER_BYTES), { answer: true, asked: [GPX_PROBE_HEAD_BYTES] });
	assert.deepEqual(await probe(GPX_PROBE_MAX_MEMBER_BYTES + 1), { answer: false, asked: [] });
});

test('isManifestlessGpxDownload: reads the head of a large member, and a zip over the bound is refused as before', async () => {
	const padded = gpxBy('Threkir') + ' '.repeat(2 * 1024 * 1024);
	const zip = await openZip(await buildArchive({ manifestSkipped: true, extra: { [`runs/${RUN_ID}.gpx`]: padded } }));
	const head = await zip.head(`runs/${RUN_ID}.gpx`, GPX_PROBE_HEAD_BYTES);
	assert.equal(head?.length, GPX_PROBE_HEAD_BYTES);
	assert.equal(await zip.head('runs/none.gpx', GPX_PROBE_HEAD_BYTES), null);
	assert.equal(await isManifestlessGpxDownload(zip), true);

	const over = gpxBy('Threkir') + ' '.repeat(GPX_PROBE_MAX_MEMBER_BYTES);
	const blob = await buildArchive({ manifestSkipped: true, extra: { [`runs/${RUN_ID}.gpx`]: over } });
	assert.equal(await isManifestlessGpxDownload(await openZip(blob)), false);
	await assert.rejects(() => parseBackupArchive(blob), refusedAs('settingsAccount.restoreNotBackup'));
});

test('gpxCreatorIn: many unclosed <gpx are one pass, and only the first root element is read', () => {
	const started = performance.now();
	assert.equal(gpxCreatorIn('<gpx '.repeat(400_000)), null);
	assert.ok(performance.now() - started < 2000, 'a linear scan');
	assert.equal(gpxCreatorIn('<gpx '.repeat(100) + 'creator="Threkir">'), 'Threkir');
	assert.equal(gpxCreatorIn('<gpx version="1.1"><gpx creator="Threkir">'), null);
	assert.equal(gpxCreatorIn('<gpxx creator="Threkir">'), null);
	assert.equal(gpxCreatorIn('<?xml version="1.0"?>\n<gpx version="1.1" creator="Runonward">'), 'Runonward');
	assert.equal(gpxCreatorIn(''), null);
});

test('parseBackupArchive: a GPX-only download is named, not called an unexpected format', async () => {
	const blob = await buildArchive({ manifest: { format: GPX_DOWNLOAD_FORMAT, version: 1 } });
	await assert.rejects(
		() => parseBackupArchive(blob),
		(e: unknown) => e instanceof AppError && e.key === 'settingsAccount.restoreGpxOnly'
	);
});

const FULL: ArchiveSpec = {
	manifest: { format: BACKUP_FORMAT, version: BACKUP_VERSION, exported_by_user_id: 'owner' },
	runs: [{ id: 'r-1' }],
	routes: [{ id: 'rt-1' }],
	profile: { profile: { display_name: 'A' }, settings_prefs: { unit: 'km' } },
	tracks: { 'r-1': new Uint8Array([1, 2, 3]) }
};

for (const [label, named] of [
	['inside one folder', (n: string) => `my-backup/${n}`],
	['inside one folder, written with backslashes', (n: string) => `my-backup\\${n.replaceAll('/', '\\')}`],
	['at the root, written with backslashes', (n: string) => n.replaceAll('/', '\\')]
] as const) {
	test(`parseBackupArchive: a backup ${label} is read whole`, async () => {
		const blob = await buildArchive({
			...FULL,
			named,
			extra: { '__MACOSX/my-backup/manifest.json': 'not json' }
		});
		const parsed = await parseBackupArchive(blob);
		assert.deepEqual(parsed.runs, [{ id: 'r-1' }]);
		assert.deepEqual(parsed.routes, [{ id: 'rt-1' }]);
		assert.deepEqual(parsed.profile, { display_name: 'A' });
		assert.deepEqual(parsed.settingsPrefs, { unit: 'km' });
		assert.deepEqual(await parsed.getTrackBytes('r-1'), new Uint8Array([1, 2, 3]));
		assert.equal(await isBackupFromAnotherAccount(blob, 'someone-else'), true);
		assert.equal(await isBackupFromAnotherAccount(blob, 'owner'), false);
	});
}

test('backupRoot: the root, one folder down, and nothing else', () => {
	assert.equal(backupRoot(['manifest.json', 'a/manifest.json']), '');
	assert.equal(backupRoot(['a/manifest.json', '__MACOSX/a/manifest.json', 'a/runs.json']), 'a/');
	assert.equal(backupRoot(['a/manifest.json', 'b/manifest.json']), null);
	assert.equal(backupRoot(['a/b/manifest.json']), null);
	assert.equal(backupRoot(['runs.json']), null);
});

test('parseBackupArchive: two folders each holding a manifest are refused as having none', async () => {
	const blob = await buildArchive({
		...FULL,
		named: (n) => `a/${n}`,
		extra: { 'b/manifest.json': JSON.stringify(FULL.manifest) }
	});
	await assert.rejects(
		() => parseBackupArchive(blob),
		(e: unknown) => e instanceof AppError && e.key === 'settingsAccount.restoreNotBackup'
	);
});

test('parseBackupArchive: throws when version is newer than supported', async () => {
	const blob = await buildArchive({
		manifest: { format: BACKUP_FORMAT, version: 99 }
	});
	await assert.rejects(() => parseBackupArchive(blob), /newer version/);
});

test('parseBackupArchive: accepts version 0 (missing/old) for back-compat', async () => {
	// Older archives could land without a version field — parser
	// must tolerate that and treat it as "anything goes".
	const blob = await buildArchive({
		manifest: { format: BACKUP_FORMAT },
		runs: []
	});
	const parsed = await parseBackupArchive(blob);
	assert.equal(parsed.manifest.version, 0);
});

test('parseBackupArchive: happy path with all four files', async () => {
	const trackBytes = new Uint8Array([0x1f, 0x8b, 0x08, 0x00]); // gzip magic
	const blob = await buildArchive({
		runs: [{ id: 'r-1', distance_m: 5000 }],
		routes: [{ id: 'rt-1', name: 'Park loop' }],
		profile: {
			profile: { id: 'old-uid', username: 'tester' },
			settings_prefs: { unit: 'km' }
		},
		tracks: { 'r-1': trackBytes }
	});
	const parsed = await parseBackupArchive(blob);
	assert.equal(parsed.manifest.format, BACKUP_FORMAT);
	assert.equal(parsed.runs.length, 1);
	assert.equal(parsed.runs[0].id, 'r-1');
	assert.equal(parsed.routes.length, 1);
	assert.equal(parsed.routes[0].name, 'Park loop');
	assert.equal(parsed.profile?.username, 'tester');
	assert.equal(parsed.settingsPrefs.unit, 'km');

	const fetched = await parsed.getTrackBytes('r-1');
	assert.ok(fetched);
	assert.deepEqual(Array.from(fetched), Array.from(trackBytes));
});

test('parseBackupArchive: getTrackBytes returns null for unknown run id', async () => {
	const blob = await buildArchive({ runs: [{ id: 'r-1' }] });
	const parsed = await parseBackupArchive(blob);
	assert.equal(await parsed.getTrackBytes('not-in-archive'), null);
});

test('parseBackupArchive: missing runs.json yields empty array', async () => {
	const blob = await buildArchive();
	const parsed = await parseBackupArchive(blob);
	assert.deepEqual(parsed.runs, []);
});

test('parseBackupArchive: missing routes.json yields empty array', async () => {
	const blob = await buildArchive({ runs: [{ id: 'r-1' }] });
	const parsed = await parseBackupArchive(blob);
	assert.deepEqual(parsed.routes, []);
});

test('parseBackupArchive: missing profile.json yields null + empty prefs', async () => {
	const blob = await buildArchive({ runs: [] });
	const parsed = await parseBackupArchive(blob);
	assert.equal(parsed.profile, null);
	assert.deepEqual(parsed.settingsPrefs, {});
});

test('parseBackupArchive: profile.json with null profile field', async () => {
	const blob = await buildArchive({
		profile: { profile: null, settings_prefs: { unit: 'mi' } }
	});
	const parsed = await parseBackupArchive(blob);
	assert.equal(parsed.profile, null);
	assert.equal(parsed.settingsPrefs.unit, 'mi');
});

test('parseBackupArchive: manifest carries through metadata keys', async () => {
	const blob = await buildArchive({
		manifest: {
			format: BACKUP_FORMAT,
			version: 1,
			exported_by_user_id: 'uid',
			exported_from: 'mobile_android',
			counts: { runs: 5, routes: 2, tracks: 5, goals: 0 }
		}
	});
	const parsed = await parseBackupArchive(blob);
	assert.equal(parsed.manifest.exported_by_user_id, 'uid');
	assert.equal(parsed.manifest.exported_from, 'mobile_android');
	assert.deepEqual(parsed.manifest.counts, {
		runs: 5,
		routes: 2,
		tracks: 5,
		goals: 0
	});
});

// ─────────────────── stripServerManagedProfileFields ───────────────────

test('stripServerManagedProfileFields: drops subscription_tier + subscription_at + parkrun_number', () => {
	const out = stripServerManagedProfileFields({
		display_name: 'Tester',
		preferred_unit: 'km',
		subscription_tier: 'pro',
		subscription_at: '2026-05-11T10:00:00Z',
		parkrun_number: 'A123456'
	});
	assert.equal(out.display_name, 'Tester');
	assert.equal(out.preferred_unit, 'km');
	assert.equal(out.subscription_tier, undefined);
	assert.equal(out.subscription_at, undefined);
	assert.equal(out.parkrun_number, undefined);
});

test('stripServerManagedProfileFields: drops handle, which set_my_handle owns', () => {
	// `user_profiles_handle_lower_key` is unique on lower(handle), so an
	// archive restored into a different account — or into a fresh one after
	// someone else claimed the name — fails the WHOLE profile row on a 23505
	// the runner sees only as a warning count. The handle stays IN the
	// archive; what it must not do is claim itself behind the runner's back.
	const out = stripServerManagedProfileFields({
		display_name: 'Tester',
		handle: 'tester'
	});
	assert.equal(out.display_name, 'Tester');
	assert.equal(out.handle, undefined);
	assert.equal(Object.hasOwn(out, 'handle'), false);
});

test('stripServerManagedProfileFields: drops every consent stamp and the other server-owned columns', () => {
	// Consent is given in the app, never restored from a file: a stamp the
	// lock refuses failed the whole row, and a null health stamp went through
	// as a withdrawal that erased the destination's health data (§ 2542).
	const out = stripServerManagedProfileFields({
		display_name: 'Tester',
		date_of_birth: '1990-01-01',
		health_data_consent_at: '2026-01-01T00:00:00Z',
		coach_consent_at: null,
		ai_disclosure_version: 2,
		age_confirmed_at: null,
		terms_accepted_at: '2026-01-01T00:00:00Z',
		billing_issue_at: null,
		tier_updated_event_ts: 1,
		shadow_hidden: false
	});
	assert.deepEqual(out, { display_name: 'Tester', date_of_birth: '1990-01-01' });
});

test('stripServerManagedProfileFields: no-op when none of the keys are present', () => {
	const original = { display_name: 'X', preferred_unit: 'mi' };
	const out = stripServerManagedProfileFields(original);
	assert.deepEqual(out, original);
	// Returns a new object (caller is free to mutate).
	assert.notEqual(out, original);
});

test('stripServerManagedProfileFields: preserves nested objects untouched', () => {
	const out = stripServerManagedProfileFields({
		display_name: 'X',
		subscription_tier: 'pro',
		nested: { hr_zones: [120, 140, 160, 180] }
	});
	assert.deepEqual(out.nested, { hr_zones: [120, 140, 160, 180] });
});

// ─────────────────── coalesceRunActivity ───────────────────

test('coalesceRunActivity: defaults to "run" when neither column nor bag carry it', () => {
	assert.equal(coalesceRunActivity({}).activity_type, 'run');
	assert.equal(coalesceRunActivity({ metadata: null }).activity_type, 'run');
	assert.equal(
		coalesceRunActivity({ metadata: { title: 'x', avg_bpm: 142 } }).activity_type,
		'run',
	);
});

test('coalesceRunActivity: prefers the real activity_type column', () => {
	const out = coalesceRunActivity({ activity_type: 'cycle', metadata: { title: 'x' } });
	assert.equal(out.activity_type, 'cycle');
});

test('coalesceRunActivity: falls back to the legacy metadata.activity_type bag key', () => {
	// Pre-promotion (20261207_001) backups only carry it in the bag.
	const out = coalesceRunActivity({ metadata: { activity_type: 'hike' } });
	assert.equal(out.activity_type, 'hike');
});

test('coalesceRunActivity: strips the stale bag key after promoting it', () => {
	const out = coalesceRunActivity({ metadata: { activity_type: 'walk', title: 'x' } });
	assert.equal(out.activity_type, 'walk');
	assert.equal(out.metadata?.activity_type, undefined);
	assert.equal(out.metadata?.title, 'x');
});

test('coalesceRunActivity: non-string activity_type defaults to run', () => {
	// A corrupt backup that stuck an int in either place coalesces
	// rather than poisoning the DB row's CHECK.
	assert.equal(coalesceRunActivity({ activity_type: 42 }).activity_type, 'run');
	assert.equal(coalesceRunActivity({ metadata: { activity_type: 42 } }).activity_type, 'run');
});

test('coalesceRunActivity: clones the metadata bag instead of mutating it', () => {
	const input = { metadata: { activity_type: 'cycle', title: 'before' } };
	const out = coalesceRunActivity(input);
	(out.metadata as Record<string, unknown>).title = 'after';
	assert.equal(input.metadata.title, 'before');
	assert.equal(input.metadata.activity_type, 'cycle');
});

// ─────────────────── extractEventIds ───────────────────

test('extractEventIds: empty input → empty array', () => {
	assert.deepEqual(extractEventIds([]), []);
});

test('extractEventIds: extracts distinct ids', () => {
	const ids = extractEventIds([
		{ event_id: 'e-1' },
		{ event_id: 'e-2' },
		{ event_id: 'e-1' }, // duplicate
		{ event_id: 'e-3' }
	]);
	assert.equal(ids.length, 3);
	assert.ok(ids.includes('e-1'));
	assert.ok(ids.includes('e-2'));
	assert.ok(ids.includes('e-3'));
});

test('extractEventIds: drops nulls, undefineds, empty strings, non-strings', () => {
	const ids = extractEventIds([
		{ event_id: null },
		{ event_id: undefined },
		{ event_id: '' },
		{ event_id: 42 },
		{ event_id: 'e-good' },
		{ /* no key at all */ }
	]);
	assert.deepEqual(ids, ['e-good']);
});
