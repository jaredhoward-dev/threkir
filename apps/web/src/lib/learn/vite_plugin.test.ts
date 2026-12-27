import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DEFAULT_LOCALE, SUPPORTED_LOCALES } from '../i18n/locale';
import { estimateReadingMinutes } from './guides_index';
import { BODIES_ID, READING_MINUTES_ID, bodyLoadersModule, learnGuides, readingMinutesBySlug } from './vite_plugin';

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
	const plugin = learnGuides({ guidesDir });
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
	const plugin = learnGuides({ guidesDir });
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
	assert.equal(invalidated.length, 2 * (2 + SUPPORTED_LOCALES.length));
});

const load = (id: string) => {
	const plugin = learnGuides({ guidesDir });
	const resolved = (plugin.resolveId as unknown as (id: string) => string | null)(id);
	return resolved && (plugin.load as unknown as (this: { addWatchFile(): void }, id: string) => string | null).call({ addWatchFile() {} }, resolved);
};

test('the body table has one lazy import per shipped language and no static one', () => {
	const code = load(BODIES_ID);
	assert.ok(code);
	const locales = [...code.matchAll(/"([^"]+)": \(\) => import\("virtual:learn-guide-bodies\/([^"]+)"\)/g)];
	assert.deepEqual(locales.map((m) => m[1]).sort(), [...SUPPORTED_LOCALES].sort());
	for (const [, key, id] of locales) assert.equal(key, id);
	assert.doesNotMatch(code, /^import /m);
});

test('a language module holds that language\'s file of every guide and no other file', () => {
	const slugs = Object.keys(readingMinutesBySlug(guidesDir));
	for (const locale of SUPPORTED_LOCALES) {
		const code = load(`${BODIES_ID}/${locale}`);
		assert.ok(code, locale);
		const suffix = locale === DEFAULT_LOCALE ? '' : `.${locale}`;
		assert.deepEqual(
			[...code.matchAll(/^import g\d+ from "(.+)";$/gm)].map((m) => m[1]).sort(),
			slugs.map((slug) => join(guidesDir, `${slug}${suffix}.md`)).sort(),
		);
		slugs.forEach((slug) => {
			const n = new RegExp(`"${slug}": g(\\d+),`).exec(code)?.[1];
			assert.ok(n && code.includes(`import g${n} from ${JSON.stringify(join(guidesDir, `${slug}${suffix}.md`))};`), `${locale}/${slug}`);
		});
	}
	assert.equal(load(`${BODIES_ID}/xx`), null);
});

test('a file whose name would break out of the generated code fails the build', () => {
	const dir = mkdtempSync(join(tmpdir(), 'learn-guides-'));
	try {
		writeFileSync(join(dir, 'one.md'), '');
		assert.match(bodyLoadersModule(dir), /import\("virtual:learn-guide-bodies\/en"\)/);
		writeFileSync(join(dir, 'one.d"e.md'), '');
		assert.throws(() => bodyLoadersModule(dir), /is not <slug>\.md/);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
});
