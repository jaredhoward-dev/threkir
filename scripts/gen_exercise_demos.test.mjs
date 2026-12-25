// Unit tests for scripts/gen_exercise_demos.mjs, the writer of the one file
// the phone apps bundle for exercise demonstrations, whose `--check` mode is
// the CI step that keeps both copies in step with the web folder.
//
// Run: node --test scripts/gen_exercise_demos.test.mjs

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { HOWTO_DIR, MOVEMENTS_DIR, OUTPUTS, readJsonFiles, renderBundle, staleOutputs } from './gen_exercise_demos.mjs';

/**
 * @param {Record<string, string>} poses
 * @param {Record<string, string>} howtos
 */
const folder = (poses, howtos) => {
	const root = mkdtempSync(join(tmpdir(), 'exercise-demos-gen-'));
	const movementsDir = join(root, 'movements');
	const howtoDir = join(root, 'howto', 'en');
	mkdirSync(movementsDir, { recursive: true });
	mkdirSync(howtoDir, { recursive: true });
	for (const [name, text] of Object.entries(poses)) writeFileSync(join(movementsDir, name), text);
	for (const [name, text] of Object.entries(howtos)) writeFileSync(join(howtoDir, name), text);
	return { root, movementsDir, howtoDir };
};

test('the bundle is minified, keyed by id in sorted order, and ends with a newline', () => {
	const { movementsDir, howtoDir } = folder(
		{ 'squat.json': '{\n\t"id": "squat",\n\t"view": "side"\n}\n', 'cat-cow.json': '{ "id": "cat-cow" }' },
		{
			'slow-squat.json': '{ "id": "slow-squat", "demo": "squat" }',
			'squat.json': '{ "id": "squat", "demo": "squat" }',
			'cat-cow.json': '{ "id": "cat-cow", "demo": "cat-cow" }',
			'notes.txt': 'not a how-to file',
		},
	);
	assert.equal(
		renderBundle(movementsDir, howtoDir),
		'{"movements":{"cat-cow":{"id":"cat-cow"},"squat":{"id":"squat","view":"side"}},' +
			'"howto":{"en":{"cat-cow":{"id":"cat-cow","demo":"cat-cow"},"slow-squat":{"id":"slow-squat","demo":"squat"},"squat":{"id":"squat","demo":"squat"}}}}\n',
	);
});

test('a missing folder is an empty one', () => {
	const { root, howtoDir } = folder({}, {});
	assert.equal(renderBundle(join(root, 'absent'), howtoDir), '{"movements":{},"howto":{"en":{}}}\n');
	assert.deepEqual(readJsonFiles(join(root, 'absent')), []);
});

test('a copy that differs or is missing is stale, and an equal one is not', () => {
	const { root } = folder({}, {});
	const same = join(root, 'same.json');
	const other = join(root, 'other.json');
	const absent = join(root, 'absent.json');
	writeFileSync(same, 'x\n');
	writeFileSync(other, 'x');
	assert.deepEqual(staleOutputs('x\n', [same, other, absent]), [other, absent]);
	assert.deepEqual(staleOutputs('x\n', [same]), []);
});

test('the real bundle holds every how-to file and both phone apps get a copy', () => {
	const bundle = JSON.parse(renderBundle());
	assert.deepEqual(Object.keys(bundle), ['movements', 'howto']);
	assert.deepEqual(Object.keys(bundle.howto), ['en']);
	const ids = (/** @type {string} */ dir) => readJsonFiles(dir).map((f) => f.name.slice(0, -'.json'.length));
	assert.deepEqual(Object.keys(bundle.howto.en), ids(HOWTO_DIR));
	assert.deepEqual(Object.keys(bundle.movements), ids(MOVEMENTS_DIR));
	assert.equal(OUTPUTS.length, 2);
	assert.ok(OUTPUTS[0].includes(join('apps', 'mobile_android', 'assets', 'exercise_demos')));
	assert.equal(OUTPUTS[1], OUTPUTS[0].replace('mobile_android', 'mobile_ios'));
});
