/// Twin of `apps/mobile_android/test/download_my_data_test.dart`.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { contentLength, exportKeptUntil, formatExportSize, STRAVA_FILES_PER_UPLOAD } from './download_my_data.ts';

test('a download is kept seven days from when it was built', () => {
	assert.equal(exportKeptUntil('2026-12-01T10:00:00Z')?.toISOString(), '2026-12-08T10:00:00.000Z');
	for (const v of [null, undefined, '', 'soon']) assert.equal(exportKeptUntil(v), null, String(v));
});

test('a size reads in kilobytes, megabytes or gigabytes', () => {
	assert.equal(formatExportSize(512, 'en'), '0.5 kB');
	assert.equal(formatExportSize(2_340_000, 'en'), '2.3 MB');
	assert.equal(formatExportSize(1_500_000_000, 'en'), '1.5 GB');
});

test('only a positive whole Content-Length is a size', () => {
	assert.equal(contentLength('1048576'), 1048576);
	for (const v of [null, '', '0', '-3', '1.5', 'abc']) assert.equal(contentLength(v), null, String(v));
});

test('Strava takes fifteen files an upload', () => {
	assert.equal(STRAVA_FILES_PER_UPLOAD, 15);
});
