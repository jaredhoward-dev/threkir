// A localised template with one piece that needs its own markup ("<strong>
// course name</strong>. Tell us…", a value in bold after a label): the
// template is rendered with a sentinel in that slot and split around it, so
// the locale's punctuation and word order stay in the catalogue and the
// component only wraps the slot (decisions § 2714).

const SLOT = '\u0000';

/**
 * `render` is called once with the sentinel standing in for the marked-up
 * piece; the result is the text before and after it. A template that drops
 * the slot returns the whole text as `before`.
 */
export function aroundSlot(render: (slot: string) => string): { before: string; after: string } {
	const text = render(SLOT);
	const at = text.indexOf(SLOT);
	if (at < 0) return { before: text, after: '' };
	return { before: text.slice(0, at), after: text.slice(at + SLOT.length) };
}
