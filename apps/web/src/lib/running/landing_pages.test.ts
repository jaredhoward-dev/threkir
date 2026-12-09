// The search-intent landing pages (`/running/<slug>`) and their approval gate.
//
// `landing_pages.ts` loads the pages through `import.meta.glob`, which raw tsx
// cannot resolve, so this reads the same `.md` files off disk. The artifact
// half (each page prerendered with its head, `noindex` while a draft) is in
// `src/lib/seo/prerendered_head_contract.test.ts`, which needs a build.
//
// Invocation: npx tsx --test src/lib/running/landing_pages.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

import { isKnownCtaFeature } from '../learn/categories';
import { buildSitemap, landingPageEntries } from '../share/sitemap';

const here = dirname(fileURLToPath(import.meta.url));
const PAGES_DIR = join(here, 'pages');
const GUIDES_DIR = resolve(here, '..', 'learn', 'guides');
const ROUTES = resolve(here, '..', '..', 'routes');

type LandingFrontmatter = {
	title?: string;
	description?: string;
	slug?: string;
	updated?: string;
	approved?: string;
	guides: string[];
	cta?: Record<string, string>;
};

/// The frontmatter shapes these files use: `key: value`, a `key:` followed by
/// `  - item` lines, or a `key:` followed by `  sub: value` lines.
function parseLandingFrontmatter(src: string): LandingFrontmatter {
	const match = /^---\n([\s\S]*?)\n---/.exec(src);
	assert.ok(match, 'no frontmatter block');
	const fm: Record<string, unknown> = { guides: [] };
	let open = '';
	for (const raw of match[1].split('\n')) {
		if (raw.trim() === '') continue;
		const item = /^\s+-\s+(.+)$/.exec(raw);
		if (item) {
			(fm[open] as string[]).push(item[1].trim());
			continue;
		}
		const sub = /^\s+(\w+):\s*(.+)$/.exec(raw);
		if (sub) {
			(fm[open] as Record<string, string>)[sub[1]] = sub[2].trim();
			continue;
		}
		const kv = /^(\w+):\s*(.*)$/.exec(raw);
		assert.ok(kv, `unreadable frontmatter line: ${raw}`);
		open = kv[1];
		if (kv[2] !== '') fm[open] = kv[2].trim();
		else fm[open] = open === 'guides' ? [] : {};
	}
	return fm as LandingFrontmatter;
}

function readLandingPages(): Array<{ file: string; fm: LandingFrontmatter; body: string }> {
	return readdirSync(PAGES_DIR)
		.filter((f) => f.endsWith('.md'))
		.sort()
		.map((file) => {
			const src = readFileSync(join(PAGES_DIR, file), 'utf8');
			return { file, fm: parseLandingFrontmatter(src), body: src.replace(/^---\n[\s\S]*?\n---\n/, '') };
		});
}

const pages = readLandingPages();

test('there are landing pages to check', () => {
	assert.ok(pages.length >= 3, `found ${pages.length}`);
});

test('every page has a slug matching its file, a title, a description and a date', () => {
	for (const { file, fm } of pages) {
		assert.equal(fm.slug, file.replace(/\.md$/, ''), `${file}: slug`);
		assert.match(fm.slug ?? '', /^[a-z0-9]+(?:-[a-z0-9]+)*$/, `${file}: slug shape`);
		assert.ok(fm.title && fm.title.length > 0, `${file}: title`);
		assert.match(fm.updated ?? '', /^\d{4}-\d{2}-\d{2}$/, `${file}: updated`);
		// Search results cut a description near 160 characters.
		assert.ok(fm.description && fm.description.length <= 160, `${file}: description length ${fm.description?.length}`);
	}
});

test('the approval gate is an explicit boolean on every page', () => {
	// A missing or misspelled `approved` reads as a draft (fail-closed in
	// landing_pages.ts); here it is a mistake, so the owner's flip is a
	// one-word edit of a line that is already there.
	for (const { file, fm } of pages) {
		assert.ok(fm.approved === 'true' || fm.approved === 'false', `${file}: approved is ${fm.approved}`);
	}
});

test('linked guides and CTA targets exist', () => {
	for (const { file, fm } of pages) {
		for (const slug of fm.guides) {
			assert.ok(existsSync(join(GUIDES_DIR, `${slug}.md`)), `${file}: no learn guide ${slug}`);
		}
		if (fm.cta?.feature) assert.ok(isKnownCtaFeature(fm.cta.feature), `${file}: CTA ${fm.cta.feature}`);
	}
});

test('a landing page slug is not also a learn guide', () => {
	// The learn guide is the page for that intent; a second page for the
	// same search would compete with it.
	for (const { fm } of pages) {
		assert.equal(existsSync(join(GUIDES_DIR, `${fm.slug}.md`)), false, fm.slug);
	}
});

test('the body carries no placeholder, note to the owner, or unreviewed figure marker', () => {
	for (const { file, body } of pages) {
		assert.doesNotMatch(body, /TODO|TBD|\[ \]|\bXX+\b|lorem|placeholder/i, file);
	}
});

test('the route the pages are served from exists and prerenders', () => {
	const page = join(ROUTES, 'running', '[slug]', '+page.ts');
	assert.ok(existsSync(page));
	assert.match(readFileSync(page, 'utf8'), /export const prerender = true/);
});

test('landingPageEntries lists only approved pages', () => {
	const entries = landingPageEntries('https://threkir.com/', [
		{ slug: 'draft', approved: false },
		{ slug: 'live', approved: true, updated: '2026-12-08' },
	]);
	assert.deepEqual(entries, [
		{ loc: 'https://threkir.com/running/live', lastmod: '2026-12-08', changefreq: 'monthly', priority: 0.7 },
	]);
});

test('no draft page reaches the sitemap', () => {
	const xml = buildSitemap(
		landingPageEntries(
			'https://threkir.com',
			pages.map(({ fm }) => ({ slug: fm.slug ?? '', updated: fm.updated, approved: fm.approved === 'true' })),
		),
	);
	for (const { fm } of pages) {
		assert.equal(
			xml.includes(`/running/${fm.slug}<`),
			fm.approved === 'true',
			`${fm.slug}: in the sitemap exactly when approved`,
		);
	}
});
