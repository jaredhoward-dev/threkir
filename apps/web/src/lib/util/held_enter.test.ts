import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { pressMeaning, refuseHeldEnter } from './held_enter';

function refused(key: string, repeat: boolean): boolean {
	let prevented = false;
	refuseHeldEnter({ key, repeat, preventDefault: () => (prevented = true) });
	return prevented;
}

test('a held Enter is refused, its first press is not', () => {
	assert.equal(refused('Enter', false), false);
	assert.equal(refused('Enter', true), true);
});

test('Space, Tab and the arrows keep their default, held or not', () => {
	for (const key of [' ', 'Tab', 'ArrowDown', 'Escape']) {
		assert.equal(refused(key, false), false, key);
		assert.equal(refused(key, true), false, key);
	}
});

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8');

/// The opening tag of every button that calls [handler].
function buttonsCalling(source: string, handler: string): string[] {
	const markup = source.slice(source.indexOf('</script>'));
	return markup
		.split('<button')
		.slice(1)
		.map((rest) => rest.slice(0, rest.search(/[^=]>/) + 2))
		.filter((tag) => new RegExp(`\\b${handler}\\b`).test(tag));
}

test('every button that moves a session on refuses a held Enter', () => {
	const players: [string, string[]][] = [
		['../components/SessionExecutionBand.svelte', ['onStart', 'onDone', 'onSkip', 'onPause']],
		['../components/GymExecutionBand.svelte', ['onComplete', 'onSkip', 'onRewind']],
		['../components/CheckpointManager.svelte', ['move']]
	];
	for (const [file, handlers] of players) {
		const source = read(file);
		for (const handler of handlers) {
			const tags = buttonsCalling(source, handler);
			assert.ok(tags.length > 0, `${file}: no button calls ${handler}`);
			for (const tag of tags) {
				const keydown = tag.match(/onkeydown=\{(\w+)\}/)?.[1];
				assert.ok(keydown, `${file}: ${handler}`);
				if (keydown === 'refuseHeldEnter') continue;
				assert.match(
					source,
					new RegExp(`function ${keydown}\\(e: KeyboardEvent\\) \\{\\s*refuseHeldEnter\\(e\\);`),
					`${file}: ${handler}`
				);
			}
		}
	}
});

test('a press begun as Start and let go as Done does nothing, and the next press counts', () => {
	const press = pressMeaning();
	press.begin('0 start');
	assert.equal(press.counts('0 done'), false);
	assert.equal(press.counts('0 done'), true, 'a refused press is spent');
	press.begin('0 done');
	assert.equal(press.counts('0 done'), true);
});

test('a press given up on is forgotten, and a click with no press before it counts', () => {
	const press = pressMeaning();
	assert.equal(press.counts('0 start'), true);
	press.begin('0 start');
	press.forget();
	assert.equal(press.counts('0 done'), true);
});

test('Start and Done are one button, so it keeps the focus when one becomes the other', () => {
	const source = read('../components/SessionExecutionBand.svelte');
	const start = buttonsCalling(source, 'onStart');
	assert.equal(start.length, 1);
	assert.deepEqual(buttonsCalling(source, 'onDone'), start);
	assert.match(start[0], /if \(mainPress\.counts\(mainMeaning\)\) \(waiting \? onStart : onDone\)\(\);/);
	assert.match(start[0], /onpointerdown=\{\(\) => mainPress\.begin\(mainMeaning\)\}/);
	assert.match(source, /if \(e\.key === ' ' && !e\.repeat\) mainPress\.begin\(mainMeaning\);/);
	assert.match(source, /if \(e\.key === 'Enter' && !e\.repeat\) mainPress\.forget\(\);/);
});

test('a menu refuses it on its trigger and on its rows', () => {
	const source = read('./menu_button.svelte.ts');
	for (const handler of ['onTriggerKeydown', 'onPanelKeydown']) {
		assert.match(
			source,
			new RegExp(`${handler} = \\(e: KeyboardEvent\\) => \\{\\s*refuseHeldEnter\\(e\\);`),
			handler
		);
	}
});
