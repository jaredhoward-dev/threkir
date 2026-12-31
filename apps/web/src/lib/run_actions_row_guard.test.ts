// The run page's icon actions must fit a 320 px phone. The row holds up to
// eight fixed-size targets, so it only fits if it may leave the title's line
// and wrap. tests-e2e/runs/actions-row-fit.spec.ts measures the rendered page;
// this reads the rules that make it so.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const source = readFileSync(resolve('src/routes/runs/[id]/+page.svelte'), 'utf-8');
const css = source.slice(source.lastIndexOf('<style>'));

function rules(selector: string): string[] {
	const escaped = selector.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
	return [...css.matchAll(new RegExp(`(?:^|[\\n,}])\\s*${escaped}\\s*\\{([^}]*)\\}`, 'g'))].map((m) => m[1]);
}

function rootTokenPx(name: string): number {
	const app = readFileSync(resolve('src/app.css'), 'utf-8');
	const value = app.match(new RegExp(`${name}:\\s*([\\d.]+)(px|rem);`));
	assert.ok(value, `${name} is declared in app.css`);
	return Number(value[1]) * (value[2] === 'rem' ? 16 : 1);
}

test('run page: the actions row wraps and never refuses to shrink', () => {
	const row = rules('.action-btns');
	assert.equal(row.length, 1, 'one .action-btns rule, so no breakpoint can undo the wrap');
	assert.match(row[0], /flex-wrap:\s*wrap;/);
	assert.match(row[0], /max-width:\s*100%;/);
	assert.doesNotMatch(row[0], /flex-shrink:\s*0|nowrap|overflow/);
});

test('run page: the header lets the actions row drop under the title', () => {
	const header = rules('.detail-header-top');
	assert.equal(header.length, 1, 'one .detail-header-top rule');
	assert.match(header[0], /flex-wrap:\s*wrap;/);
	assert.doesNotMatch(header[0], /flex-direction:\s*column/);
});

test('run page: an action keeps the shared tap target and a full row of them needs the wrap at 320 px', () => {
	const button = rules('.icon-btn');
	assert.equal(button.length, 1);
	assert.match(button[0], /width:\s*var\(--tap-target-min\);/);
	assert.match(button[0], /height:\s*var\(--tap-target-min\);/);

	const target = rootTokenPx('--tap-target-min');
	assert.ok(target >= 44, 'the shared tap target is at least 44 px');

	const markup = source.slice(0, source.lastIndexOf('<style>'));
	const ownerRow = markup.slice(
		markup.indexOf('<div class="action-btns"'),
		markup.indexOf('{:else if auth.loggedIn}', markup.indexOf('<div class="action-btns"')),
	);
	const buttons = [...ownerRow.matchAll(/class=(?:"|\{\[\s*')icon-btn[ "']/g)].length;
	assert.equal(buttons, 8, 'the owner row holds eight actions at most');

	const gap = rootTokenPx('--space-2xs');
	const panel = 320 - 2 * rootTokenPx('--space-md');
	const perLine = Math.floor((panel + gap) / (target + gap));
	assert.ok(buttons * target > panel, 'eight targets are wider than a 320 px phone, so one line cannot hold them');
	assert.ok(perLine >= 4, `a 320 px phone holds ${perLine} targets a line, so the row needs two lines at most`);
});
