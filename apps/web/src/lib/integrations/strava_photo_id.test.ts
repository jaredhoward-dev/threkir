import { test } from 'node:test';
import assert from 'node:assert/strict';

import { stravaPhotoId } from './strava_photo_id';

test('one photo of one run has one id, the same as on the phone', async () => {
	assert.equal(await stravaPhotoId('7f0c1d2e-0000-4000-8000-000000000001', 'media/a.jpg'), '9aa1205f-4b95-80e7-b4e1-94e3aba04642');
});

test('another run or another path is another id', async () => {
	const ids = await Promise.all([
		stravaPhotoId('run-1', 'media/a.jpg'),
		stravaPhotoId('run-1', 'media/b.jpg'),
		stravaPhotoId('run-2', 'media/a.jpg'),
	]);
	assert.equal(new Set(ids).size, 3);
});
