import assert from 'node:assert/strict';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

import {
	adoptFormBaselines,
	FORM_BASELINE_DIR,
	formBaselineNames
} from '../scripts/adopt_form_baselines.ts';
import { FORM_PARTS, FORM_SCHEMES } from './form-parts.ts';

const E2E_ROOT = join(import.meta.dirname, '..');
const SPEC = readFileSync(join(E2E_ROOT, 'cross-cutting', 'form-parts.spec.ts'), 'utf8');
const CONFIG = readFileSync(join(E2E_ROOT, 'playwright.config.ts'), 'utf8');

function scratch(run: (dir: string) => void) {
	const dir = mkdtempSync(join(tmpdir(), 'form-parts-'));
	try {
		run(dir);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
}

test('every part has one baseline per colour scheme', () => {
	assert.equal(formBaselineNames().length, FORM_PARTS.length * FORM_SCHEMES.length);
	assert.equal(new Set(formBaselineNames()).size, formBaselineNames().length);
	assert.deepEqual([...FORM_SCHEMES], ['light', 'dark']);
});

test('the spec draws every declared part', () => {
	for (const part of FORM_PARTS) {
		assert.ok(SPEC.includes(`data-form-part="${part}"`), `${part} is in the spec's fixture`);
	}
	const drawn = [...SPEC.matchAll(/data-form-part="([a-z-]+)"/g)].map((m) => m[1]);
	assert.deepEqual([...new Set(drawn)].sort(), [...FORM_PARTS].sort());
});

test('the committed baselines are exactly the declared ones, or none yet', () => {
	if (!existsSync(FORM_BASELINE_DIR)) return;
	const committed = readdirSync(FORM_BASELINE_DIR).sort();
	if (committed.length === 0) return;
	assert.deepEqual(committed, formBaselineNames().sort());
});

test('the config stores a baseline under the name the adopt script writes', () => {
	assert.match(
		CONFIG,
		/pathTemplate: '\{testDir\}\/\{testFileDir\}\/\{testFileName\}-snapshots\/\{arg\}\{ext\}'/
	);
	assert.ok(FORM_BASELINE_DIR.endsWith(join('cross-cutting', 'form-parts.spec.ts-snapshots')));
});

test('a run cannot write its own baseline and pass', () => {
	assert.doesNotMatch(CONFIG, /updateSnapshots/);
	assert.doesNotMatch(SPEC, /updateSnapshots/);
	assert.match(SPEC, /test\.skip\(\s*!process\.env\.CI && !process\.env\.FORM_PARTS_LOCAL/);
});

test('adopting copies each drawn part over its baseline and reports the rest', () => {
	scratch((dir) => {
		const artifact = join(dir, 'artifact');
		const first = join(artifact, 'test-results', 'cross-cutting-form-parts-light-chromium');
		const retry = join(artifact, 'test-results', 'cross-cutting-form-parts-light-chromium-retry1');
		mkdirSync(first, { recursive: true });
		mkdirSync(retry, { recursive: true });
		writeFileSync(join(first, 'switch-row-light-actual.png'), 'first');
		writeFileSync(join(retry, 'switch-row-light-actual.png'), 'retry');
		writeFileSync(join(first, 'switch-row-light-diff.png'), 'diff');
		writeFileSync(join(first, 'test-failed-1.png'), 'page');
		writeFileSync(join(first, 'unknown-part-light-actual.png'), 'stray');

		const baselines = join(dir, 'baselines');
		const result = adoptFormBaselines(artifact, baselines);

		assert.deepEqual(result.adopted, ['switch-row-light.png']);
		assert.equal(result.notInArtifact.length, formBaselineNames().length - 1);
		assert.deepEqual(readdirSync(baselines), ['switch-row-light.png']);
		assert.equal(readFileSync(join(baselines, 'switch-row-light.png'), 'utf8'), 'retry');
	});
});

test('adopting from an artifact with no part in it writes nothing', () => {
	scratch((dir) => {
		const artifact = join(dir, 'artifact');
		mkdirSync(artifact);
		writeFileSync(join(artifact, 'test-failed-1.png'), 'page');
		const baselines = join(dir, 'baselines');

		const result = adoptFormBaselines(artifact, baselines);

		assert.deepEqual(result.adopted, []);
		assert.equal(existsSync(baselines), false);
		assert.throws(() => adoptFormBaselines(join(dir, 'missing'), baselines), /No such directory/);
	});
});
