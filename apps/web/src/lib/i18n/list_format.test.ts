import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { formatList } from './list_format.ts';

// Decisions § 2717. The phone builds the same lists from ARB templates
// (apps/mobile_android/lib/l10n/list_format.dart); its list_format_test.dart
// pins the same literals as the first three tests here.

test('a list of names reads in the locale\'s own punctuation and conjunction', () => {
	const names = ['Winter base', 'Hill block', 'Summer 5k'];
	assert.equal(formatList(names, 'and', 'en'), 'Winter base, Hill block, and Summer 5k');
	assert.equal(formatList(names, 'and', 'ja'), 'Winter base、Hill block、Summer 5k');
	assert.equal(formatList(names, 'and', 'de'), 'Winter base, Hill block und Summer 5k');
	assert.equal(formatList(['冬のベース', '坂道'], 'and', 'ja'), '冬のベース、坂道');
	assert.equal(formatList(['A', 'B'], 'and', 'en'), 'A and B');
	assert.equal(formatList(['A', 'B'], 'and', 'de'), 'A und B');
	assert.equal(formatList(['Solo'], 'and', 'ja'), 'Solo');
	assert.equal(formatList([], 'and', 'en'), '');
});

test('a plain run has the separator and no conjunction', () => {
	assert.equal(formatList(['1', '3', '5'], 'plain', 'en'), '1, 3, 5');
	assert.equal(formatList(['1', '3', '5'], 'plain', 'ja'), '1、3、5');
	assert.equal(formatList(['1', '3', '5'], 'plain', 'de'), '1, 3, 5');
	assert.equal(formatList(['5 km', 'Tempo'], 'plain', 'ja'), '5 km、Tempo');
});

test('Spanish says "e" before an i sound, "y" otherwise', () => {
	assert.equal(formatList(['Padre', 'hijo'], 'and', 'es'), 'Padre e hijo');
	assert.equal(formatList(['Agua', 'Isla'], 'and', 'es'), 'Agua e Isla');
	assert.equal(formatList(['Agua', 'hielo'], 'and', 'es'), 'Agua y hielo');
	assert.equal(formatList(['A', 'B', 'iglesia'], 'and', 'es'), 'A, B e iglesia');
});

// The phone's half reads three CLDR patterns per locale out of its ARBs. Hold
// every one of them to what the browser's Intl.ListFormat says, so a
// translator's edit or a CLDR change shows up here rather than as a phone
// list that reads differently from the web one.
const ARB_DIR = resolve(dirname(fileURLToPath(import.meta.url)), '../../../../mobile_android/lib/l10n');
const ARB_LOCALES: [string, string][] = [
	['en', 'en'],
	['ja', 'ja'],
	['de', 'de'],
	['fr', 'fr'],
	['es', 'es'],
	['pt', 'pt-PT'],
	['pt_BR', 'pt-BR'],
];

function fill(pattern: string, first: string, second: string): string {
	return pattern.replace('{first}', first).replace('{second}', second);
}

/// Dart's `formatList` without its Spanish rule, which the items below never
/// reach.
function fromArb(arb: Record<string, string>, items: string[], kind: 'and' | 'plain'): string {
	if (items.length === 1) return items[0];
	if (kind === 'plain') return items.reduce((a, b) => fill(arb.listAndMiddle, a, b));
	if (items.length === 2) return fill(arb.listAndPair, items[0], items[1]);
	let out = fill(arb.listAndEnd, items[items.length - 2], items[items.length - 1]);
	for (let i = items.length - 3; i >= 0; i--) out = fill(arb.listAndMiddle, items[i], out);
	return out;
}

test('every ARB\'s list templates give what Intl.ListFormat gives', () => {
	for (const [arbTag, locale] of ARB_LOCALES) {
		const arb = JSON.parse(readFileSync(resolve(ARB_DIR, `app_${arbTag}.arb`), 'utf8')) as Record<string, string>;
		for (const key of ['listAndPair', 'listAndMiddle', 'listAndEnd']) {
			assert.equal(typeof arb[key], 'string', `app_${arbTag}.arb has no ${key}`);
		}
		for (let n = 1; n <= 5; n++) {
			const items = ['Ana', 'Bea', 'Cruz', 'Dora', 'Eva'].slice(0, n);
			for (const kind of ['and', 'plain'] as const) {
				assert.equal(fromArb(arb, items, kind), formatList(items, kind, locale), `${arbTag} ${kind} ×${n}`);
			}
		}
	}
});
