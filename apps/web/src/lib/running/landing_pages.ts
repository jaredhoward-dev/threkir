/// Build-time index of the search-intent landing pages under `/running/<slug>`.
/// Each page is a `.md` file in `./pages/` whose frontmatter mdsvex exposes as
/// `metadata` and whose body compiles to a Svelte component, the same shape
/// as the Learn guides (`#lib/learn/guides.ts`), so every page prerenders.
///
/// A page is a product claim made to people searching for something the app
/// does, so its copy is the owner's to approve. `approved` is the gate and it
/// fails closed: a page without `approved: true` renders `noindex` and stays
/// out of the sitemap (`landingPageEntries` in `#lib/share/sitemap.ts`).

import type { Component } from 'svelte';

export interface LandingPageFrontmatter {
	title: string;
	description: string;
	slug: string;
	updated: string | Date;
	approved?: boolean;
	/// Learn guide slugs to link to instead of repeating what they teach.
	guides?: string[];
	/// A Learn CTA target (`#lib/learn/categories.ts`).
	cta?: { feature?: string };
}

export interface LandingPage {
	slug: string;
	title: string;
	description: string;
	updated: string;
	approved: boolean;
	guides: string[];
	ctaFeature?: string;
	component: Component;
}

const modules = import.meta.glob<{ metadata: LandingPageFrontmatter; default: Component }>(
	'./pages/*.md',
	{ eager: true },
);

const PAGES: LandingPage[] = Object.entries(modules)
	.map(([path, mod]) => {
		const fm = mod.metadata;
		const updated = fm.updated instanceof Date ? fm.updated.toISOString().slice(0, 10) : String(fm.updated);
		return {
			slug: path.replace(/^.*\//, '').replace(/\.md$/, ''),
			title: fm.title,
			description: fm.description,
			updated,
			approved: fm.approved === true,
			guides: fm.guides ?? [],
			ctaFeature: fm.cta?.feature,
			component: mod.default,
		};
	})
	.sort((a, b) => a.slug.localeCompare(b.slug));

export function listLandingPages(): LandingPage[] {
	return PAGES;
}

export function getLandingPage(slug: string): LandingPage | null {
	return PAGES.find((p) => p.slug === slug) ?? null;
}
