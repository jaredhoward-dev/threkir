import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join, sep } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { stripComments } from '../../src/lib/core/strip_comments';

const E2E_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');

/** The one file that may read the page's own scroll size, and this one's samples. */
const ALLOWED = ['fixtures/reflow.ts', 'fixtures/reflow-adoption.test.ts'];

const PAGE = String.raw`document\s*\.\s*(?:documentElement|scrollingElement|body)\b`;
const SIZE = '(?:scrollWidth|clientWidth)';

/** The 1-based lines that read the page's scroll or client width. */
function pageWidthReads(source: string): number[] {
	const code = stripComments(source);
	const readers = [`${PAGE}[!?)\\s]*\\.\\s*${SIZE}\\b`, `\\{[^{}]*\\b${SIZE}\\b[^{}]*\\}\\s*=\\s*${PAGE}`];
	for (const [, name] of code.matchAll(new RegExp(`\\b(?:const|let|var)\\s+(\\w+)\\s*=\\s*${PAGE}!?\\s*[;,\\n]`, 'g'))) {
		readers.push(`\\b${name}[!?]*\\.${SIZE}\\b`);
	}
	const lines = readers.flatMap((reader) =>
		[...code.matchAll(new RegExp(reader, 'g'))].map((m) => code.slice(0, m.index).split('\n').length)
	);
	return [...new Set(lines)].sort((a, b) => a - b);
}

test('no spec measures sideways scroll itself', () => {
	const files = readdirSync(E2E_ROOT, { recursive: true, encoding: 'utf8' })
		.map((file) => file.split(sep).join('/'))
		.filter((file) => file.endsWith('.ts') && !file.includes('node_modules/') && !ALLOWED.includes(file));
	assert.ok(files.length > 100, `only ${files.length} files were read`);
	const offenders = files.flatMap((file) => {
		const lines = pageWidthReads(readFileSync(join(E2E_ROOT, file), 'utf8'));
		return lines.length ? [`${file}:${lines.join(',')}`] : [];
	});
	assert.deepEqual(
		offenders,
		[],
		"The page's clientWidth counts the reserved scrollbar gutter, so comparing with it misses an " +
			'overflow of up to 10px. Use expectNoSidewaysScroll from fixtures/reflow: ' +
			offenders.join(' ')
	);
});

test('the reader sees each way of reading the page width, and no other element', () => {
	for (const source of [
		'document.documentElement.scrollWidth - window.innerWidth',
		'document.scrollingElement!.scrollWidth',
		'const de = document.documentElement;\nde.scrollWidth > 1',
		'const { scrollWidth, clientWidth } = document.documentElement;'
	]) {
		assert.equal(pageWidthReads(source).length, 1, source);
	}
	for (const source of [
		'el.scrollWidth > el.clientWidth',
		'// document.documentElement.scrollWidth',
		'document.documentElement.getBoundingClientRect().right',
		'const main = document.documentElement.querySelector("main");\nmain.scrollWidth'
	]) {
		assert.deepEqual(pageWidthReads(source), [], source);
	}
});
