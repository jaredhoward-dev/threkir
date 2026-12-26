/// Who may import guide text (decisions § 3411). A "How this works" link needs
/// a guide's title and routes, and a Learn card its title and description, so
/// neither may reach the text: one static import of the full help index put
/// every English help guide (49 KB gzipped) in 11 pages, and one eager glob
/// put every Learn guide in all seven languages (81 KB) in each Learn page.
/// The build is green either way, so this reads every import in the app and
/// follows it.
///   npx tsx --test src/lib/guide_import_guard.test.ts
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripComments } from './core/strip_comments';

const SRC = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const LEARN_BODIES = 'virtual:learn-guide-bodies';

/// `static` is loaded with the file that names it, `lazy` when it runs.
type Edge = { target: string; kind: 'static' | 'lazy'; query: string };

export function edges(source: string): Edge[] {
	const code = stripComments(source);
	const out: Edge[] = [];
	for (const m of code.matchAll(/\b(import|export)\s+(type\s+)?(?:[\w*{}$,\s]+?\s+from\s+)?(['"])([^'"\n]+)\3/g)) {
		if (!m[2]) out.push({ target: m[4], kind: 'static', query: '' });
	}
	for (const m of code.matchAll(/\bimport\s*\(\s*(['"`])([^'"`\n]+)\1/g)) out.push({ target: m[2], kind: 'lazy', query: '' });
	for (const m of code.matchAll(/import\.meta\.glob\s*(?:<[^(]*>)?\s*\(\s*(\[[^\]]*\]|['"`][^'"`]+['"`])\s*(?:,\s*(\{[^}]*\}))?/g)) {
		const options = m[2] ?? '';
		const kind = /eager:\s*true/.test(options) ? 'static' : 'lazy';
		const query = /query:\s*['"`]([^'"`]+)/.exec(options)?.[1] ?? '';
		for (const p of m[1].matchAll(/['"`]([^'"`]+)['"`]/g)) {
			if (!p[1].startsWith('!')) out.push({ target: p[1], kind, query });
		}
	}
	return out;
}

/// The path under `src/` an import names, or its virtual id, or null for a
/// package. A glob keeps its pattern.
function resolved(from: string, target: string): string | null {
	const [path] = target.split('?');
	if (path.startsWith('virtual:')) return path;
	const abs = path.startsWith('#lib/') ? join(SRC, 'lib', path.slice(5)) : path.startsWith('.') ? resolve(SRC, dirname(from), path) : null;
	if (!abs) return null;
	if (path.includes('*')) return relative(SRC, abs);
	const file = [abs, `${abs}.ts`, `${abs}.svelte.ts`, join(abs, 'index.ts')].find((f) => existsSync(f) && statSync(f).isFile());
	return file ? relative(SRC, file) : null;
}

const files = readdirSync(SRC, { recursive: true, encoding: 'utf8' })
	.filter((f) => /\.(ts|js|svelte)$/.test(f) && !/\.(test|d)\.ts$/.test(f))
	.map((f) => f.split('\\').join('/'));

const graph = new Map(
	files.map((file) => [
		file,
		edges(readFileSync(join(SRC, file), 'utf8')).flatMap((e) => {
			const target = resolved(file, e.target);
			const query = e.query || (e.target.includes('?') ? `?${e.target.split('?')[1]}` : '');
			return target ? [{ ...e, target, query }] : [];
		}),
	]),
);

/// Everything `file` loads with it, each with the import that brought it.
function loadedWith(file: string): Map<string, string> {
	const from = new Map<string, string>();
	const queue = [file];
	while (queue.length) {
		const at = queue.pop()!;
		for (const e of graph.get(at) ?? []) {
			if (e.kind !== 'static' || from.has(e.target)) continue;
			from.set(e.target, at);
			queue.push(e.target);
		}
	}
	return from;
}

const isHelpText = (target: string) =>
	/^lib\/help\/(guides|translations)\//.test(target) || target === 'lib/help/index.ts';

const routeFiles = files.filter((f) => /^routes\/(.*\/)?\+/.test(f));

test('only the /help pages load the text of the help guides', () => {
	const problems: string[] = [];
	const loads = new Set<string>();
	for (const file of routeFiles) {
		for (const [target, by] of loadedWith(file)) {
			if (!isHelpText(target)) continue;
			loads.add(file);
			if (!file.startsWith('routes/help/')) problems.push(`${file} loads ${target}, imported by ${by}`);
		}
	}
	assert.deepEqual(problems, [], 'a link needs `#lib/help/links.svelte.ts`, not the guides');
	assert.ok(loads.has('routes/help/+page.svelte'), 'the scan no longer sees the help pages load their guides');
});

test('a Learn guide\'s text reaches the app only through the one-language chunks', () => {
	const problems: string[] = [];
	let metadata = 0;
	for (const [file, list] of graph) {
		for (const e of list) {
			if (!/^lib\/learn\/guides\/.*\.md$/.test(e.target)) continue;
			if (e.query === '?metadata') metadata += 1;
			else problems.push(`${file} imports ${e.target}${e.query}`);
		}
	}
	assert.deepEqual(problems, [], 'import frontmatter with `?metadata`; the text is `#lib/learn/bodies.svelte.ts`');
	assert.equal(metadata, 1, 'the scan no longer sees guides.ts import the frontmatter');
});

test('only the article page loads the table of Learn guide bodies, and none of its languages', () => {
	const importers = [...graph].flatMap(([file, list]) => list.filter((e) => e.target.startsWith(LEARN_BODIES)).map((e) => `${file} ${e.target}`));
	assert.deepEqual(importers, [`lib/learn/bodies.svelte.ts ${LEARN_BODIES}`]);
	const pages = routeFiles.filter((f) => loadedWith(f).has(LEARN_BODIES));
	assert.deepEqual(pages.sort(), ['routes/learn/[slug]/+page.svelte', 'routes/learn/[slug]/+page.ts']);
});

test('the import reader sees each form, and tells what loads now from what loads later', () => {
	const at = (source: string) => edges(source).map((e) => [e.target, e.kind, e.query]);
	assert.deepEqual(at("import { a,\n\tb } from './a';\nimport './b.css';\nexport * from './c';\nexport { d } from './d';"), [
		['./a', 'static', ''],
		['./b.css', 'static', ''],
		['./c', 'static', ''],
		['./d', 'static', ''],
	]);
	assert.deepEqual(at("import type { T } from './t';\n// import './no';\nexport type { U } from './u';"), []);
	assert.deepEqual(at("const x = await import('./x');"), [['./x', 'lazy', '']]);
	assert.deepEqual(at("import.meta.glob<{ g: G }>(['./g/*.ts', '!./g/*.test.ts'], { eager: true })"), [['./g/*.ts', 'static', '']]);
	assert.deepEqual(at("import.meta.glob('./*.md', { query: '?metadata', eager: true })"), [['./*.md', 'static', '?metadata']]);
	assert.deepEqual(at("import.meta.glob('./*.md')"), [['./*.md', 'lazy', '']]);
});
