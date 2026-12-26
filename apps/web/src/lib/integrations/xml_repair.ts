const NAME = '[A-Za-z_][\\w.-]*';

// Every alternative stops at the next `<` or runs to the end once, so the scan
// stays linear on text made of openings that never close.
const TOKENS = new RegExp(
	[
		'<!--[\\s\\S]*?(?:-->|$)',
		'<!\\[CDATA\\[[\\s\\S]*?(?:\\]\\]>|$)',
		'<\\?[\\s\\S]*?(?:\\?>|$)',
		'<!DOCTYPE',
		`</?${NAME}(?::${NAME})?(?=[\\s/>])[^<>"']*(?:(?:"[^"<]*"|'[^'<]*')[^<>"']*)*>`,
		'[^<]+',
		'<',
	].join('|'),
	'g',
);
const ELEMENT_PREFIX = new RegExp(`^<(${NAME}):`);
const ATTRIBUTE = new RegExp(`\\s(?:(${NAME}):)?(${NAME})\\s*=\\s*(?:"[^"]*"|'[^']*')`, 'g');
const RAW_AMPERSAND = /&(?!(?:amp|lt|gt|quot|apos|#\d+|#x[\da-fA-F]+);)/g;

/**
 * An XML text its parser refused, with the three faults that have one possible
 * meaning put right: an `&` that starts no reference is a written ampersand,
 * text outside the root element (NUL padding, words left over) is no part of the
 * document, and a namespace prefix the root does not declare is given a
 * declaration there. The phone's parser reads all three as they stand. Comments,
 * CDATA and processing instructions are copied as written, and a document with a
 * DOCTYPE, which may define entities of its own, is returned untouched
 * (decisions § 3392, § 3399).
 */
export function repairXml(source: string): string {
	const out: string[] = [];
	const used = new Set<string>();
	const declared = new Set(['xml', 'xmlns']);
	let root = -1;
	let depth = 0;
	for (const [token] of source.matchAll(TOKENS)) {
		if (token === '<!DOCTYPE') return source;
		if (token.startsWith('<!') || token.startsWith('<?') || token === '<') {
			out.push(token);
			continue;
		}
		if (!token.startsWith('<')) {
			if (depth === 0) out.push(token.trim() === '' ? token : '');
			else out.push(token.replace(RAW_AMPERSAND, '&amp;'));
			continue;
		}
		if (token.startsWith('</')) {
			depth--;
			out.push(token);
			continue;
		}
		const isRoot = root < 0;
		if (isRoot) root = out.length;
		if (!token.endsWith('/>')) depth++;
		const prefix = ELEMENT_PREFIX.exec(token)?.[1];
		if (prefix) used.add(prefix);
		for (const [, attributePrefix, name] of token.matchAll(ATTRIBUTE)) {
			if (attributePrefix === 'xmlns') {
				if (isRoot) declared.add(name);
			} else if (attributePrefix) used.add(attributePrefix);
		}
		out.push(token.replace(RAW_AMPERSAND, '&amp;'));
	}
	const missing = [...used].filter((prefix) => !declared.has(prefix));
	if (missing.length > 0) {
		const declarations = missing.map((prefix) => ` xmlns:${prefix}="urn:undeclared:${prefix}"`).join('');
		out[root] = out[root].replace(/^<[^\s/>]+/, (tag) => tag + declarations);
	}
	return out.join('');
}
