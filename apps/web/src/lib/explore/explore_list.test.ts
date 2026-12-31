import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';
import { parse } from 'svelte/compiler';

import { closestForView, listColumnView } from './explore_list.ts';

test('only a wide screen under the Routes tab has the card column', () => {
	assert.equal(listColumnView(true, 'routes'), 'routes');
	assert.equal(listColumnView(true, 'segments'), 'segments');
	assert.equal(listColumnView(true, null), null);
});

test('a phone keeps the sheet rows whatever the link says', () => {
	assert.equal(listColumnView(false, 'routes'), null);
	assert.equal(listColumnView(false, 'segments'), null);
	assert.equal(listColumnView(false, null), null);
});

const near = (layer: string, distanceM: number, name = layer) => ({ layer, name, distanceM });

test('the empty column names the nearest item of its own layer', () => {
	const closest = [near('parks', 500), near('routes', 9000, 'Far Loop'), near('routes', 4000, 'Near Loop'), near('segments', 700)];
	assert.equal(closestForView('routes', closest)?.name, 'Near Loop');
	assert.equal(closestForView('segments', closest)?.name, 'segments');
});

test('another layer is never offered in the view layer’s place', () => {
	assert.equal(closestForView('routes', [near('parks', 500), near('segments', 700), near('races', 10)]), null);
	assert.equal(closestForView('segments', [near('routes', 500)]), null);
});

test('a nearest read that failed or found nothing leaves a plain message', () => {
	assert.equal(closestForView('routes', []), null);
	assert.equal(closestForView('routes', [near('routes', Number.NaN)]), null);
});

test('a tie keeps the first, so the list’s order decides', () => {
	assert.equal(closestForView('routes', [near('routes', 100, 'A'), near('routes', 100, 'B')])?.name, 'A');
});

// Phone width is out of scope for issue #1642: the card column and its empty
// state are drawn only under `headed` / `columnView`, both of which come from
// `listColumnView`, which is null below 64rem.
const PAGE = resolve(new URL('.', import.meta.url).pathname, '../../routes/explore/+page.svelte');
const source = readFileSync(PAGE, 'utf8');
const ROWS = resolve(new URL('.', import.meta.url).pathname, '../components/ExploreRows.svelte');
const rowsSource = readFileSync(ROWS, 'utf8');

type Node = { type?: string; name?: string; test?: { name?: string }; expression?: { callee?: { name?: string } } };

function gatedSites(
	wanted: (n: Node) => boolean,
	from = source,
	gates: readonly string[] = ['headed', 'columnView'],
): { found: number; ungated: number } {
	let found = 0;
	let ungated = 0;
	const visit = (node: unknown, gated: boolean): void => {
		if (Array.isArray(node)) return node.forEach((c) => visit(c, gated));
		if (!node || typeof node !== 'object') return;
		const el = node as Node & { consequent?: unknown; alternate?: unknown };
		if (wanted(el)) {
			found++;
			if (!gated) ungated++;
		}
		if (el.type === 'IfBlock') {
			const name = el.test?.name;
			visit(el.consequent, gated || (name !== undefined && gates.includes(name)));
			visit(el.alternate, gated);
			return;
		}
		for (const [key, value] of Object.entries(node)) if (key !== 'metadata') visit(value, gated);
	};
	visit(parse(from, { modern: true }).fragment, false);
	return { found, ungated };
}

test('the wide rule is 64rem and the column follows it', () => {
	assert.match(source, /const WIDE = '\(min-width: 64rem\)';/);
	assert.match(source, /const columnView = \$derived\(listColumnView\(wide, tabView\)\);/);
	assert.match(source, /const headed = \$derived\(columnView !== null\);/);
});

test('every pickable list on the explore page is the shared rows, as cards only in the wide column', () => {
	const lists = [...source.matchAll(/<ExploreRows\b[^>]*>/g)].map((x) => x[0]);
	assert.equal(lists.length, 4, 'the view list, "Which one?", the found routes and the found places');
	for (const tag of lists) assert.match(tag, / cards=\{headed\}/, `${tag} must take its card form from headed`);
	for (const rows of ['itemRows(listed, ', 'itemRows(pick, ', 'foundRouteRows', 'foundPlaceRows']) {
		assert.ok(lists.some((tag) => tag.includes(`rows={${rows}`)), `no <ExploreRows> draws ${rows}`);
	}
	assert.doesNotMatch(source, /<ListCard\b/, 'a ListCard drawn by the page itself is a second copy of the row');
	assert.doesNotMatch(source, /<button[^>]*class=(?:"|\{\[\s*')row["'][^>]*data-testid="explore-(row|pick|search-result|place-result)/);
});

test('the shared rows draw a ListCard only when asked for cards', () => {
	const cards = gatedSites((n) => n.type === 'Component' && n.name === 'ListCard', rowsSource, ['cards']);
	assert.equal(cards.found, 1, 'one card row, shared by every list');
	assert.equal(cards.ungated, 0, 'a ListCard outside {#if cards} would reach the phone sheet');
	assert.match(rowsSource, /cards = false/, 'plain rows unless the page asks for cards');
	const plain = gatedSites((n) => n.type === 'RegularElement' && n.name === 'button', rowsSource, ['cards']);
	assert.equal(plain.found, 1);
	assert.equal(plain.ungated, 1, 'the plain row is the {:else} of the card');
});

test('the column empty state is rendered only for a column view, and is the only EmptyState', () => {
	const calls = gatedSites((n) => n.type === 'RenderTag' && n.expression?.callee?.name === 'columnEmpty');
	assert.equal(calls.found, 1);
	assert.equal(calls.ungated, 0, 'columnEmpty outside {#if columnView} would reach the phone sheet');
	const empties = (source.match(/<EmptyState\b/g) ?? []).length;
	assert.equal(empties, 1);
	const start = source.indexOf('{#snippet columnEmpty(');
	const end = source.indexOf('{/snippet}', source.indexOf('</EmptyState>'));
	assert.ok(start > 0 && source.indexOf('<EmptyState') > start && end > start);
	const body = source.slice(start, end);
	assert.equal((body.match(/btn-primary/g) ?? []).length, 1, 'one filled primary in the empty column');
});
