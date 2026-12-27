import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { SUPPORTED_LOCALES, type Locale } from './locale';
import { CATALOGUE_LOADERS } from './catalogues';

// How long a data export is kept is SQL's (expire_stale_export_jobs). Web and
// the phone both say the number in words, so a migration that moves the window
// has to move every string here. The worker's emails and pushes are held to the
// same number by notification_data_export_test.go.

const HERE = dirname(fileURLToPath(import.meta.url));
const MIGRATIONS = resolve(HERE, '../../../../backend/supabase/migrations');
const L10N = resolve(HERE, '../../../../mobile_android/lib/l10n');

const WEB_KEYS = [
	'notificationBell.dataExportReady',
	'notificationsList.verbDataExportReady',
	'prefs.notifyDataExportReadyHint',
	'settingsAccount.exportExpiredNotice',
];
const ARB_KEYS = ['profileNotifDataExportReady', 'settingsAccountExportExpiredNotice'];

const ARB_FILE: Record<Locale, string> = {
	en: 'app_en.arb',
	de: 'app_de.arb',
	fr: 'app_fr.arb',
	es: 'app_es.arb',
	'pt-PT': 'app_pt.arb',
	'pt-BR': 'app_pt_BR.arb',
	ja: 'app_ja.arb',
};

const readArb = (loc: Locale): Record<string, unknown> =>
	JSON.parse(readFileSync(resolve(L10N, ARB_FILE[loc]), 'utf8'));

/** The day count in the body the last migration left in force. */
function exportWindowDays(): number {
	const head = /create or replace function (?:public\.)?expire_stale_export_jobs\(\)/gi;
	const live = readdirSync(MIGRATIONS)
		.filter((f) => f.endsWith('.sql'))
		.sort()
		.flatMap((f) => {
			const sql = readFileSync(resolve(MIGRATIONS, f), 'utf8');
			return [...sql.matchAll(head)].map((m) => sql.slice(m.index).split('$$')[1]);
		})
		.at(-1);
	assert.ok(live, 'no migration defines expire_stale_export_jobs()');
	const days = live.match(/finished_at < now\(\) - interval '(\d+) days'/);
	assert.ok(days, 'no retention window on finished_at in expire_stale_export_jobs()');
	return Number(days[1]);
}

for (const loc of SUPPORTED_LOCALES) {
	test(`${loc}: every string about how long an export is kept says the days SQL keeps it`, async () => {
		const days = String(exportWindowDays());
		const web = (await CATALOGUE_LOADERS[loc]()) as Record<string, unknown>;
		const arb = readArb(loc);
		for (const [catalogue, keys] of [[web, WEB_KEYS], [arb, ARB_KEYS]] as const) {
			for (const key of keys) {
				const text = catalogue[key];
				assert.ok(typeof text === 'string', `${loc}: ${key} is missing`);
				assert.deepEqual(text.match(/\d+/g), [days], `${loc}: ${key} says "${text}"`);
			}
		}
	});
}

test('no other string names the export window', async () => {
	const web = (await CATALOGUE_LOADERS.en()) as Record<string, unknown>;
	const naming = (catalogue: Record<string, unknown>) =>
		Object.entries(catalogue)
			.filter(([key, v]) => !key.startsWith('@') && typeof v === 'string' && /\bexports?\b/i.test(v.replaceAll('Strava export', '')) && /\d+ days/.test(v))
			.map(([key]) => key)
			.sort();
	assert.deepEqual(naming(web), WEB_KEYS);
	assert.deepEqual(naming(readArb('en')), ARB_KEYS);
});
