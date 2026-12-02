// Source-level guard: an async `onMount` that opens a realtime channel or
// starts a poll after an `await` must first check that the component is still
// alive (decisions § 2722).
//
// The component can be destroyed while the mount awaits: the reader navigates
// away before the first load finishes, or, under the dev server, the root
// layout's hydration hand-off (§ 2710) remounts the page inside the app shell.
// `onDestroy` then runs before the channel exists, finds nothing to remove,
// and the channel or interval the mount starts a moment later outlives the
// component. On /clubs/[slug] that left the dead copy holding the club's
// topic, so the live copy's `.on()` threw and it fell back to polling.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';

import { stripSvelteComments } from './core/strip_comments.ts';

const SRC = resolve('src');

const SIDE_EFFECT =
	/\.channel\(|\bsubscribe\w*\(|setInterval\(|\bstart\w*(?:Poll|Heartbeat)\w*\(|\bpollFor\w*\(/;

function svelteFiles(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir)) {
		const path = join(dir, entry);
		if (statSync(path).isDirectory()) svelteFiles(path, out);
		else if (path.endsWith('.svelte')) out.push(path);
	}
	return out;
}

/** The body of every `onMount(async () => { ... })` in `source`. */
function asyncMountBodies(source: string): string[] {
	const bodies: string[] = [];
	let from = 0;
	for (;;) {
		const at = source.indexOf('onMount(async', from);
		if (at === -1) return bodies;
		const open = source.indexOf('{', at);
		let depth = 0;
		let end = open;
		for (; end < source.length; end++) {
			if (source[end] === '{') depth++;
			else if (source[end] === '}' && --depth === 0) break;
		}
		bodies.push(source.slice(open + 1, end));
		from = end;
	}
}

/**
 * The first side effect that follows an `await` in `body` with no
 * `.aborted` check between that `await` and it, or null.
 */
function unguardedSideEffect(body: string): string | null {
	let lastAwait = -1;
	for (const line of body.split('\n')) {
		if (/\bawait\b/.test(line)) lastAwait = 0;
		if (lastAwait !== -1 && /\.aborted\b/.test(line)) lastAwait = -1;
		const hit = SIDE_EFFECT.exec(line);
		if (hit && lastAwait !== -1) return line.trim();
	}
	return null;
}

test('unguardedSideEffect: flags a channel opened after an unchecked await', () => {
	assert.equal(
		unguardedSideEffect('\n\t\tawait load();\n\t\tsubscribeRealtime();\n'),
		'subscribeRealtime();',
	);
	assert.equal(
		unguardedSideEffect('\n\t\tawait load();\n\t\tpoll = setInterval(tick, 1000);\n'),
		'poll = setInterval(tick, 1000);',
	);
});

test('unguardedSideEffect: accepts a lifetime check after the last await', () => {
	assert.equal(
		unguardedSideEffect('\n\t\tawait load();\n\t\tif (lifetime.aborted) return;\n\t\tsubscribe();\n'),
		null,
	);
	assert.equal(unguardedSideEffect('\n\t\tsubscribe();\n\t\tawait load();\n'), null);
});

test('unguardedSideEffect: a later await needs its own check', () => {
	assert.equal(
		unguardedSideEffect(
			'\n\t\tawait a();\n\t\tif (lifetime.aborted) return;\n\t\tawait b();\n\t\tstartPostsColdStartPoll();\n',
		),
		'startPostsColdStartPoll();',
	);
});

test('every async onMount checks it is still alive before opening a channel or a poll', () => {
	const offenders: string[] = [];
	for (const file of svelteFiles(SRC)) {
		const source = stripSvelteComments(readFileSync(file, 'utf-8'));
		for (const body of asyncMountBodies(source)) {
			const hit = unguardedSideEffect(body);
			if (hit) offenders.push(`${relative(SRC, file)}: ${hit}`);
		}
	}
	assert.deepEqual(
		offenders,
		[],
		'check componentLifetime().aborted (#lib/core/component_lifetime.ts) after the last await and before each of these',
	);
});

test('the guard still sees the pages it was written for', () => {
	const pages = [
		'routes/clubs/[slug]/+page.svelte',
		'routes/clubs/[slug]/events/[id]/+page.svelte',
		'routes/live/event/[id]/[instance]/+page.svelte',
		'lib/components/CoachChat.svelte',
	];
	for (const page of pages) {
		const source = stripSvelteComments(readFileSync(join(SRC, page), 'utf-8'));
		const bodies = asyncMountBodies(source);
		assert.ok(
			bodies.some((b) => SIDE_EFFECT.test(b) && /\.aborted\b/.test(b)),
			`${page}: expected an async onMount that checks its lifetime before a side effect`,
		);
	}
});
