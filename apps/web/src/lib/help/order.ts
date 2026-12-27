// The order guides are listed in, shared by the full index (`catalogue.ts`)
// and the small link index (`links.svelte.ts`), so a page's list of guides and
// the help contents agree.

import type { Guide, GuideCategory, GuideKind } from './types';

/// Display order of the contents page, and the full set a guide may name.
export const GUIDE_CATEGORIES: readonly GuideCategory[] = [
	'running',
	'races',
	'clubs',
	'paid-classes',
	'instructors',
	'account',
];
export const GUIDE_KINDS: readonly GuideKind[] = ['start', 'how-to', 'explainer'];

/// `lang` is the language the titles are in, which decides how they sort
/// within a kind.
export function contentsOrder<G extends Pick<Guide, 'category' | 'kind' | 'title'>>(guides: readonly G[], lang = 'en'): G[] {
	return [...guides].sort(
		(a, b) =>
			GUIDE_CATEGORIES.indexOf(a.category) - GUIDE_CATEGORIES.indexOf(b.category) ||
			GUIDE_KINDS.indexOf(a.kind) - GUIDE_KINDS.indexOf(b.kind) ||
			a.title.localeCompare(b.title, lang),
	);
}
