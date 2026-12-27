// The way to a movement's demonstration outside the session player
// (docs/features/exercise_demos.md § Where a movement is picked). What the
// link offers is `exerciseDemoFor`, held by `exercise_demos/match.test.ts`.
// A DOM-free unit test cannot mount a component, so the component's side is
// pinned at source level here: it draws nothing without a match, mounts the
// figure only inside an open dialog, and every surface that lists movements
// reaches the library through the one gated loader.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';

import { stripSvelteComments } from '../core/strip_comments';

const SRC = join(import.meta.dirname, '..', '..');
const read = (path: string) => readFileSync(join(SRC, path), 'utf8');
const code = (path: string) => stripSvelteComments(read(path));
const blank = (text: string) => text.replace(/[^\n]/g, ' ');
const markup = (source: string) =>
	source.replace(/<script[\s\S]*?<\/script(?=[\s/>])[^>]*>/g, blank).replace(/<style[\s\S]*?<\/style(?=[\s/>])[^>]*>/g, blank);
const styles = (source: string) => [...source.matchAll(/<style[^>]*>([\s\S]*?)<\/style(?=[\s/>])[^>]*>/g)].map((m) => m[1]).join('\n');

function sourceFiles(dir: string): string[] {
	return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
		const path = join(dir, entry.name);
		if (entry.isDirectory()) return sourceFiles(path);
		return /\.(svelte|ts)$/.test(entry.name) && !entry.name.endsWith('.test.ts') ? [path] : [];
	});
}

const LINK = 'lib/components/ExerciseDemoLink.svelte';
const FIGURE = 'lib/components/ExerciseDemo.svelte';

/** Every surface outside the session player, and how it hands the library to the link. */
const SURFACES: { file: string; library: string }[] = [
	{ file: 'lib/components/ClassRoutineSteps.svelte', library: 'demos.current' },
	{ file: 'lib/components/ExerciseCataloguePicker.svelte', library: 'demos.current' },
	{ file: 'lib/components/GymExecutionBand.svelte', library: 'demoLibrary' },
	{ file: 'lib/components/GymEditor.svelte', library: 'demos.current' },
	{ file: 'lib/components/RoutineEditor.svelte', library: 'demos.current' },
	{ file: 'lib/components/SessionPlanEditor.svelte', library: 'demos.current' },
	{ file: 'routes/gym/routines/[id]/+page.svelte', library: 'demos.current' },
	{ file: 'routes/gym/routines/library/[id]/+page.svelte', library: 'demos.current' },
	{ file: 'routes/sessions/[id]/+page.svelte', library: 'demos.current' },
];

test('the link draws nothing without a match', () => {
	const source = code(LINK);
	assert.match(source, /const demo = \$derived\(failed \? null : exerciseDemoFor\(library, name\)\);/);
	const body = markup(source).trim();
	assert.ok(body.startsWith('{#if demo}') && body.endsWith('{/if}'), 'all of the markup sits inside {#if demo}');
	assert.equal(body.match(/\{#if demo\}/g)?.length, 1);
});

test('the figure is mounted only inside an open dialog, so nothing animates in a list', () => {
	const body = markup(code(LINK));
	const open = body.indexOf('{#if open}');
	const figure = body.indexOf('<ExerciseDemo ');
	const dialog = body.indexOf('<Modal ');
	assert.ok(open > 0 && dialog > open && figure > dialog, 'Modal and ExerciseDemo sit inside {#if open}');
	assert.equal(body.slice(0, open).includes('<ExerciseDemo'), false);
	assert.match(body, /<svelte:boundary onerror=\{onDemoError\}>\s*<ExerciseDemo howto=\{demo\.howto\} movement=\{demo\.movement\} expanded \/>/);
});

test('the link is the existing "How to do it" entry point, named for its movement', () => {
	const body = markup(code(LINK));
	assert.match(body, /aria-label=\{m\('session\.demo\.howToFor', \{ name: demo\.howto\.title \}\)\}/);
	assert.match(body, />\s*\{m\('session\.demo\.howTo'\)\}\s*<\/button>/);
	assert.match(body, /<button\s+type="button"/);
	assert.match(body, /<Modal open onclose=\{[^}]+\} title=\{demo\.howto\.title\}/);
	const css = styles(read(LINK));
	assert.match(css, /min-height: var\(--tap-target-min\)/);
	assert.match(css, /\.demo-link:focus-visible\s*\{[^}]*outline:/);
});

test('the link itself loads nothing: the library is handed to it', () => {
	const source = code(LINK);
	assert.equal(/exercise_demos\/(load|library|use_library)/.test(source), false);
	assert.equal(/\$effect|fetch\(|import\(/.test(source), false);
});

test('only the gated loader reaches the library chunk', () => {
	const importers = sourceFiles(join(SRC, 'lib'))
		.concat(sourceFiles(join(SRC, 'routes')))
		.filter((file) => /['"][^'"]*\/library\.ts['"]|exercise_demos\/library['"]/.test(stripSvelteComments(readFileSync(file, 'utf8'))))
		.map((file) => relative(SRC, file));
	assert.deepEqual(importers, ['lib/exercise_demos/load.ts']);
	const hook = code('lib/exercise_demos/use_library.svelte.ts');
	assert.match(hook, /loadExerciseDemos\(userId\)/);
	assert.match(hook, /auth\.user\?\.id \?\? null/);
	assert.match(hook, /library = null;/);
});

for (const { file, library } of SURFACES) {
	test(`${file} offers the how-to through the link, from the gated library`, () => {
		const source = code(file);
		const uses = [...markup(source).matchAll(/<ExerciseDemoLink\s+library=\{([^}]+)\}\s+name=\{[^}]+\}\s*\/>/g)];
		assert.equal(uses.length, 1, 'one link, with a library and a name');
		assert.equal(uses[0][1], library);
		assert.equal(markup(source).includes('<ExerciseDemo '), false, 'no figure in the list itself');
		assert.equal(/loadExerciseDemos|matchExerciseDemo/.test(source), false);
		if (library === 'demos.current') {
			assert.match(source, /const demos = exerciseDemoLibrary\(\);/);
		} else {
			assert.match(source, /demoLibrary\?: DemoLibrary \| null;/);
			assert.match(source, /demoLibrary = null \}: Props = \$props\(\)/);
		}
	});
}

test('the gym session runner reads the library once and hands it to its band', () => {
	const source = code('lib/components/GymSessionRunner.svelte');
	assert.match(source, /const demos = exerciseDemoLibrary\(\);/);
	assert.match(markup(source), /<GymExecutionBand\s[^<]*demoLibrary=\{demos\.current\}\s*\/>/);
});

test('every surface that names the link is in the list above', () => {
	const users = sourceFiles(join(SRC, 'lib'))
		.concat(sourceFiles(join(SRC, 'routes')))
		.filter((file) => markup(stripSvelteComments(readFileSync(file, 'utf8'))).includes('<ExerciseDemoLink'))
		.map((file) => relative(SRC, file))
		.sort();
	assert.deepEqual(users, SURFACES.map((s) => s.file).sort());
});

test('the figure and its text fit a 320 px screen: fluid widths, wrapping text, no fixed box', () => {
	const css = styles(read(FIGURE));
	const rule = (selector: string) => {
		const hit = css.match(new RegExp(`(?:^|\\n)\\s*${selector.replace('.', '\\.')}\\s*\\{([^}]*)\\}`));
		assert.ok(hit, `ExerciseDemo.svelte has no ${selector} rule`);
		return hit[1];
	};
	assert.match(rule('.exercise-demo'), /width: 100%;/);
	assert.match(rule('.art'), /width: 100%;/);
	assert.match(rule('.art'), /height: auto;/);
	assert.match(rule('.howto'), /width: 100%;/);
	assert.match(rule('dd'), /overflow-wrap: anywhere;/);
	for (const [, value, unit] of css.matchAll(/(?:^|[\s;{])(?:min-)?width:\s*([\d.]+)(px|rem)/g)) {
		assert.fail(`a fixed width of ${value}${unit} would not shrink with the screen`);
	}
	for (const [, value] of css.matchAll(/max-width:\s*([\d.]+)rem/g)) assert.ok(Number(value) >= 10);
	assert.match(markup(read(FIGURE)), /viewBox="0 0 \{DEMO_VIEW_WIDTH\} \{DEMO_VIEW_HEIGHT\}"/);
});

test('the how-to text opens with the dialog and stays closed in the session player', () => {
	assert.match(markup(read(FIGURE)), /<details class="howto" data-testid="exercise-demo-howto" open=\{expanded\}>/);
	assert.match(code(FIGURE), /let \{ howto, movement, expanded = false \}: Props = \$props\(\);/);
	assert.equal(/<ExerciseDemo [^>]*expanded/.test(markup(code('lib/components/SessionRunner.svelte'))), false);
});
