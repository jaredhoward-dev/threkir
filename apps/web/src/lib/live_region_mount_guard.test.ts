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
