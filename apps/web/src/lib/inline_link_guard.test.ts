import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { parse } from 'svelte/compiler';

// WCAG 1.4.1: a link inside a sentence may not be told from the words around it
// by colour alone. The reset in app.css takes every underline away, and one rule
// beside it gives it back in a paragraph and on the legal pages. This parses
// every component and fails on a link that touches words and ends up without one.
//
// "Touches words" is what keeps it quiet: the link's next-door neighbour in the
// same element is text, or an expression that prints some. A name in a row whose
// other cells are elements is a list entry, not a link in a sentence.

const SRC = resolve(import.meta.dirname, '..');
const APP_CSS = readFileSync(join(SRC, 'app.css'), 'utf8');

type Node = { type: string; start: number; end: number; [key: string]: unknown };
type Element = { name: string; classes: Set<string> };
type Rule = { selectors: string[]; decoration: string };

const isNode = (v: unknown): v is Node =>
	typeof v === 'object' && v !== null && typeof (v as Node).type === 'string';

const children = (n: Node): Node[] =>
	n.type === 'Fragment'
		? (n.nodes as Node[])
		: ['fragment', 'consequent', 'alternate', 'body', 'fallback', 'pending', 'then', 'catch']
				.map((k) => n[k])
				.filter(isNode);

const drawn = (nodes: Node[]) =>
	nodes.filter((n) => n.type !== 'Comment' && !(n.type === 'Text' && !String(n.data).trim()));

function endsInWords(n: Node | undefined, edge: 0 | -1): boolean {
	if (!n) return false;
	if (n.type === 'ExpressionTag') return true;
	if (n.type === 'Text') return /\p{L}{2}/u.test(String(n.data));
	if (n.type !== 'IfBlock') return false;
	return children(n).some((branch) => endsInWords(drawn(children(branch)).at(edge), edge));
}

function classesOf(el: Node, source: string): Set<string> {
	const attributes = el.attributes as Node[];
	const named = attributes.find((a) => a.type === 'Attribute' && a.name === 'class');
	const words = named ? (source.slice(named.start, named.end).match(/[\w-]+/g) ?? []).slice(1) : [];
	return new Set([
		...words,
		...attributes.filter((a) => a.type === 'ClassDirective').map((a) => String(a.name)),
	]);
}

function styleRules(css: Node | null, source: string): Rule[] {
	const out: Rule[] = [];
	const walk = (nodes: Node[]) => {
		for (const n of nodes) {
			const block = n.block as Node | null | undefined;
			if (n.type === 'Rule') {
				const prelude = n.prelude as Node;
				const decoration = (block!.children as Node[])
					.filter((d) => d.type === 'Declaration' && /^text-decoration(-line)?$/.test(String(d.property)))
					.at(-1);
				if (!decoration) continue;
				out.push({
					selectors: source.slice(prelude.start, prelude.end).split(',').map((s) => s.trim()),
					decoration: String(decoration.value),
				});
			} else if (n.type === 'Atrule' && n.name === 'media' && !/print/.test(String(n.prelude))) {
				walk(block!.children as Node[]);
			}
		}
	};
	if (css) walk(css.children as Node[]);
	return out;
}

function fits(compound: string, el: Element): boolean {
	const plain = compound.replace(/:global\(([^)]*)\)/g, '$1');
	if (/[:[]/.test(plain)) return false;
	const tag = plain.match(/^[a-z][\w-]*/i)?.[0];
	if (tag && tag !== el.name) return false;
	return [...plain.matchAll(/\.([\w-]+)/g)].every((m) => el.classes.has(m[1]));
}

// Every combinator is read as "somewhere inside", the looser reading.
function selects(selector: string, chain: Element[]): boolean {
	const compounds = selector.split(/\s*[>+~]\s*|\s+/).filter(Boolean);
	let at = chain.length - 1;
	if (!compounds.length || !fits(compounds.pop()!, chain[at])) return false;
	while (compounds.length) {
		at--;
		if (at < 0) return false;
		if (fits(compounds.at(-1)!, chain[at])) compounds.pop();
	}
	return true;
}

function bareLinks(source: string): string[] {
	const root = parse(source, { modern: true }) as unknown as { fragment: Node; css: Node | null };
	const rules = styleRules(root.css, source);
	const out: string[] = [];
	const check = (link: Node, chain: Element[]) => {
		const inProse = chain.some((e) => e.name === 'p' || e.classes.has('legal-page'));
		const button = [...chain.at(-1)!.classes].some((c) => /^btn(-|$)/.test(c));
		const own = rules
			.filter((r) => r.selectors.some((s) => selects(s, chain)))
			.at(-1)?.decoration;
		if (button || (own ? /underline/.test(own) : inProse)) return;
		out.push(`${source.slice(0, link.start).split('\n').length}: ${source.slice(link.start, link.end).replace(/\s+/g, ' ').slice(0, 90)}`);
	};
	const walk = (n: Node, chain: Element[]) => {
		const el = n.type === 'RegularElement' ? { name: String(n.name), classes: classesOf(n, source) } : null;
		const inside = el ? [...chain, el] : chain;
		for (const k of children(n)) walk(k, inside);
		if (n.type !== 'Fragment') return;
		const nodes = drawn(n.nodes as Node[]);
		nodes.forEach((c, i) => {
			if (c.type !== 'RegularElement' || c.name !== 'a') return;
			if (!endsInWords(nodes[i - 1], -1) && !endsInWords(nodes[i + 1], 0)) return;
			check(c, [...chain, { name: 'a', classes: classesOf(c, source) }]);
		});
	};
	walk(root.fragment, []);
	return out;
}

test('app.css underlines a link in a paragraph and on a legal page, as weakly as its reset', () => {
	const reset = APP_CSS.search(/^a \{[^}]*text-decoration:\s*none/m);
	const prose = APP_CSS.search(/^:where\(p, \.legal-page\) a \{[^}]*text-decoration:\s*underline/m);
	assert.ok(reset >= 0 && prose > reset, 'the prose rule is gone, or sits above the reset it answers');
});

test('no link inside a sentence is told apart by colour alone', () => {
	const files = readdirSync(SRC, { recursive: true, encoding: 'utf8' }).filter((f) => f.endsWith('.svelte'));
	assert.ok(files.length > 100);
	const hits = files.flatMap((f) => bareLinks(readFileSync(join(SRC, f), 'utf8')).map((h) => `${f}:${h}`));
	assert.deepEqual(hits, [], `underline these at rest (text-decoration: underline):\n${hits.join('\n')}`);
});

test('the help guides underline a link wherever their text is drawn', () => {
	const source = readFileSync(join(SRC, 'lib/components/help/HelpRichText.svelte'), 'utf8');
	const style = source.slice(source.indexOf('<style>'));
	assert.match(style, /(?:^|\s)a \{[^}]*text-decoration:\s*underline/);
});

test('the scan flags a link in a sentence and spares one that stands alone', () => {
	const style = (css: string) => `<style>${css}</style>`;
	for (const [flagged, source] of [
		[1, '<div>Read <a href="/x">this</a></div>'],
		[1, `<li>{m('a')}<a href="/x">this</a></li>`],
		[1, `<span>{#if ok}{m('a')}{:else}{m('b')}{/if} <a href="/x">this</a></span>`],
		[1, '<p class="q">Read <a href="/x">this</a></p>' + style('.q a { text-decoration: none; }')],
		[1, '<div class="q">Read <a href="/x">this</a></div>' + style('.q a { color: red; }')],
		[1, '<div class="q">Read <a href="/x">this</a></div>' + style('.q a:hover { text-decoration: underline; }')],
		[0, '<p>Read <a href="/x">this</a></p>'],
		[0, '<div class="legal-page"><ul><li>Read <a href="/x">this</a></li></ul></div>'],
		[0, '<div class="q">Read <a href="/x">this</a></div>' + style('.q a { text-decoration: underline; }')],
		[0, '<div><a href="/x">Name</a><span>{when}</span></div>'],
		[0, '<div>Read <a class="btn btn-sm" href="/x">this</a></div>'],
		[0, '<div><a href="/x">Plans</a> &middot; <a href="/y">Clubs</a></div>'],
	] as const) {
		assert.equal(bareLinks(source).length, flagged, source);
	}
});
