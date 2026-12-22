import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { DISTANCE_LABELS, SHORT_NAME_MAX, coursePlace, courseShortName, parkShortNames } from './short_name.mjs';
import { thirdPartyMarks } from './third_party_marks.mjs';

const CATALOGUE = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'catalogue');

/** @returns {{ dir: string, spec: any, manifest: any }[]} */
function parks() {
	return fs.readdirSync(CATALOGUE).flatMap((region) =>
		fs.readdirSync(path.join(CATALOGUE, region)).map((park) => {
			const dir = path.join(CATALOGUE, region, park);
			return {
				dir: `${region}/${park}`,
				spec: JSON.parse(fs.readFileSync(path.join(dir, 'park.json'), 'utf8')),
				manifest: JSON.parse(fs.readFileSync(path.join(dir, 'manifest.json'), 'utf8')),
			};
		}),
	);
}

test('the rule: the place a course name states, then the distance label', () => {
	/** @type {[{ name: string, race_distance: string }, string][]} */
	const cases = [
		[{ name: 'Deep Run Park, 10 km (2 laps)', race_distance: '10k' }, 'Deep Run 10K'],
		[{ name: 'Deep Run Park, 5 km', race_distance: '5k' }, 'Deep Run 5K'],
		[{ name: 'High Bridge Trail State Park, half marathon', race_distance: 'half' }, 'High Bridge Trail Half'],
		[{ name: 'First Landing State Park, marathon distance (2 laps)', race_distance: 'marathon' }, 'First Landing Marathon'],
		[{ name: 'James River State Park, half-marathon distance', race_distance: 'half' }, 'James River Half'],
		[{ name: 'Acadia National Park, Schoodic half marathon (3 laps)', race_distance: 'half' }, 'Schoodic Half'],
		[{ name: 'Yellowstone National Park, Canyon 10 km', race_distance: '10k' }, 'Canyon 10K'],
		[{ name: 'Pamplin, 100 km', race_distance: '100k' }, 'Pamplin 100K'],
		[{ name: 'Ashland, 15 km', race_distance: '15k' }, 'Ashland 15K'],
		[{ name: 'Great Shiplock Park to Jamestown, 50 miles', race_distance: '50mi' }, 'Great Shiplock Park to Jamestown 50 Mile'],
	];
	for (const [course, want] of cases) assert.equal(courseShortName({ slug: 'x', ...course }), want);
});

test('a designation comes off only the end of the place, and a bare place is kept', () => {
	assert.equal(coursePlace('Great Shiplock Park east, 50 km'), 'Great Shiplock Park east');
	assert.equal(coursePlace('Cold Harbor, 10 km (2 laps)'), 'Cold Harbor');
	assert.equal(coursePlace('Rock Creek Park, 5 km'), 'Rock Creek');
});

test('a course with no race distance keeps its name, and an override wins', () => {
	assert.equal(courseShortName({ slug: 'x', name: 'Green Lake Loop' }), 'Green Lake Loop');
	assert.equal(courseShortName({ slug: 'x', name: 'Deep Run Park, 5 km', race_distance: '5k', short_name: 'Deep Run Lap' }), 'Deep Run Lap');
});

test('an unknown race distance, a long name, a blank one and a shared one are refused', () => {
	assert.throws(() => courseShortName({ slug: 'x', name: 'A, 1 km', race_distance: '1k' }), /no short-name label/);
	assert.throws(() => parkShortNames([{ slug: 'x', name: 'A'.repeat(SHORT_NAME_MAX + 1) }]), /over 32/);
	assert.throws(() => parkShortNames([{ slug: 'x', name: 'A', short_name: ' A ' }]), /trimmed/);
	assert.throws(() => parkShortNames([{ slug: 'x', name: 'A', short_name: '' }]), /non-empty/);
	assert.throws(
		() =>
			parkShortNames([
				{ slug: 'a', name: 'Deep Run Park, 5 km', race_distance: '5k' },
				{ slug: 'b', name: 'Deep Run, 5 km (2 laps)', race_distance: '5k', short_name: 'deep run 5k' },
			]),
		/is also a's/,
	);
});

test('every catalogue course has a short name the build wrote: capped, unique in its park, no third-party mark', () => {
	let count = 0;
	for (const { dir, spec, manifest } of parks()) {
		const want = parkShortNames([...(spec.courses ?? []), ...(spec.race_courses ?? [])]);
		const built = [...manifest.courses, ...(manifest.race_courses ?? [])];
		const seen = new Set();
		for (const entry of built) {
			count += 1;
			assert.equal(entry.short_name, want.get(entry.slug), `${dir}/${entry.slug}`);
			assert.ok(entry.short_name.length >= 1 && entry.short_name.length <= SHORT_NAME_MAX, `${dir}/${entry.slug}: ${entry.short_name}`);
			assert.ok(entry.short_name.length < entry.name.length || spec.courses?.some((/** @type {any} */ c) => c.slug === entry.slug), `${dir}/${entry.slug}: not shorter than its name`);
			assert.deepEqual(thirdPartyMarks(entry.short_name), [], `${dir}/${entry.slug}`);
			assert.ok(!seen.has(entry.short_name.toLowerCase()), `${dir}: two courses share ${entry.short_name}`);
			seen.add(entry.short_name.toLowerCase());
		}
	}
	assert.ok(count > 0);
});

test('every race distance the catalogue uses has a label', () => {
	const used = new Set(parks().flatMap(({ spec }) => (spec.race_courses ?? []).map((/** @type {any} */ r) => r.race_distance)));
	for (const distance of used) assert.ok(DISTANCE_LABELS[distance], distance);
});
