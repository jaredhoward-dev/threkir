/// Build-time index of the Learn guides: what a listing, a card or a head tag
/// needs of each `.md` file under `./guides/`, and none of its text. mdsvex
/// answers a `?metadata` import with the YAML frontmatter alone, so the glob
/// resolves every file at build time without compiling or shipping a body.
/// The bodies are `bodies.svelte.ts`, one chunk per language, which only the
/// article route loads (decisions § 3411).
///
/// The pure index operations (list / resolve / group / localize) live in
/// `guides_index.ts` so they're unit-testable under `tsx` without Vite's
/// glob transform; this module only loads the glob and binds those
/// helpers to the built index. Filename convention: `<slug>.md` is the
/// English guide; a localized variant is `<slug>.<locale>.md` (e.g.
/// `road-running-101.de.md`). `getGuide(slug, locale)` resolves the
/// active locale's file and falls back to English when a localized file
/// is absent.

import READING_MINUTES from 'virtual:learn-reading-minutes';
import * as idx from './guides_index';
import type { GuideFrontmatter, GuideIndexEntry, GuideMeta } from './guides_index';
import { isKnownCategory, isKnownCtaFeature } from './categories';

export type {
	GuideFrontmatter,
	GuideIndexEntry,
	GuideMeta,
} from './guides_index';

const DEFAULT_LOCALE = idx.DEFAULT_LOCALE;

const frontmatter = import.meta.glob<GuideFrontmatter>('./guides/*.md', {
	eager: true,
	query: '?metadata',
	import: 'metadata',
});

/// Whole minutes to read a guide, or `null` for a slug with no source — a
/// card renders no estimate rather than a wrong one.
export function readingMinutes(slug: string): number | null {
	return READING_MINUTES[slug] ?? null;
}

/// Parse a glob path like `./guides/road-running-101.de.md` into
/// `{ slug: 'road-running-101', locale: 'de' }`. A file with no locale
/// segment (`road-running-101.md`) is the English source.
function parseFilename(path: string): { slug: string; locale: string } {
	const stem = path.replace(/^.*\//, '').replace(/\.md$/, '');
	const dot = stem.indexOf('.');
	if (dot === -1) return { slug: stem, locale: DEFAULT_LOCALE };
	return { slug: stem.slice(0, dot), locale: stem.slice(dot + 1) };
}

function buildIndex(): GuideIndexEntry[] {
	const out: GuideIndexEntry[] = [];
	for (const [path, fm] of Object.entries(frontmatter)) {
		const { slug, locale } = parseFilename(path);
		out.push({
			slug,
			locale,
			title: fm.title,
			description: fm.description,
			category: fm.category,
			order: fm.order,
			updated: idx.frontmatterDate(fm.updated),
			heroImage: fm.heroImage,
			cta: fm.cta,
		});
	}
	return out;
}

const ALL_ENTRIES = buildIndex();

export function listGuides(): GuideIndexEntry[] {
	return idx.listGuides(ALL_ENTRIES);
}

export function listGuideSlugs(): string[] {
	return idx.listGuideSlugs(ALL_ENTRIES);
}

export function getGuide(slug: string, locale: string = DEFAULT_LOCALE): GuideIndexEntry | null {
	return idx.getGuide(ALL_ENTRIES, slug, locale);
}

export function isEnglishFallback(slug: string, locale: string): boolean {
	return idx.isEnglishFallback(ALL_ENTRIES, slug, locale);
}

export function localizedGuideMeta(slug: string, locale: string = DEFAULT_LOCALE): GuideMeta | null {
	return idx.localizedGuideMeta(ALL_ENTRIES, slug, locale);
}

export function guidesByCategory(category: string): GuideIndexEntry[] {
	return idx.guidesByCategory(ALL_ENTRIES, category);
}

export function nonEmptyCategories() {
	return idx.nonEmptyCategories(ALL_ENTRIES);
}

export { isKnownCategory, isKnownCtaFeature };
