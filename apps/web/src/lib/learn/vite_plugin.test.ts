import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripComments } from '#lib/core/strip_comments';
import { estimateReadingMinutes } from './guides_index';
import { READING_MINUTES_ID, learnReadingMinutes, readingMinutesBySlug } from './vite_plugin';

const here = dirname(fileURLToPath(import.meta.url));
const guidesDir = join(here, 'guides');

test('every guide has the estimate its English source gives', () => {
	const minutes = readingMinutesBySlug(guidesDir);
	const slugs = [...new Set(readdirSync(guidesDir).map((f) => f.split('.')[0]))].sort();
	assert.ok(slugs.length >= 9);
	assert.deepEqual(Object.keys(minutes), slugs);
	for (const slug of slugs) {
		assert.equal(
			minutes[slug],
			estimateReadingMinutes(readFileSync(join(guidesDir, `${slug}.md`), 'utf8')),
			slug,
		);
	}
});

test('the module the app imports carries numbers and no guide text', () => {
	const plugin = learnReadingMinutes({ guidesDir });
	const watched: string[] = [];
	const context = { addWatchFile: (file: string) => watched.push(file) };
	const resolveId = plugin.resolveId as unknown as (id: string) => string | null;
	const load = plugin.load as unknown as (this: typeof context, id: string) => string | null;
	const id = resolveId(READING_MINUTES_ID);
	assert.ok(id);
	const code = load.call(context, id);
	assert.equal(code, `export default ${JSON.stringify(readingMinutesBySlug(guidesDir))};\n`);
	assert.match(code, /^export default \{("[a-z0-9-]+":\d+,?)+\};\n$/);
	assert.equal(watched.length, Object.keys(readingMinutesBySlug(guidesDir)).length);
	assert.equal(resolveId('virtual:other'), null);
	assert.equal(load.call(context, '\0virtual:other'), null);
});

test('a guide added while the dev server runs is counted', () => {
	const plugin = learnReadingMinutes({ guidesDir });
	const handlers: Record<string, (file: string) => void> = {};
	const invalidated: unknown[] = [];
	const module = { id: 'minutes' };
	const server = {
		watcher: { on: (event: string, run: (file: string) => void) => (handlers[event] = run) },
		moduleGraph: { getModuleById: () => module, invalidateModule: (m: unknown) => invalidated.push(m) },
	};
	(plugin.configureServer as unknown as (s: typeof server) => void)(server);
	handlers.add(join(here, 'elsewhere.md'));
	assert.equal(invalidated.length, 0);
	handlers.add(join(guidesDir, 'new-guide.md'));
	handlers.unlink(join(guidesDir, 'new-guide.md'));
	assert.deepEqual(invalidated, [module, module]);
});

test('the guide index never imports a guide as raw text', () => {
	const source = stripComments(readFileSync(join(here, 'guides.ts'), 'utf8'));
	assert.doesNotMatch(source, /\?raw/);
});
