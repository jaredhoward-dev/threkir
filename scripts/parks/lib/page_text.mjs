// The visible text of an untrusted web page, as a list of blocks (a paragraph,
// a list item, a heading), for the two jobs that read park websites (issue
// #1647, decisions § 3205 and § 3206). It is a scanner, not a browser: it reads the page once from front to back, runs
// nothing, follows nothing, and returns plain text with no markup in it.
// The parks scripts have no dependencies, so there is no HTML parser to use.

/** Less text than this on a whole page is a script-drawn page or a block page. */
export const MIN_PAGE_TEXT = 200;
/** Elements a visitor never reads as text, dropped with everything inside. */
const UNSEEN = ['noscript', 'template', 'svg'];
/** Elements around a page's own text: menus and controls. */
const SURROUNDINGS = ['nav', 'footer', 'select', 'button'];
/** Elements whose content is not markup, so a `<` in it opens nothing. */
const RAW_TEXT = new Set(['script', 'style', 'textarea', 'title', 'iframe']);
const BLOCKS = new Set([
	'address', 'article', 'aside', 'blockquote', 'body', 'button', 'caption', 'dd', 'details', 'div', 'dl', 'dt', 'fieldset', 'figcaption', 'figure', 'footer', 'form',
	'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'header', 'hr', 'li', 'main', 'nav', 'ol', 'option', 'p', 'pre', 'section', 'summary', 'table', 'tbody', 'td', 'tfoot', 'th', 'thead', 'title', 'tr', 'ul',
]);
/** @type {Record<string, string>} */
const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', ndash: '–', mdash: '—', lsquo: '‘', rsquo: '’', ldquo: '“', rdquo: '”', hellip: '…', deg: '°', frac12: '½', frac14: '¼', frac34: '¾' };

/** @param {string} text */
function decodeEntities(text) {
	return text.replace(/&(#x[0-9a-f]{1,6}|#\d{1,7}|[a-z][a-z0-9]{1,9});/gi, (whole, /** @type {string} */ name) => {
		if (name[0] !== '#') return ENTITIES[name.toLowerCase()] ?? whole;
		const code = /^#x/i.test(name) ? parseInt(name.slice(2), 16) : Number(name.slice(1));
		return code > 0 && code <= 0x10ffff && !(code >= 0xd800 && code <= 0xdfff) ? String.fromCodePoint(code) : ' ';
	});
}

/**
 * One line of plain text: entities decoded, runs of space collapsed, and
 * control, zero-width and direction-changing characters removed.
 *
 * @param {string} text
 */
export function plainLine(text) {
	return decodeEntities(text)
		.normalize('NFC')
		.replace(/[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]/g, '')
		.replace(/[\p{Cc}\s]+/gu, ' ')
		.trim();
}

/**
 * The index of the `>` that ends the tag opened at `from`, quotes respected,
 * or -1 when the page ends first.
 *
 * @param {string} html
 * @param {number} from
 */
function tagEnd(html, from) {
	let quote = '';
	for (let i = from; i < html.length; i++) {
		const c = html[i];
		if (quote !== '') {
			if (c === quote) quote = '';
		} else if (c === '>') return i;
		else if ((c === '"' || c === "'") && html[i - 1] === '=') quote = c;
	}
	return -1;
}

/**
 * The page's text blocks, in page order. `within` narrows them to the first
 * element with that id or that tag name; null means the page has no such
 * element, which is different from an element with no text in it.
 *
 * `everything` also gives the page's title, menus and footer, ends a block at a
 * line break and reads any other tag as a space: for a reader that looks for one sentence wherever it is,
 * where the default is for one that compares a page with itself over time.
 *
 * @param {string} html
 * @param {{ id?: string | null, tag?: string | null, everything?: boolean }} [opts]
 * @returns {string[] | null}
 */
export function textBlocks(html, { id = null, tag = null, everything = false } = {}) {
	const droppedNames = new Set(everything ? UNSEEN : [...UNSEEN, ...SURROUNDINGS]);
	const scoped = id !== null || tag !== null;
	/** @type {string[]} */
	const blocks = [];
	let buffer = '';
	/** @type {{ name: string, depth: number } | null} */
	let scope = null;
	/** @type {{ name: string, depth: number } | null} */
	let dropped = null;
	let found = !scoped;

	const flush = () => {
		const line = plainLine(buffer);
		if (line !== '') blocks.push(line);
		buffer = '';
	};
	/** @param {string} text */
	const take = (text) => {
		if (dropped === null && (!scoped || scope !== null)) buffer += text;
	};

	let at = 0;
	while (at < html.length) {
		const open = html.indexOf('<', at);
		if (open === -1) {
			take(html.slice(at));
			break;
		}
		take(html.slice(at, open));
		if (html.startsWith('<!--', open)) {
			const end = html.indexOf('-->', open + 4);
			if (end === -1) break;
			at = end + 3;
			continue;
		}
		const name = /^<(\/?)([a-z][a-z0-9-]*)/i.exec(html.slice(open, open + 40));
		if (name === null) {
			if (html[open + 1] === '!' || html[open + 1] === '?' || html[open + 1] === '/') {
				const end = html.indexOf('>', open);
				if (end === -1) break;
				at = end + 1;
			} else {
				take('<');
				at = open + 1;
			}
			continue;
		}
		const end = tagEnd(html, open + name[0].length);
		if (end === -1) break;
		at = end + 1;
		const closing = name[1] === '/';
		const el = name[2].toLowerCase();

		if (!closing && RAW_TEXT.has(el) && !(everything && el === 'title')) {
			const close = new RegExp(`</${el}`, 'gi');
			close.lastIndex = at;
			const match = close.exec(html);
			if (match === null) break;
			at = match.index;
			continue;
		}
		if (dropped !== null) {
			if (el === dropped.name) {
				dropped.depth += closing ? -1 : 1;
				if (dropped.depth === 0) dropped = null;
			}
			continue;
		}
		if (!closing && droppedNames.has(el)) {
			if (html[end - 1] !== '/') dropped = { name: el, depth: 1 };
			continue;
		}
		if (scope !== null && el === scope.name) {
			scope.depth += closing ? -1 : 1;
			if (scope.depth === 0) {
				flush();
				return blocks;
			}
		} else if (scoped && !found && !closing) {
			const elementId = /\sid\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/i.exec(html.slice(open, end));
			if (id !== null ? elementId !== null && (elementId[1] ?? elementId[2] ?? elementId[3]) === id : el === tag) {
				found = true;
				scope = { name: el, depth: 1 };
				buffer = '';
				continue;
			}
		}
		if (BLOCKS.has(el) || (everything && el === 'br')) {
			if (dropped === null && (!scoped || scope !== null)) flush();
		} else if (everything || el === 'br') take(' ');
	}
	flush();
	return found ? blocks : null;
}
