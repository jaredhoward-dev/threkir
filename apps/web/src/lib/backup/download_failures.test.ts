import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import type { CloudExportJob } from './cloud_export_helpers.ts';
import { cardRefusal, cardRetryRequest, type DownloadFailureNote, failurePlace, retryRequest } from './download_failures.ts';
import { downloadAgainFormat, downloadScreen } from './download_screen.ts';

const ready: CloudExportJob = { status: 'ready', format: 'backup', url: 'https://example.test/a.zip' };
const running: CloudExportJob = { status: 'running', format: 'backup' };
const failedJob: CloudExportJob = { status: 'failed', format: 'gpx' };

const list: DownloadFailureNote = { request: { kind: 'list' }, reason: 'offline' };
const server: DownloadFailureNote = { request: { kind: 'server', format: 'backup' }, reason: 'limit' };
const json: DownloadFailureNote = { request: { kind: 'json' }, reason: 'offline' };
const backup: DownloadFailureNote = { request: { kind: 'backup' }, reason: 'offline' };

test('a failed list or server export is in the card when no download holds it', () => {
	for (const job of [null, { status: 'none' }, failedJob, { status: 'expired' }] as (CloudExportJob | null)[]) {
		assert.equal(failurePlace(job, list), 'card');
		assert.equal(failurePlace(job, server), 'card');
	}
});

test('beside a ready or building download both get a line of their own', () => {
	for (const job of [ready, running]) {
		assert.equal(failurePlace(job, list), 'line');
		assert.equal(failurePlace(job, server), 'line');
	}
});

test('a server export refused beside a ready download leaves the download on screen', () => {
	assert.equal(failurePlace(ready, server), 'line');
	assert.equal(downloadScreen(ready, cardRefusal(server) !== null).kind, 'ready');
});

test('the JSON file and the full backup fail beside their own buttons, whatever the job', () => {
	for (const job of [null, ready, running, failedJob]) {
		assert.equal(failurePlace(job, json), 'otherFormats');
		assert.equal(failurePlace(job, backup), 'otherFormats');
	}
});

test('an Other formats failure never turns the main card into a failed one', () => {
	assert.equal(cardRefusal(json), null);
	assert.equal(cardRefusal(backup), null);
	assert.equal(cardRefusal(null), null);
	assert.equal(cardRefusal(list), 'offline');
	assert.equal(cardRefusal(server), 'limit');
	assert.equal(downloadScreen(null, cardRefusal(json) !== null).kind, 'idle');
});

test('Try again repeats the request that failed', () => {
	assert.deepEqual(retryRequest(list, ready, false), { kind: 'list' });
	assert.deepEqual(retryRequest(server, ready, false), { kind: 'server', format: 'backup' });
	assert.deepEqual(retryRequest(json, null, false), { kind: 'json' });
	assert.deepEqual(retryRequest(backup, failedJob, false), { kind: 'backup' });
});

test('Try again on a failed job with no refusal asks for that format again, else Everything', () => {
	assert.deepEqual(retryRequest(null, failedJob, false), { kind: 'server', format: 'gpx' });
	assert.deepEqual(retryRequest(null, null, false), { kind: 'server', format: 'backup' });
});

test('Try again pressed while another download is running starts nothing', () => {
	assert.equal(retryRequest(null, failedJob, true), null);
	for (const failed of [list, server, json, backup]) {
		assert.equal(retryRequest(failed, ready, true), null);
		assert.equal(retryRequest(failed, running, true), null);
	}
});

test('the card\'s Try again never repeats an Other formats failure: it asks for a new server export', () => {
	const stalled: CloudExportJob = { status: 'stalled', format: 'gpx' };
	const tooLarge: CloudExportJob = { status: 'failed', format: 'backup', error_code: 'too_large' };
	for (const failed of [json, backup]) {
		assert.deepEqual(cardRetryRequest(failed, failedJob, false), { kind: 'server', format: 'gpx' });
		assert.deepEqual(cardRetryRequest(failed, stalled, false), { kind: 'server', format: downloadAgainFormat(stalled, null) });
		assert.deepEqual(cardRetryRequest(failed, tooLarge, false), { kind: 'server', format: downloadAgainFormat(tooLarge, null) });
		assert.equal(cardRetryRequest(failed, failedJob, true), null);
	}
});

test('the card\'s Try again repeats the list or server export it is showing', () => {
	assert.deepEqual(cardRetryRequest(list, failedJob, false), { kind: 'list' });
	assert.deepEqual(cardRetryRequest(server, null, false), { kind: 'server', format: 'backup' });
	assert.deepEqual(cardRetryRequest(null, failedJob, false), { kind: 'server', format: 'gpx' });
});

test('the page gives the card button its own handler, and the lines keep the one that repeats the failure', () => {
	const page = readFileSync(new URL('../../routes/settings/account/data/+page.svelte', import.meta.url), 'utf8');
	assert.match(page, /function tryAgainOnCard\(\) \{\s*if \(busy\) return;\s*const again = cardRetryRequest\(failed, job, busy\);/);
	const button = (testid: string) => new RegExp(`<button[^>]*onclick=\\{handsFocus\\((\\w+),[^>]*data-testid="${testid}"`).exec(page)?.[1];
	assert.equal(button('export-job-retry'), 'tryAgainOnCard');
	assert.equal(button('download-failure-retry'), 'tryAgain');
	assert.equal(button('other-format-retry'), 'tryAgain');
});
