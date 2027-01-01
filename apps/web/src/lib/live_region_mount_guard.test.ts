// A live region only announces what changes while it is already mounted
// (decisions.md § 736). A region and its first message arriving in ONE DOM
// mutation is not a change made inside the region — it is the region's own
// arrival — and assistive technology announces nothing.
//
// § 736 fixed `ToastContainer` and `a11y_guards.test.ts` pins that one
// component. § 797 then shipped the identical shape on `/routes/new`'s
// "preference not applied" note and had to correct it before merge: the one
// message on that page whose entire job is disclosure was announced to
// nobody. Two instances of one class in five days is the argument for a scan
// rather than a third per-component guard.
//
// `role="status"` is the same thing under another name: an implicit polite
// live region, silent when it arrives with its text. § 3638 found two on one
// screen that this scan, reading `aria-live` only, had passed. It is scanned
// now, and every site fails: the 121 that predated the wider scan were moved
// into a wrapper mounted ahead of them (`.live-region` in `app.css`, which
// generates no box), so there is no list of owed files.
//
// `role="alert"` is NOT scanned, and that is a decision rather than a gap:
// it is the one live role whose insertion is itself the event. User agents
// raise an alert for a node that enters the tree carrying the role, which is
// the form the ARIA Authoring Practices alert pattern uses, so an alert
// mounted with its message is announced. § 736 kept the toast region off the
// role for a different reason (a permanent alert on every page).
//
// The rule is mechanical and narrow on purpose: an element carrying a live
// `aria-live` or `role="status"` must not be the FIRST element a conditional
// block opens. That
// is exactly the "region and text in one mutation" shape. A region mounted
// with the surrounding panel and later filled — `/routes/new`'s note inside
// the distance-target panel, nutrition's budget head inside its card — is a
// different thing and is correctly silent about the panel and loud about the
// text, so the scan leaves it alone.
//
// A `{#snippet}` or `{#each}` body mounts its first element the same way, so
// both count as branches unless the region opens on a condition of its own,
// which is one that arrives empty. And a region must not sit inside another region of
// the same file: each speaks the change, so it is heard twice.
//
// Two shapes hide from a scan of what a branch opens with, so each has its own
// below. A region whose text can never change says nothing wherever it is. And
// a component can bring a region of its own that its props fill: mounted by
// the condition those props come from, region and text arrive together again.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parse } from 'svelte/compiler';

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = join(HERE, '..');

function svelteFiles(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir)) {
		const full = join(dir, entry);
		if (statSync(full).isDirectory()) {
			if (entry === 'node_modules') continue;
			svelteFiles(full, out);
		} else if (entry.endsWith('.svelte')) {
			out.push(full);
		}
	}
	return out;
}

/// Blank every `<script>` / `<style>` block and every comment, preserving
/// line numbering so a report names the file's own line.
function markupOnly(raw: string): string {
	const lines = raw.split('\n');
	const kept: string[] = [];
	let skipping: 'script' | 'style' | 'comment' | null = null;
	for (const line of lines) {
		const lower = line.toLowerCase();
		if (skipping === 'script' || skipping === 'style') {
			if (lower.includes(`</${skipping}`)) skipping = null;
			kept.push('');
			continue;
		}
		if (skipping === 'comment') {
			if (line.includes('-->')) skipping = null;
			kept.push('');
			continue;
		}
		if (lower.includes('<script')) {
			if (!lower.includes('</script')) skipping = 'script';
			kept.push('');
			continue;
		}
		if (lower.includes('<style')) {
			if (!lower.includes('</style')) skipping = 'style';
			kept.push('');
			continue;
		}
		if (line.includes('<!--')) {
			if (!line.includes('-->')) skipping = 'comment';
			kept.push('');
			continue;
		}
		kept.push(line);
	}
	return kept.join('\n');
}

const OPENS_A_BRANCH = /^\{(#if|:else|#snippet|#each)\b/;
const LIVE_ATTR = /aria-live=(["'])(polite|assertive)\1|\brole=(["'])status\3/;

/// Every place a conditional block's FIRST element carries a live aria-live
/// or `role="status"`, as `path:line`.
export function regionsMountedByABranch(source: string): number[] {
	const lines = markupOnly(source).split('\n');
	const hits: number[] = [];
	for (let i = 0; i < lines.length; i++) {
		if (!OPENS_A_BRANCH.test(lines[i].trim())) continue;
		// `{#if a}<p>…</p>{/if}` on one line has closed its block: what
		// follows it is a sibling, not what the branch mounts. The region can
		// be on that line itself.
		const opened = (lines[i].match(/\{#(if|each|snippet)\b/g) ?? []).length;
		if (opened > 0 && opened === (lines[i].match(/\{\/(if|each|snippet)\}/g) ?? []).length) {
			const inline = lines[i].match(/\{(?:#if|:else)[^<]*\}\s*(<[^>]*>)/g) ?? [];
			if (inline.some((t) => LIVE_ATTR.test(t))) hits.push(i + 1);
			continue;
		}
		let j = i + 1;
		while (j < lines.length && lines[j].trim() === '') j++;
		if (j >= lines.length) continue;
		const first = lines[j].trim();
		// Only an element opening counts. Text, an interpolation or a nested
		// block start is not the shape (the region, if any, comes later and is
		// therefore not what the branch mounts).
		if (!first.startsWith('<') || first.startsWith('</')) continue;
		// The opening tag may span lines; read to its `>`.
		let tag = '';
		let k = j;
		while (k < lines.length && !tag.includes('>')) {
			tag += lines[k] + '\n';
			k++;
		}
		tag = tag.slice(0, tag.indexOf('>') + 1);
		if (!LIVE_ATTR.test(tag)) continue;
		// A snippet or a row can hold a standing region: one that opens with
		// its own condition arrives empty.
		if (/^\{#(snippet|each)\b/.test(lines[i].trim())) {
			while (k < lines.length && lines[k].trim() === '') k++;
			if (lines[k]?.trim().startsWith('{#if')) continue;
		}
		hits.push(j + 1);
	}
	return hits;
}

type Node = { type?: string; start?: number; attributes?: Node[]; name?: string; value?: unknown; data?: string };

function attrText(el: Node, name: string): string | null {
	const attr = el.attributes?.find((a) => a.type === 'Attribute' && a.name === name);
	if (!attr || !Array.isArray(attr.value)) return null;
	return (attr.value as Node[]).map((v) => (v.type === 'Text' ? v.data : '{}')).join('');
}

function announces(el: Node): boolean {
	const live = attrText(el, 'aria-live');
	if (live !== null) return live !== 'off';
	return ['status', 'alert', 'log'].includes(attrText(el, 'role') ?? '');
}

function children(node: unknown): Node[] {
	return ((node as { nodes?: Node[] } | null)?.nodes ?? []) as Node[];
}

/// Calls `see` with every node under `root` and the `{#if}` tests around it.
function walk(root: unknown, see: (node: Node, tests: readonly Node[]) => void, tests: readonly Node[] = []): void {
	if (!root || typeof root !== 'object') return;
	if (Array.isArray(root)) {
		for (const n of root) walk(n, see, tests);
		return;
	}
	const node = root as Node;
	if (typeof node.type === 'string') see(node, tests);
	for (const [key, value] of Object.entries(node)) {
		if (key === 'metadata') continue;
		const inner = node.type === 'IfBlock' && key === 'consequent' ? [...tests, (node as { test?: Node }).test ?? {}] : tests;
		walk(value, see, inner);
	}
}

/// Every polite region (`role="status"` or a live `aria-live`) whose whole
/// content is fixed: text, a message with no values, or a snippet of those. It
/// is there with its text or not at all, so there is never a change to say.
/// A skeleton's "Loading" line (a message key that says so) is let through: it
/// arrives with the page and is read as part of it (decisions § 3646).
export function regionsThatNeverChange(source: string): number[] {
	const { fragment } = parse(source, { modern: true });
	const snippets = new Map<string, Node[]>();
	walk(fragment, (node) => {
		const { expression, body } = node as { expression?: Node; body?: unknown };
		if (node.type === 'SnippetBlock' && expression?.name) snippets.set(expression.name, children(body));
	});
	const calls = (node: Node | undefined): { name: string; args: Node[] } | null => {
		const { callee, arguments: args } = (node ?? {}) as { callee?: Node; arguments?: Node[] };
		return node?.type === 'CallExpression' && callee?.name ? { name: callee.name, args: args ?? [] } : null;
	};
	const fixed = (node: Node): boolean => {
		const { expression, fragment: inner } = node as { expression?: Node; fragment?: unknown };
		if (node.type === 'Text' || node.type === 'Comment') return true;
		if (node.type === 'RegularElement') return children(inner).every(fixed);
		if (node.type === 'ExpressionTag') {
			const call = calls(expression);
			return !!call && ['m', 't'].includes(call.name) && call.args.length === 1 && call.args[0].type === 'Literal';
		}
		if (node.type === 'RenderTag') {
			const call = calls(expression);
			const body = call && call.args.length === 0 ? snippets.get(call.name) : undefined;
			return body !== undefined && body.every(fixed);
		}
		return false;
	};
	const hits: number[] = [];
	walk(fragment, (node) => {
		if (node.type !== 'RegularElement' || !isPolite(node)) return;
		const content = children((node as { fragment?: unknown }).fragment).filter(
			(n) => n.type !== 'Comment' && !(n.type === 'Text' && !n.data?.trim()),
		);
		// An empty one is filled from script.
		const only = calls((content[0] as { expression?: Node } | undefined)?.expression)?.args[0]?.value;
		if (content.length === 1 && typeof only === 'string' && /\.loading/.test(only)) return;
		if (content.length > 0 && content.every(fixed)) hits.push(source.slice(0, node.start).split('\n').length);
	});
	return hits;
}

function isPolite(el: Node): boolean {
	const live = attrText(el, 'aria-live');
	return live !== null ? live !== 'off' : attrText(el, 'role') === 'status';
}

/// `a.b.c` for a plain member chain, otherwise null.
function chain(node: unknown): string | null {
	const n = node as { type?: string; name?: string; object?: unknown; property?: { name?: string }; computed?: boolean };
	if (n?.type === 'Identifier') return n.name ?? null;
	if (n?.type !== 'MemberExpression' || n.computed) return null;
	const object = chain(n.object);
	return object && n.property?.name ? `${object}.${n.property.name}` : null;
}

function chainsIn(node: unknown): string[] {
	const out: string[] = [];
	const visit = (n: unknown) => {
		if (!n || typeof n !== 'object') return;
		if (Array.isArray(n)) return n.forEach(visit);
		const own = chain(n);
		if (own !== null) {
			out.push(own);
			return;
		}
		for (const [key, value] of Object.entries(n)) if (key !== 'metadata') visit(value);
	};
	visit(node);
	return out;
}

/// The props whose value a region of this component says: named inside the
/// region, or handed on to a component that says them. One the region shows
/// only on a condition of the component's own (an open tooltip) comes later
/// than the region and does not count. `carriers` holds the
/// components already known, by file name.
export function propsSaidByARegion(source: string, carriers: ReadonlyMap<string, ReadonlySet<string>>): Set<string> {
	const ast = parse(source, { modern: true });
	const props = new Set<string>();
	walk(ast.instance?.content, (node) => {
		const { id, init } = node as { id?: { properties?: { value?: Node & { left?: Node } }[] }; init?: { callee?: Node } };
		if (node.type !== 'VariableDeclarator' || init?.callee?.name !== '$props') return;
		for (const { value } of id?.properties ?? []) {
			const name = value?.name ?? value?.left?.name;
			if (name) props.add(name);
		}
	});
	const said = new Set<string>();
	const say = (node: unknown) => {
		for (const c of chainsIn(node)) if (props.has(c.split('.')[0])) said.add(c.split('.')[0]);
	};
	walk(ast.fragment, (node) => {
		if (node.type === 'RegularElement' && isPolite(node)) {
			walk((node as { fragment?: unknown }).fragment, (inner, tests) => {
				const own = tests.some((t) => !chainsIn(t).some((c) => props.has(c.split('.')[0])));
				const { expression, test: condition } = inner as { expression?: Node; test?: Node };
				if (!own && inner.type?.match(/(Tag|Block)$/)) say([expression, condition]);
			});
		}
		const held = node.type === 'Component' ? carriers.get(node.name ?? '') : undefined;
		for (const attr of node.attributes ?? []) if (held?.has(attr.name ?? '')) say(attr.value);
	});
	return said;
}

/// Every use of a component from `carriers` inside an `{#if x}` that hands it
/// `x`, or part of `x`, for its region to say.
export function componentRegionsMountedWithTheirText(
	source: string,
	carriers: ReadonlyMap<string, ReadonlySet<string>>,
): number[] {
	const hits: number[] = [];
	walk(parse(source, { modern: true }).fragment, (node, tests) => {
		const held = node.type === 'Component' ? carriers.get(node.name ?? '') : undefined;
		if (!held) return;
		const given = (node.attributes ?? []).filter((a) => held.has(a.name ?? '')).flatMap((a) => chainsIn(a.value));
		const conditions = tests.flatMap(chainsIn);
		if (given.some((g) => conditions.some((c) => g === c || g.startsWith(`${c}.`)))) {
			hits.push(source.slice(0, node.start).split('\n').length);
		}
	});
	return hits;
}

/// The components whose region says a prop, found until a pass adds none: one
/// that hands its prop to another counts too.
function regionCarriers(files: readonly string[]): Map<string, Set<string>> {
	const carriers = new Map<string, Set<string>>();
	const sources = files.map((f) => [f.slice(f.lastIndexOf('/') + 1, -'.svelte'.length), readFileSync(f, 'utf-8')]);
	for (let found = -1; found !== carriers.size; ) {
		found = carriers.size;
		for (const [name, source] of sources) {
			if (name.startsWith('+') || carriers.has(name)) continue;
			if (!LIVE_ATTR.test(source) && ![...carriers.keys()].some((c) => source.includes(`<${c}`))) continue;
			const said = propsSaidByARegion(source, carriers);
			if (said.size > 0) carriers.set(name, said);
		}
	}
	return carriers;
}

test('no live region holds only text that can never change', () => {
	const offenders: string[] = [];
	for (const file of svelteFiles(SRC)) {
		const source = readFileSync(file, 'utf-8');
		if (!LIVE_ATTR.test(source)) continue;
		const name = relative(SRC, file).split('\\').join('/');
		offenders.push(...regionsThatNeverChange(source).map((line) => `${name}:${line}`));
	}
	assert.deepEqual(
		offenders,
		[],
		'These regions arrive with their text and never change it, so nothing is announced (decisions.md § 736). ' +
			'Mount the region first and put the condition inside it, or drop the role if the text is page content:\n  ' +
			offenders.join('\n  '),
	);
});

test("no component's own live region is mounted by the condition that fills it", () => {
	const files = svelteFiles(SRC);
	const carriers = regionCarriers(files);
	const offenders: string[] = [];
	for (const file of files) {
		const source = readFileSync(file, 'utf-8');
		const name = relative(SRC, file).split('\\').join('/');
		offenders.push(...componentRegionsMountedWithTheirText(source, carriers).map((line) => `${name}:${line}`));
	}
	assert.deepEqual(
		offenders,
		[],
		'The component holds the live region and its props are the text, so both arrive together and nothing is ' +
			'announced (decisions.md § 736). Mount the component unconditionally, or let the caller hold the region:\n  ' +
			offenders.join('\n  '),
	);
});

test('the fixed-text scan sees a region that cannot change and spares one that can', () => {
	const snippet = `
{#snippet registered()}
	<div><span aria-hidden="true">tick</span>{m('event.registered')}</div>
{/snippet}
{#if paid}
	<div>
		<p>{price}</p>
		<div class="live-region" role="status">{@render registered()}</div>
	</div>
{/if}`;
	assert.deepEqual(regionsThatNeverChange(snippet), [8]);
	assert.deepEqual(regionsThatNeverChange(`{#if a}<b>x</b><p aria-live="polite">Saved</p>{/if}`), [1]);
	for (const spared of [
		`<p role="status">{#if saved}Saved{/if}</p>`,
		`<p role="status">{note}</p>`,
		`<p role="status">{m('list.count', { n })}</p>`,
		`<p role="status">{saved ? m('a') : ''}</p>`,
		`<p role="status"></p>`,
		`<p role="status">{@render given()}</p>`,
		`<p role="alert">{m('failed')}</p>`,
		`{#if loading}<p role="status">{m('runs.loadingRuns')}</p>{/if}`,
	]) {
		assert.deepEqual(regionsThatNeverChange(spared), [], spared);
	}
});

test('the component scan follows a prop to the region that says it', () => {
	const note = `<script lang="ts">let { count }: { count: number } = $props();</script>
<div role="status">{#if count > 0}<p>{count}</p>{/if}</div>`;
	const carriers = new Map([['Note', propsSaidByARegion(note, new Map())]]);
	assert.deepEqual([...(carriers.get('Note') ?? [])], ['count']);
	const card = `<script lang="ts">const { result, ondismiss }: Props = $props();</script>
<section><Note count={result.trashed} /></section>`;
	carriers.set('Card', propsSaidByARegion(card, carriers));
	assert.deepEqual([...(carriers.get('Card') ?? [])], ['result']);
	const plain = `<script lang="ts">let { count = 0 } = $props();</script><p>{count}</p>`;
	assert.equal(propsSaidByARegion(plain, carriers).size, 0);

	const tip = `<script lang="ts">let { metric } = $props(); let open = $state(false);</script>
<span role="status">{#if open}{metric}{/if}</span>`;
	assert.equal(propsSaidByARegion(tip, carriers).size, 0);

	const at = (source: string) => componentRegionsMountedWithTheirText(source, carriers);
	assert.deepEqual(at(`{#if done}\n<p>{done.text}</p>\n<Note count={done.trashed} />\n{/if}`), [3]);
	assert.deepEqual(at(`{#if job.result}<Card result={job.result} />{/if}`), [1]);
	assert.deepEqual(at(`{#if trashed > 0}<Note count={trashed} />{/if}`), [1]);
	assert.deepEqual(at(`<Note count={trashed} />`), []);
	assert.deepEqual(at(`{#if open}<Note count={trashed} />{/if}`), []);
	assert.deepEqual(at(`{#if done}<Other count={done.trashed} />{/if}`), []);
});

/// Every live element inside another live element of the same file, as line
/// numbers of the inner one. What a child component holds is not seen.
export function regionsInsideRegions(source: string): number[] {
	const hits: number[] = [];
	const visit = (node: unknown, inside: boolean) => {
		if (!node || typeof node !== 'object') return;
		if (Array.isArray(node)) {
			for (const n of node) visit(n, inside);
			return;
		}
		const el = node as Node;
		let within = inside;
		if (el.type === 'RegularElement' && announces(el)) {
			if (inside) hits.push(source.slice(0, el.start).split('\n').length);
			within = true;
		}
		for (const [key, value] of Object.entries(node)) {
			if (key !== 'attributes' && key !== 'metadata') visit(value, within);
		}
	};
	visit(parse(source, { modern: true }).fragment, false);
	return hits;
}

test('no live region sits inside another one', () => {
	const offenders: string[] = [];
	for (const file of svelteFiles(SRC)) {
		const source = readFileSync(file, 'utf-8');
		if ((source.match(/aria-live=|\brole=(["'])(status|alert|log)\1/g) ?? []).length < 2) continue;
		const name = relative(SRC, file).split('\\').join('/');
		offenders.push(...regionsInsideRegions(source).map((line) => `${name}:${line}`));
	}
	assert.deepEqual(
		offenders,
		[],
		'Both regions speak the change, so it is heard twice. Keep the outer one, ' +
			'or move the inner one out of it:\n  ' +
			offenders.join('\n  '),
	);
});

test('the nesting scan sees a region in a region and spares a silent parent', () => {
	const nested = `
<main aria-live="polite">
	{#if error}
		<p role="alert">{error}</p>
	{/if}
</main>`;
	assert.deepEqual(regionsInsideRegions(nested), [4]);
	const deep = `<div role="status">{#each rows as r (r)}<p><span role="status">{r}</span></p>{/each}</div>`;
	assert.equal(regionsInsideRegions(deep).length, 1);
	const silentLog = `<div role="log" aria-live="off"><p role="status">{said}</p></div>`;
	assert.deepEqual(regionsInsideRegions(silentLog), []);
	const beside = `<div role="status">{note}</div>{#if error}<p role="alert">{error}</p>{/if}`;
	assert.deepEqual(regionsInsideRegions(beside), []);
});

test('the scan reaches the tree and still finds live regions in it', () => {
	// The fixtures below prove the matcher; nothing proved the WALK. A
	// walk that reaches no file, or an `aria-live` filter that stops
	// matching the app's own markup, reports the same empty offender list
	// a clean tree reports (§ 762).
	const files = svelteFiles(SRC);
	assert.ok(files.length > 100, `the walk reached only ${files.length} .svelte files`);
	const withRegions = files.filter((f) => LIVE_ATTR.test(readFileSync(f, 'utf-8')));
	assert.ok(
		withRegions.length >= 10,
		`only ${withRegions.length} components carry a live region — the filter has ` +
			'drifted from the markup it is meant to read, so every file is now skipped',
	);
});

test('no live region is mounted by the same conditional that supplies its text', () => {
	const offenders: string[] = [];
	for (const file of svelteFiles(SRC)) {
		const source = readFileSync(file, 'utf-8');
		if (!LIVE_ATTR.test(source)) continue;
		const name = relative(SRC, file).split('\\').join('/');
		offenders.push(...regionsMountedByABranch(source).map((line) => `${name}:${line}`));
	}
	assert.deepEqual(
		offenders,
		[],
		'These live regions (aria-live or role="status") enter the accessibility tree together with their ' +
			'first message, so nothing is announced (decisions.md § 736). Mount the ' +
			'region unconditionally and let only its contents change:\n  ' +
			offenders.join('\n  '),
	);
});

test('the scan sees the shape it bans and spares the ones it must not', () => {
	// § 738: a scan is the only instrument that can see this class, so probe
	// it in both directions rather than trusting it by reading.
	const caught = `
<main>
	{#if info}
		<div class="info" role="status" aria-live="polite">{info}</div>
	{/if}
</main>`;
	assert.equal(regionsMountedByABranch(caught).length, 1);

	const caughtStatusRole = `
{#if failed}
	<p class="warn" role="status">{reason}</p>
{/if}`;
	assert.equal(regionsMountedByABranch(caughtStatusRole).length, 1);

	// An alert is announced by its own arrival; see the header.
	const sparedAlert = `
{#if error}
	<p class="error" role="alert">{error}</p>
{/if}`;
	assert.equal(regionsMountedByABranch(sparedAlert).length, 0);

	// A status region mounted first and filled later is the remedy.
	const sparedStatus = `
<span role="status">{#if failed}{reason}{/if}</span>`;
	assert.equal(regionsMountedByABranch(sparedStatus).length, 0);

	const caughtMultiline = `
{#if isOffline}
	<div
		class="banner"
		aria-live="polite"
	>text</div>
{/if}`;
	assert.equal(regionsMountedByABranch(caughtMultiline).length, 1);

	const caughtElseBranch = `
{#if a}
	<p>plain</p>
{:else if b}
	<p aria-live="assertive">boom</p>
{/if}`;
	assert.equal(regionsMountedByABranch(caughtElseBranch).length, 1);

	// Permanently mounted, contents conditional — the § 736 remedy.
	const spared = `
<div class="stack" aria-live="polite">
	{#if toast}
		<span>{toast.text}</span>
	{/if}
</div>`;
	assert.equal(regionsMountedByABranch(spared).length, 0);

	// Mounted with a surrounding panel it is not the announcement for.
	const sparedPanel = `
{#if showPanel}
	<div class="panel">
		<button>Generate</button>
		<p aria-live="polite">{note}</p>
	</div>
{/if}`;
	assert.equal(regionsMountedByABranch(sparedPanel).length, 0);

	// A block opened and closed on one line mounts nothing on the next.
	const sparedAfterInlineBlock = `
{#if description}<p class="description">{description}</p>{/if}
<div class="live-region" role="status">
	{#if failed}<p>{reason}</p>{/if}
</div>`;
	assert.equal(regionsMountedByABranch(sparedAfterInlineBlock).length, 0);

	// …unless the region is what that one line mounts.
	const caughtInline = `
{#if findError}<span class="field-error" role="status">{findError}</span>{/if}`;
	assert.equal(regionsMountedByABranch(caughtInline).length, 1);

	// A snippet's or a row's first element arrives with its text too.
	const caughtSnippet = `
{#snippet nearError()}
	<p class="near-error" role="status">{geoError}</p>
{/snippet}
{#each warnings as w (w)}
	<p class="warn" role="status">{w}</p>
{/each}`;
	assert.equal(regionsMountedByABranch(caughtSnippet).length, 2);

	const sparedSnippet = `
{#snippet searchResults()}
	<div aria-live="polite">
		{#if searching}<p>{note}</p>{/if}
	</div>
{/snippet}`;
	assert.equal(regionsMountedByABranch(sparedSnippet).length, 0);

	// The wrapper itself, mounted by a branch, is the banned shape again.
	const caughtWrapper = `
{#if open}
	<div class="live-region" role="status">
		{#if failed}<p>{reason}</p>{/if}
	</div>
{/if}`;
	assert.equal(regionsMountedByABranch(caughtWrapper).length, 1);

	// `aria-live="off"` is not a live region and must never be reported.
	const sparedOff = `
{#if open}
	<div aria-live="off">{log}</div>
{/if}`;
	assert.equal(regionsMountedByABranch(sparedOff).length, 0);

	// Prose in a comment must not be read as markup.
	const sparedComment = `
<!--
	{#if info}
		<div aria-live="polite">{info}</div>
	{/if}
-->
<div aria-live="polite">{info}</div>`;
	assert.equal(regionsMountedByABranch(sparedComment).length, 0);
});

// Two pages that set the text in the same step that mounts the region, where
// no scan of the markup can see it: the timing is in the script.
function between(path: string, from: string, to: string): string {
	const source = readFileSync(join(SRC, path), 'utf-8');
	const at = source.indexOf(from);
	assert.notEqual(at, -1, `${from} is gone from ${path}`);
	return source.slice(at, source.indexOf(to, at));
}

test('a return from checkout never puts the event page back to its skeleton', () => {
	const poll = between('routes/clubs/[slug]/events/[id]/+page.svelte', 'async function pollForPaidOrder(', '\n\t}\n');
	const reloads = poll.match(/\bload\([^)]*\)/g) ?? [];
	assert.ok(reloads.length > 0);
	assert.deepEqual([...new Set(reloads)], ['load({ inPlace: true })']);
});

test('a first Strava import is told only once the cards are on the page', () => {
	const mount = between('routes/settings/integrations/+page.svelte', 'onMount(async', '\n\t});\n');
	assert.match(mount, /tellFirstImport = \(\) => \{[^}]*\{[^}]*\}[^}]*stravaJustConnected = true;\s*\}/);
	assert.match(mount, /pageLoading = false;[\s\S]*await tick\(\);\s*tellFirstImport\(\);\s*$/);
});

/// Uses of a component that leaves its announcement to the caller, outside
/// every polite region of the file.
function unannouncedUses(source: string, names: readonly string[]): number[] {
	const used: Node[] = [];
	const announced = new Set<Node>();
	walk(parse(source, { modern: true }).fragment, (node) => {
		if (node.type === 'Component' && names.includes(node.name ?? '')) used.push(node);
		if (node.type === 'RegularElement' && isPolite(node)) {
			walk((node as { fragment?: unknown }).fragment, (inner) => announced.add(inner));
		}
	});
	return used.filter((n) => !announced.has(n)).map((n) => source.slice(0, n.start).split('\n').length);
}

test('a note that leaves its announcement to the caller is mounted in a region', () => {
	const notes = ['RunsInTrashNote', 'HealthConsentNotice'];
	assert.equal(unannouncedUses('<RunsInTrashNote /><p role="status"><RunsInTrashNote /></p>', notes).length, 1);
	const offenders: string[] = [];
	let uses = 0;
	for (const file of svelteFiles(SRC)) {
		const source = readFileSync(file, 'utf-8');
		if (!notes.some((n) => source.includes(`<${n}`))) continue;
		uses++;
		// Its card arrives whole; the page says both notes, checked below.
		if (file.endsWith('/StravaImportResult.svelte')) continue;
		offenders.push(...unannouncedUses(source, notes).map((line) => `${relative(SRC, file)}:${line}`));
	}
	assert.ok(uses >= 5, `only ${uses} files mount one`);
	assert.deepEqual(offenders, []);

	const said = between('routes/settings/integrations/+page.svelte', '<div class="visually-hidden" role="status">', '</div>');
	assert.match(said, /'recentlyDeleted\.runsNotAdded', \{ count: stravaImport\.result\.trashed \}/);
	assert.match(said, /'healthConsent\.importHeartRateDropped', \{ count: stravaImport\.result\.droppedHeartRate \}/);
});
