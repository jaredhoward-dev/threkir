import { test } from 'node:test';
import assert from 'node:assert/strict';

import type { CloudExportJob } from './cloud_export_helpers.ts';
import { downloadAgainFormat, downloadPrimary, downloadScreen, refusalShownOnScreen } from './download_screen.ts';

const READY: CloudExportJob = { status: 'ready', format: 'backup', url: 'https://files.example/a.zip' };

test('nothing asked for yet is idle', () => {
	assert.deepEqual(downloadScreen(null, false), { kind: 'idle' });
	assert.deepEqual(downloadScreen({ status: 'none' }, false), { kind: 'idle' });
});

test('a queued or running job is getting ready', () => {
	for (const status of ['queued', 'running'] as const) {
		assert.deepEqual(downloadScreen({ status, format: 'backup' }, false), { kind: 'gettingReady' }, status);
	}
});

test('a ready job with a link is ready, and says whether it is Everything', () => {
	assert.deepEqual(downloadScreen(READY, false), { kind: 'ready', url: READY.url, everything: true });
	assert.deepEqual(downloadScreen({ status: 'ready', url: READY.url }, false), { kind: 'ready', url: READY.url, everything: true });
	assert.deepEqual(downloadScreen({ ...READY, format: 'gpx' }, false), { kind: 'ready', url: READY.url, everything: false });
});

test('a ready job without a link is a failure, never a dead button', () => {
	assert.deepEqual(downloadScreen({ status: 'ready', format: 'backup' }, false), { kind: 'failed', why: 'not_made' });
});

test('a failed job says why in one of three ways', () => {
	assert.deepEqual(downloadScreen({ status: 'failed' }, false), { kind: 'failed', why: 'not_made' });
	assert.deepEqual(downloadScreen({ status: 'failed', error_code: 'too_large' }, false), { kind: 'failed', why: 'too_large' });
	assert.deepEqual(downloadScreen({ status: 'stalled' }, false), { kind: 'failed', why: 'stalled' });
	assert.deepEqual(downloadScreen({ status: 'failed', error_code: 'unknown_status' }, false), { kind: 'failed', why: 'not_made' });
});

test('a download that has gone is expired', () => {
	assert.deepEqual(downloadScreen({ status: 'expired', format: 'backup' }, false), { kind: 'expired' });
});

test('a refused request is a failure that stays on the screen', () => {
	for (const job of [null, { status: 'none' }, { status: 'expired' }, { status: 'failed' }] as const) {
		assert.deepEqual(downloadScreen(job, true), { kind: 'failed', why: 'not_started' }, JSON.stringify(job));
	}
});

test('a refused request never hides a download that is building or ready', () => {
	assert.equal(downloadScreen({ status: 'running' }, true).kind, 'gettingReady');
	assert.equal(downloadScreen(READY, true).kind, 'ready');
});

test('a refusal is shown on the screen unless a download is building or ready', () => {
	assert.equal(refusalShownOnScreen(null), true);
	for (const status of ['none', 'failed', 'stalled', 'expired'] as const) {
		assert.equal(refusalShownOnScreen({ status, format: 'backup' }), true, status);
	}
	assert.equal(refusalShownOnScreen({ status: 'ready', format: 'backup' }), true, 'ready without a link');
	for (const status of ['queued', 'running'] as const) {
		assert.equal(refusalShownOnScreen({ status, format: 'backup' }), false, status);
	}
	assert.equal(refusalShownOnScreen(READY), false, 'ready');
});

test('each state has one filled button', () => {
	assert.equal(downloadPrimary({ kind: 'idle' }), 'download');
	assert.equal(downloadPrimary({ kind: 'gettingReady' }), 'download');
	assert.equal(downloadPrimary({ kind: 'expired' }), 'download');
	assert.equal(downloadPrimary({ kind: 'ready', url: READY.url!, everything: true }), 'save');
	assert.equal(downloadPrimary({ kind: 'failed', why: 'not_made' }), 'retry');
});

test('asking again repeats the refused request, else the last job, else Everything', () => {
	assert.equal(downloadAgainFormat(null, null), 'backup');
	assert.equal(downloadAgainFormat({ status: 'failed', format: 'gpx' }, null), 'gpx');
	assert.equal(downloadAgainFormat({ status: 'failed', format: 'gpx' }, 'backup'), 'backup');
	assert.equal(downloadAgainFormat({ status: 'expired' }, null), 'backup');
});
