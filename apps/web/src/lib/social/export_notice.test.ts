import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { exportNoticeLine } from './export_notice';
import { interpolate } from '../i18n/interpolate';
import { CATALOGUE_LOADERS } from '../i18n/catalogues';
import { SUPPORTED_LOCALES, type Locale } from '../i18n/locale';
import type { MessageKey } from '../i18n/messages';

type Translate = (key: MessageKey, params?: Record<string, string | number>) => string;

async function translator(loc: Locale): Promise<Translate> {
	const dict = (await CATALOGUE_LOADERS[loc]()) as Record<string, string>;
	return (key, params) => interpolate(dict[key], params, loc);
}

const KINDS = ['data_export_ready', 'data_export_failed', 'data_export_expired'];
const NAME_KEYS: Record<string, MessageKey> = {
	backup: 'dataDownload.everything',
	csv: 'dataDownload.list',
	gpx: 'settingsAccount.cloudExport',
};

test('every locale names every format with the screen label, first', async () => {
	for (const loc of SUPPORTED_LOCALES) {
		const m = await translator(loc);
		for (const kind of KINDS) {
			const lines = new Set<string>();
			for (const [format, key] of Object.entries(NAME_KEYS)) {
				const line = exportNoticeLine({ kind, export_format: format }, m);
				assert.ok(line, `${loc} ${kind} ${format}`);
				assert.ok(line.startsWith(m(key)), `${loc} ${kind} ${format}: ${line}`);
				assert.ok(!line.includes('{'), `${loc} ${kind} ${format}: ${line}`);
				lines.add(line);
			}
			if (loc === 'en') assert.equal(lines.size, 3);
		}
	}
});

test('the English lines', async () => {
	const m = await translator('en');
	assert.equal(
		exportNoticeLine({ kind: 'data_export_ready', export_format: 'backup' }, m),
		'Everything: your download is ready',
	);
	assert.equal(
		exportNoticeLine({ kind: 'data_export_failed', export_format: 'csv' }, m),
		"A list of my runs: we couldn't make your download. Try again from Settings",
	);
	assert.equal(
		exportNoticeLine({ kind: 'data_export_expired', export_format: 'gpx' }, m),
		'Cloud export (GPX zip): your download was removed after 7 days. Ask for a new one any time',
	);
});

test('no format, an unknown one or another kind answers null', async () => {
	const m = await translator('en');
	for (const kind of KINDS) {
		assert.equal(exportNoticeLine({ kind }, m), null);
		assert.equal(exportNoticeLine({ kind, export_format: null }, m), null);
		assert.equal(exportNoticeLine({ kind, export_format: '' }, m), null);
		assert.equal(exportNoticeLine({ kind, export_format: 'parquet' }, m), null);
		assert.equal(exportNoticeLine({ kind, export_format: 'toString' }, m), null);
		assert.equal(exportNoticeLine({ kind, export_format: 7 as unknown as string }, m), null);
	}
	assert.equal(exportNoticeLine({ kind: 'kudos', export_format: 'backup' }, m), null);
	assert.equal(exportNoticeLine({ kind: 'constructor', export_format: 'backup' }, m), null);
});

test('an empty name keeps the unnamed line', () => {
	assert.equal(exportNoticeLine({ kind: 'data_export_ready', export_format: 'backup' }, () => ''), null);
});

test('both inbox renderers fall back to their unnamed line', () => {
	for (const [file, keys] of [
		['NotificationsList.svelte', ['notificationsList.verbDataExportReady', 'notificationsList.verbDataExportFailed', 'notificationsList.verbDataExportExpired']],
		['NotificationBell.svelte', ['notificationBell.dataExportReady', 'notificationBell.dataExportFailed', 'notificationBell.dataExportExpired']],
	] as const) {
		const src = readFileSync(resolve(import.meta.dirname, '../components', file), 'utf8');
		for (const key of keys) {
			assert.ok(src.includes(`return exportNoticeLine(item.row, m) ?? m('${key}');`), `${file} ${key}`);
		}
	}
});
