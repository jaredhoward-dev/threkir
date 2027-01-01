/// A Garmin file's heart-rate zones fill an empty setting once. Settings that
/// could not be read are not empty settings.
import { registerHooks } from 'node:module';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const ZONES = { z1: 120, z2: 140, z3: 155, z4: 170, z5: 190 };
const account = {
	settings: {} as Record<string, unknown>,
	written: [] as unknown[],
};

const noRows = {
	select: () => noRows,
	eq: () => noRows,
	gt: () => noRows,
	order: () => noRows,
	limit: () => noRows,
	then: <T>(resolve: (page: { data: never[]; error: null }) => T) => Promise.resolve({ data: [], error: null }).then(resolve),
};

(globalThis as Record<string, unknown>).__garminZones = {
	supabase: { from: () => noRows, rpc: async () => ({ data: [], error: null }) },
	auth: { user: { id: 'user-1' } },
	loadSettings: async () => account.settings,
	updateUniversal: async (_uid: string, changes: unknown) => void account.written.push(changes),
	parseFitActivity: async () => ({ run: { activity_type: null, hr_zones: ZONES }, exportedRunId: null }),
};

const seam = (...names: string[]) =>
	`data:text/javascript,${names.map((n) => `export const ${n} = globalThis.__garminZones?.${n};`).join('')}`;

registerHooks({
	resolve(specifier, context, next) {
		const from = (context.parentURL ?? '').endsWith('/garmin-zip.ts');
		const url = /(^|\/)supabase(\.ts)?$/.test(specifier)
			? seam('supabase')
			: /\.svelte(\.ts)?$/.test(specifier)
				? seam('auth')
				: specifier.startsWith('$app/')
					? seam('browser')
					: from && specifier === '../core/data'
						? seam('saveRun', 'attachRunTrack', 'fillRunHeartRate', 'fetchStoredMapIds')
						: from && specifier === '../settings/settings'
							? `${seam('loadSettings', 'updateUniversal')}export const effective = (s, k) => s.device[k] ?? s.universal[k];`
							: from && specifier === './garmin-fit'
								? seam(
										'parseFitActivity',
										'activityTypeForNamedSport',
										'garminExternalId',
										'computeEmbeddedBests',
										'importedDistanceMetres',
										'withDeviceDistances',
									)
								: null;
		return url ? { url, shortCircuit: true } : next(specifier, context);
	},
});

const { importGarminBundle } = await import('./garmin-zip.ts');

async function importInto(settings: Record<string, unknown>) {
	account.settings = { universal: {}, device: {}, ...settings };
	account.written = [];
	const done = await importGarminBundle(new File([new Uint8Array(4)], 'run.fit'));
	return { written: account.written, said: done.hrZonesImported === true };
}

test('an account with no zones is given the file\'s', async () => {
	assert.deepEqual(await importInto({}), { written: [{ hr_zones: ZONES }], said: true });
});

test('zones already set are kept', async () => {
	assert.deepEqual(await importInto({ universal: { hr_zones: { z1: 100 } } }), { written: [], said: false });
});

test('settings that could not be read are left alone, with or without a saved copy', async () => {
	assert.deepEqual(await importInto({ fromCache: true, universalUnknown: true }), { written: [], said: false });
	assert.deepEqual(await importInto({ fromCache: true }), { written: [], said: false });
});
