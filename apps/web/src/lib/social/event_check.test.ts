import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { EVENT_CHECK_MS, startEventCheck } from './event_check';
import { RACE_RESULTS_POLL_MS } from '../runs/race_poll';

const settle = () => new Promise((r) => setImmediate(r));

function page() {
	let now = 1_000_000;
	let next = 0;
	const timers = new Map<number, { at: number; fn: () => void }>();
	const shown = new Set<() => void>();
	const doc = {
		visibilityState: 'visible',
		addEventListener: (_: 'visibilitychange', fn: () => void) => shown.add(fn),
		removeEventListener: (_: 'visibilitychange', fn: () => void) => shown.delete(fn),
	};
	const held = { asks: 0, askedAt: 0, fails: false };
	const ask = async () => {
		held.asks++;
		held.askedAt = now;
		if (held.fails) throw new Error('offline');
	};
	const stop = startEventCheck(
		{ askedAt: () => held.askedAt, ask },
		{
			setTimeout: (fn, ms) => (timers.set(++next, { at: now + ms, fn }), next),
			clearTimeout: (h) => timers.delete(h as number),
			now: () => now,
			random: () => 0,
			doc,
		},
	);
	return {
		held,
		ask,
		stop,
		async pass(ms: number) {
			const until = now + ms;
			for (;;) {
				const due = [...timers].filter(([, t]) => t.at <= until).sort((a, b) => a[1].at - b[1].at)[0];
				if (!due) break;
				timers.delete(due[0]);
				now = due[1].at;
				due[1].fn();
				await settle();
			}
			now = until;
		},
		show(visible: boolean) {
			doc.visibilityState = visible ? 'visible' : 'hidden';
			for (const fn of [...shown]) fn();
			return settle();
		},
	};
}

test('a page nobody touches asks whether its event is there every two minutes', async () => {
	assert.equal(EVENT_CHECK_MS, RACE_RESULTS_POLL_MS);
	const p = page();
	await p.pass(EVENT_CHECK_MS - 1);
	assert.equal(p.held.asks, 0);
	await p.pass(1);
	assert.equal(p.held.asks, 1);
	await p.pass(EVENT_CHECK_MS * 3);
	assert.equal(p.held.asks, 4);
	p.stop();
	await p.pass(EVENT_CHECK_MS * 3);
	assert.equal(p.held.asks, 4);
});

test('an ask made by a read of the page counts, also on the way back to the tab', async () => {
	const p = page();
	await p.pass(EVENT_CHECK_MS / 2);
	await p.ask();
	await p.pass(EVENT_CHECK_MS / 2);
	assert.equal(p.held.asks, 1);
	await p.show(false);
	await p.pass(EVENT_CHECK_MS * 10);
	assert.equal(p.held.asks, 1, 'a hidden tab asks nothing');
	void p.ask();
	await p.show(true);
	assert.equal(p.held.asks, 2, "the page's own ask on the way back is the only one");
});

test('a check that fails is asked again, less often', async (t) => {
	t.mock.method(console, 'warn', () => {});
	const p = page();
	p.held.fails = true;
	await p.pass(EVENT_CHECK_MS * 3);
	assert.equal(p.held.asks, 2);
});

test('both event pages run the check while their event is there', () => {
	const club = readFileSync('src/routes/clubs/[slug]/events/[id]/+page.svelte', 'utf8');
	assert.match(club, /let eventCheckFor = \$derived\(racePolling && event \? event\.id : null\);/);
	assert.match(club, /if \(id\) return startEventCheck\(\{ askedAt: \(\) => eventAskedAt, ask: \(\) => stillThere\(id\) \}\);/);
	assert.match(club, /async function stillThere\(id: string\): Promise<boolean> \{\s*eventAskedAt = Date\.now\(\);/);
	const run = readFileSync('src/routes/events/[id]/GroupRunView.svelte', 'utf8');
	assert.match(run, /const stop = startEventCheck\(\{[\s\S]*?if \(!gone\) await askStillThere\(\);/);
	assert.match(run, /lifetime\.addEventListener\('abort', stop\);/);
});
