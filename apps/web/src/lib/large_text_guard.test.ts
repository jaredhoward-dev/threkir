import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';

// At very large text on a narrow screen (`max-width: 17rem`) app.css names the
// rows that wrap and the labels that may break, by the class their components
// give them. Those classes are scoped, so nothing else notices when one is
// renamed and its row goes back to running off the screen (WCAG 1.4.10).

const SRC = resolve(new URL('.', import.meta.url).pathname, '..');
const uncommented = (css: string) => css.replace(/\/\*[\s\S]*?\*\//g, '');

const styles = readdirSync(SRC, { recursive: true, encoding: 'utf-8' })
	.filter((f) => f.endsWith('.svelte'))
	.map((f) => /<style[^>]*>([\s\S]*)<\/style(?=[\s/>])[^>]*>/.exec(readFileSync(join(SRC, f), 'utf-8'))?.[1])
	.filter((css) => css !== undefined)
	.map(uncommented);

/** Whether some component gives exactly this selector a rule matching `decl`. */
function drawn(selector: string, decl: RegExp): boolean {
	return styles.some((css) =>
		[...css.matchAll(/([^{}]+)\{([^{}]*)\}/g)].some(
			([, selectors, body]) =>
				selectors.split(',').some((s) => s.trim() === selector) && decl.test(body)
		)
	);
}

function listBefore(declaration: string): string[] {
	const css = uncommented(readFileSync(join(SRC, 'app.css'), 'utf-8'));
	const block = css.slice(css.lastIndexOf('@media (max-width: 17rem)'));
	const rule = [...block.matchAll(/([^{}]+)\{([^{}]*)\}/g)].find(
		([, selector, body]) => body.trim() === declaration && !selector.includes('::')
	);
	assert.ok(rule, `app.css has a large-text rule holding only "${declaration}"`);
	return rule[1]
		.replace(/^[\s\S]*:is\(([\s\S]*)\)\s*$/, '$1')
		.split(',')
		.map((s) => s.trim());
}

test('large text: every row app.css wraps is a flex row some component draws', () => {
	const names = listBefore('flex-wrap: wrap;');
	assert.ok(names.length > 20);
	assert.deepEqual(names.filter((n) => !drawn(n, /display:\s*(inline-)?flex/)), []);
});

test('large text: every label app.css lets break is one a component keeps on one line', () => {
	const names = listBefore('white-space: normal;');
	assert.ok(names.length > 5);
	assert.deepEqual(names.filter((n) => !drawn(n, /white-space:\s*nowrap/)), []);
});

test('large text: app.css gives every kind of date and time field a page draws room for its value', () => {
	const types = new Set(
		readdirSync(SRC, { recursive: true, encoding: 'utf-8' })
			.filter((f) => f.endsWith('.svelte'))
			.flatMap((f) => [
				...readFileSync(join(SRC, f), 'utf-8').matchAll(/\btype="(date|time|datetime-local|month|week)"/g)
			])
			.map(([, type]) => type)
	);
	assert.ok(types.size >= 3);
	const css = uncommented(readFileSync(join(SRC, 'app.css'), 'utf-8'));
	const block = css.slice(css.lastIndexOf('@media (max-width: 17rem)'));
	const rules = [...block.matchAll(/([^{}]+)\{([^{}]*)\}/g)].filter(([, selector]) => /\[type=/.test(selector));
	for (const wanted of [/padding-inline:/, /padding-block-end:/, /position:\s*absolute/]) {
		const rule = rules.find(([, , body]) => wanted.test(body));
		assert.ok(rule, `app.css has a large-text date field rule with ${wanted}`);
		assert.deepEqual([...types].filter((type) => !rule[1].includes(`[type='${type}']`)), []);
	}
	assert.match(block, /::-webkit-datetime-edit-fields-wrapper\s*\{\s*white-space:\s*normal/);
});
