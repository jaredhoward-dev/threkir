import { test } from 'node:test';
import assert from 'node:assert/strict';

import { stravaArchiveRoot } from './strava_archive_layout';

test('Strava’s own zip holds the csv at its root', () => {
	assert.equal(stravaArchiveRoot(['profile.csv', 'activities.csv', 'activities/1.gpx']), '');
});

test('a folder that was zipped again is found one level down', () => {
	assert.equal(
		stravaArchiveRoot(['__MACOSX/export_1/._activities.csv', 'export_1/activities.csv', 'export_1/activities/1.gpx']),
		'export_1/',
	);
	assert.equal(stravaArchiveRoot(['__MACOSX/activities.csv', 'export_1/activities.csv']), 'export_1/');
});

test('the root wins over a copy in a folder', () => {
	assert.equal(stravaArchiveRoot(['old/activities.csv', 'activities.csv']), '');
});

test('a zip with no export, one buried deeper, or two of them is not guessed at', () => {
	assert.equal(stravaArchiveRoot(['DI_CONNECT/x.fit']), null);
	assert.equal(stravaArchiveRoot(['a/b/activities.csv']), null);
	assert.equal(stravaArchiveRoot(['a/activities.csv', 'b/activities.csv']), null);
});
