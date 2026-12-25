// Reason: reads the migration source so the client constants cannot drift from the bucket limits, size CHECK and status set in the dm_images migration, and the Dart sources so the signed URL lifetime cannot differ between web and the phone.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import {
	DM_IMAGE_CONTENT_TYPE,
	DM_IMAGE_MAX_BYTES,
	DM_IMAGE_MAX_EDGE,
	DM_IMAGE_SIGNED_URL_REFRESH_LEAD_SECONDS,
	DM_IMAGE_SIGNED_URL_SECONDS,
	DM_IMAGE_STATUSES,
	dmImageFit,
	dmImageRecheckMs,
	parseDmImageStatus,
} from './dm_image.ts';

const dir = fileURLToPath(new URL('../../../../backend/supabase/migrations/', import.meta.url));
const file = readdirSync(dir).find((f) => f.endsWith('_dm_images.sql'));
const sql = file ? readFileSync(dir + file, 'utf8') : '';

test('the limits are the bucket and size CHECK the migration sets', () => {
	assert.ok(file, 'the dm_images migration is missing — re-anchor');
	const bucket = sql.match(/values \('dm-images', 'dm-images', false, (\d+), array\['([^']+)'\]\)/);
	assert.ok(bucket, 'the dm-images bucket insert was not found — re-anchor');
	assert.equal(DM_IMAGE_MAX_BYTES, Number(bucket[1]));
	assert.equal(DM_IMAGE_CONTENT_TYPE, bucket[2]);
	assert.match(sql, new RegExp(`width between 1 and ${DM_IMAGE_MAX_EDGE}\\b`));
	assert.match(sql, new RegExp(`height between 1 and ${DM_IMAGE_MAX_EDGE}\\b`));
});

test('the statuses are the ones the CHECK admits', () => {
	const m = sql.match(/check \(status in \(([^)]*)\)\)/);
	assert.ok(m, 'the status CHECK was not found — re-anchor');
	assert.deepEqual([...m[1].matchAll(/'([a-z_]+)'/g)].map((x) => x[1]), [...DM_IMAGE_STATUSES]);
	assert.equal(parseDmImageStatus('ready'), 'ready');
	assert.equal(parseDmImageStatus('rejected'), 'rejected');
	assert.equal(parseDmImageStatus('weird'), 'pending');
});

test('a pending photo is checked fast for about three minutes, then slowly for good', () => {
	assert.equal(dmImageRecheckMs(1), 4000);
	assert.equal(dmImageRecheckMs(44), 4000);
	assert.equal(dmImageRecheckMs(45), 30_000);
	assert.equal(dmImageRecheckMs(1000), 30_000);
	assert.equal(44 * dmImageRecheckMs(1), 176_000);
});

test('a signed URL lives two minutes and is renewed a minute before it lapses', () => {
	assert.equal(DM_IMAGE_SIGNED_URL_SECONDS, 120);
	assert.equal(DM_IMAGE_SIGNED_URL_REFRESH_LEAD_SECONDS, 60);
});

test('the signed URL lifetime and its renewal lead match mobile', () => {
	const repo = fileURLToPath(new URL('../../../../../', import.meta.url));
	const api = readFileSync(repo + 'packages/api_client/lib/src/api_client.dart', 'utf8');
	const life = api.match(/static const int dmImageSignedUrlSeconds = (\d+);/);
	assert.ok(life, 'ApiClient.dmImageSignedUrlSeconds was not found — re-anchor');
	assert.equal(Number(life[1]), DM_IMAGE_SIGNED_URL_SECONDS);
	const dart = readFileSync(repo + 'apps/mobile_android/lib/dm_image.dart', 'utf8');
	assert.match(
		dart,
		/const int kDmImageSignedUrlSeconds = ApiClient\.dmImageSignedUrlSeconds;/,
		'mobile must take the lifetime from ApiClient, the value it signs with',
	);
	const lead = dart.match(/const int kDmImageSignedUrlRefreshLeadSeconds = (\d+);/);
	assert.ok(lead, 'kDmImageSignedUrlRefreshLeadSeconds was not found — re-anchor');
	assert.equal(Number(lead[1]), DM_IMAGE_SIGNED_URL_REFRESH_LEAD_SECONDS);
});

test('a photo is scaled down to the long edge and never up', () => {
	assert.deepEqual(dmImageFit(4032, 3024), { width: 2048, height: 1536 });
	assert.deepEqual(dmImageFit(3024, 4032), { width: 1536, height: 2048 });
	assert.deepEqual(dmImageFit(800, 600), { width: 800, height: 600 });
	assert.deepEqual(dmImageFit(2048, 2048), { width: 2048, height: 2048 });
	assert.deepEqual(dmImageFit(100000, 10), { width: 2048, height: 1 });
	assert.deepEqual(dmImageFit(0, 10), { width: 0, height: 0 });
	assert.deepEqual(dmImageFit(Number.NaN, 10), { width: 0, height: 0 });
});
