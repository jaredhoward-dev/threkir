// #1374 A11Y-6, the web half. The photo tiles' edit and delete buttons were a
// hand-built 1.85rem (29.6 px) .icon-btn with delete 4 px from edit, under the
// 44 px bar tests-e2e/fixtures/tap-targets.ts holds an icon button to. They
// are OverlayIconButton now, sized from --tap-target-min; the e2e sweep in
// tests-e2e/runs/photos.spec.ts measures the rendered boxes.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const read = (name: string) => readFileSync(resolve(here, name), 'utf-8');

test('OverlayIconButton sizes its box from --tap-target-min', () => {
	const src = read('OverlayIconButton.svelte');
	assert.match(src, /inline-size:\s*var\(--tap-target-min\)/);
	assert.match(src, /block-size:\s*var\(--tap-target-min\)/);
	assert.match(src, /background-clip:\s*content-box/);
});

for (const tile of ['RunPhotos.svelte', 'RoutePhotos.svelte', 'ClubPhotos.svelte']) {
	test(`${tile}: the tile actions are OverlayIconButtons, shown on a touch screen`, () => {
		const src = read(tile);
		const actions = src.slice(src.indexOf('<div class="tile-actions">'));
		const block = actions.slice(0, actions.indexOf('</div>'));
		assert.doesNotMatch(block, /<button\b/, 'a hand-built button in .tile-actions');
		assert.match(block, /<OverlayIconButton\b/);
		assert.match(src, /@media \(hover: none\)\s*\{\s*\.tile-actions\s*\{\s*opacity:\s*1;/);
	});
}
