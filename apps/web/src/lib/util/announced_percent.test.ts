import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { announcedPercent } from './announced_percent';

test('a render from start to end is announced in four steps', () => {
	const said = new Set(Array.from({ length: 101 }, (_, i) => announcedPercent(i / 100)));
	assert.deepEqual([...said], [0, 25, 50, 75]);
	assert.equal(announcedPercent(0.249), 0);
	assert.equal(announcedPercent(0.25), 25);
	assert.equal(announcedPercent(-1), 0);
	assert.equal(announcedPercent(NaN), 0);
});

for (const [file, key] of [
	['RecapView', 'recap.videoRendering'],
	['CoursePreview3D', 'coursePreview.videoRendering'],
]) {
	test(`${file} announces the steps and keeps the moving number out of its live region`, () => {
		const source = readFileSync(resolve(`src/lib/components/${file}.svelte`), 'utf-8');
		const at = source.indexOf(`'${key}', { percent: announcedPercent(`);
		assert.notEqual(at, -1, 'the live region says the coarse step');
		const region = source.lastIndexOf('role="status"', at);
		const exact = source.indexOf(`'${key}', { percent: Math.floor(`);
		assert.notEqual(exact, -1, 'the visible line keeps the exact number');
		assert.ok(exact > source.indexOf('</div>', at) && region !== -1 && region < at, 'the exact number is outside it');
		const line = source.slice(source.lastIndexOf('<p', exact), exact);
		assert.match(line, /aria-hidden="true"/);
	});
}
