import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { refuseHeldEnter } from './held_enter';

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
				assert.match(tag, /onkeydown=\{refuseHeldEnter\}/, `${file}: ${handler}`);
			}
		}
	}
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
