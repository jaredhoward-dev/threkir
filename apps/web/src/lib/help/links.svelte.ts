// The guides behind a "How this works" link, in the reader's language
// (docs/features/help.md § Entry points). A link needs a guide's id, title and
// routes, so this holds those alone: English is bundled, and a translated
// locale's titles are one small file, fetched the first time a list of titles
// is on screen. Importing the guides here put all of them in every page that
// has such a link (decisions § 3411).

import { browser } from '$app/env';
import { currentLocale } from '#lib/i18n/store.svelte.ts';
import { createLinkIndex, withFetchedTitles, type LinkIndex } from './links';
import ENGLISH from './links.en.json';
import { DEFAULT_LOCALE as SOURCE_LANG } from '../i18n/locale';
import type { GuideLink } from './types';

const englishLinks = (ENGLISH as Omit<GuideLink, 'lang'>[]).map((link) => ({ ...link, lang: SOURCE_LANG }));
const english = createLinkIndex(englishLinks, SOURCE_LANG);

let loaded = $state.raw<Record<string, LinkIndex>>({});
const asked = new Set<string>();

/// Fetches `locale`'s titles once a page view. Never rejects: until they
/// arrive, or if they never do, the titles are the English ones, each marked
/// with its own `lang`.
async function loadTitles(locale: string): Promise<void> {
	asked.add(locale);
	try {
		const res = await fetch(`/help-guides/links.${locale}.json`);
		if (!res.ok) throw new Error(`HTTP ${res.status}`);
		loaded = { ...loaded, [locale]: createLinkIndex(withFetchedTitles(englishLinks, await res.json(), locale), locale) };
	} catch (e) {
		console.warn(`help: the ${locale} guide titles could not be loaded, showing English`, e);
	}
}

export function guideLink(id: string): GuideLink | undefined {
	return english.linkFor(id);
}

/// The guides that describe `routeId`, in contents order. One guide is linked
/// without its title, so only a list of them asks for the locale's titles.
export function guideLinksForRoute(routeId: string): GuideLink[] {
	const links = english.linksForRoute(routeId);
	const locale = currentLocale();
	if (links.length < 2 || locale === SOURCE_LANG) return links;
	const index = loaded[locale];
	if (index) return index.linksForRoute(routeId);
	if (browser && !asked.has(locale)) void loadTitles(locale);
	return links;
}
