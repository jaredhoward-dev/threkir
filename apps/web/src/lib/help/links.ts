// The pure half of the "How this works" link index: which guides a link leads
// to and what each is called, from the generated `links.en.json` and a
// translated locale's titles (scripts/gen_help_guides.mjs). Guide text is not
// here; that is `catalogue.ts`, which only the /help pages load.

import { contentsOrder } from './order';
import type { GuideLink } from './types';

export interface LinkIndex {
	linkFor(id: string): GuideLink | undefined;
	linksForRoute(routeId: string): GuideLink[];
}

export function createLinkIndex(links: readonly GuideLink[], lang = 'en'): LinkIndex {
	const ordered = contentsOrder(links, lang);
	return {
		linkFor: (id) => ordered.find((l) => l.id === id),
		linksForRoute: (routeId) => ordered.filter((l) => l.routes?.includes(routeId)),
	};
}

/// The English links with a fetched `links.<lang>.json`'s titles in place. A
/// guide that file does not name, or names with anything but a title, keeps
/// its English one and says so in `lang`.
export function withFetchedTitles(english: readonly GuideLink[], raw: unknown, lang: string): GuideLink[] {
	const titles = raw && typeof raw === 'object' && !Array.isArray(raw) ? (raw as Record<string, unknown>) : {};
	return english.map((link) => {
		const title = Object.hasOwn(titles, link.id) ? titles[link.id] : undefined;
		return typeof title === 'string' && title.trim() ? { ...link, title, lang } : link;
	});
}
