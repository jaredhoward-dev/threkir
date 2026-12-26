/// The text of the Learn guides, one chunk per language (`vite_plugin.ts`).
/// Only the article route imports this: a listing, a card or a head tag needs
/// `guides.ts` alone (`guide_import_guard.test.ts` holds that, decisions § 3411).
///
/// A guide is prerendered in English and Svelte hydrates it against the same
/// component, so the English bodies are loaded before the page hydrates and
/// the reader's own language with them, ready for the swap on mount
/// (`structureLocale`, decisions § 1812). A navigation inside the app loads
/// only the language being read.

import type { Component } from 'svelte';
import BODY_LOADERS from 'virtual:learn-guide-bodies';
import { browser } from '$app/env';
import { currentLocale, hydratesServerMarkup } from '#lib/i18n/store.svelte.ts';
import { GuideBodySet } from './body_set';
import { getGuide } from './guides';
import { DEFAULT_LOCALE } from './guides_index';

let changes = $state(0);

const bodies = new GuideBodySet<Component>({
	loaders: BODY_LOADERS,
	onChange: () => (changes += 1),
	onError: (locale, e) => console.warn(`learn: the ${locale} guides failed to load`, e),
});

/// The article the server wrote, kept only when the English bodies could not
/// be fetched to hydrate it: the reader has that text on screen already, and
/// a failed download must not take it away.
let prerendered: { slug: string; html: string } | null = null;

export function guideBody(slug: string, locale: string): Component | null {
	void changes;
	return bodies.body(slug, locale);
}

export function guideBodyFailed(locale: string): boolean {
	void changes;
	return bodies.failed(locale);
}

export function prerenderedGuideBody(slug: string): string | null {
	return prerendered?.slug === slug ? prerendered.html : null;
}

/// Everything the article page needs before it renders. Never rejects.
export async function openGuideBody(slug: string): Promise<void> {
	const reading = loadGuideBody(slug, currentLocale());
	if (!browser || !hydratesServerMarkup()) {
		await reading;
		return;
	}
	const [english] = await Promise.all([bodies.load(DEFAULT_LOCALE), reading]);
	if (english) return;
	const html = document.querySelector('.learn-article .prose')?.innerHTML;
	if (html) prerendered = { slug, html };
}

/// Load the file `slug` is served from in `locale`, or the English one when it
/// cannot be had. Resolves to whether the reader's own is there.
export function loadGuideBody(slug: string, locale: string): Promise<boolean> {
	return bodies.loadOrEnglish(getGuide(slug, locale)?.locale ?? DEFAULT_LOCALE, DEFAULT_LOCALE);
}
