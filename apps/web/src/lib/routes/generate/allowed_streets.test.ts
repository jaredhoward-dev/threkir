import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
	fetchGraphCycle,
	MAX_ALLOWED_STREET_CHARS,
	normalizeAllowedStreets,
	parseAllowedStreets,
} from './graph_cycle';
import type { Fetcher } from './graphhopper';
import { handleGenerate, parseGenerateRequest, type GenerateConfig } from './handler';
import { crossingLetter, outcomeOfShorterLoop, parseStrictOutcome, STRICT_UNAVAILABLE } from './strict_outcome';

const GC = 'http://gc.local';
const AUTH = 'Bearer test-token';
const CFG: GenerateConfig = {
	graphCycleUrl: GC,
	graphhopperUrl: undefined,
	publicSupabaseUrl: 'http://127.0.0.1:24321',
	publicSupabaseAnonKey: 'anon',
	bypassPaywallEnabled: false,
};
const asPro = async () => 'pro' as const;
const START = { lat: 0, lng: 0 };
const TARGET = 5000;
const LOOP: [number, number][] = [
	[0, 0],
	[0.01, 0],
	[0.01, 0.01],
	[0, 0.01],
	[0, 0],
];

function json(body: unknown, status = 200): Response {
	return new Response(JSON.stringify(body), {
		status,
		headers: { 'content-type': 'application/json' },
	});
}

function strictServed(extra: Record<string, unknown> = {}) {
	return {
		found: true,
		coordinates: LOOP,
		distanceM: TARGET,
		preferenceApplied: 'quiet_strict',
		preferenceShare: 1,
		crossings: [],
		runOnceShare: 1,
		turnArounds: 0,
		...extra,
	};
}

/// Records each sidecar request body and answers from `answer`.
function recording(answer: (body: Record<string, unknown>, n: number) => Response) {
	const bodies: Record<string, unknown>[] = [];
	const fetcher: Fetcher = async (_url, init) => {
		const body = JSON.parse(String(init?.body)) as Record<string, unknown>;
		bodies.push(body);
		return answer(body, bodies.length);
	};
	return { bodies, fetcher };
}

const ask = (extra: Record<string, unknown>) => ({ start: START, targetDistanceM: TARGET, ...extra });

test('normalizeAllowedStreets trims names and holds the bounds the sidecar holds', () => {
	assert.deepEqual(normalizeAllowedStreets(['  Main Street ', 'Oak Ave']), ['Main Street', 'Oak Ave']);
	assert.deepEqual(normalizeAllowedStreets([]), []);
	assert.deepEqual(normalizeAllowedStreets(['a'.repeat(MAX_ALLOWED_STREET_CHARS)])?.length, 1);
	assert.equal(normalizeAllowedStreets(['a'.repeat(MAX_ALLOWED_STREET_CHARS + 1)]), null);
	assert.equal(normalizeAllowedStreets(['a', 'b', 'c', 'd']), null);
	assert.equal(normalizeAllowedStreets(['   ']), null);
	assert.equal(normalizeAllowedStreets(['a', 7]), null);
	assert.equal(normalizeAllowedStreets('Main Street'), null);
	assert.equal(normalizeAllowedStreets(undefined), null);
});

test('parseGenerateRequest keeps a valid list, drops an empty one and refuses a malformed one', () => {
	assert.deepEqual(
		parseGenerateRequest(ask({ preference: 'quiet_strict', allowedStreets: [' Main Street '] }))
			?.allowedStreets,
		['Main Street'],
	);
	const empty = parseGenerateRequest(ask({ preference: 'quiet_strict', allowedStreets: [] }));
	assert.ok(empty);
	assert.equal('allowedStreets' in empty, false);
	assert.equal(parseGenerateRequest(ask({ allowedStreets: ['a', 'b', 'c', 'd'] })), null);
	assert.equal(parseGenerateRequest(ask({ allowedStreets: [''] })), null);
	assert.equal(parseGenerateRequest(ask({ allowedStreets: 'Main Street' })), null);
});

test('handleGenerate answers 400 to a list past the bounds', async () => {
	const { bodies, fetcher } = recording(() => json(strictServed()));
	const res = await handleGenerate(
		AUTH,
		ask({ preference: 'quiet_strict', allowedStreets: ['a', 'b', 'c', 'd'] }),
		CFG,
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 400);
	assert.equal(bodies.length, 0);
});

test('fetchGraphCycle sends allowedStreets only with quiet_strict and only when one is named', async () => {
	const { bodies, fetcher } = recording(() => json(strictServed()));
	const base = { baseUrl: GC, start: START, targetDistanceM: TARGET };
	await fetchGraphCycle({ ...base, preference: 'quiet_strict', allowedStreets: ['Main Street'] }, fetcher);
	await fetchGraphCycle({ ...base, preference: 'quiet_strict', allowedStreets: [] }, fetcher);
	await fetchGraphCycle({ ...base, preference: 'quiet_strict' }, fetcher);
	await fetchGraphCycle({ ...base, preference: 'quiet', allowedStreets: ['Main Street'] }, fetcher);
	await fetchGraphCycle({ ...base, allowedStreets: ['Main Street'] }, fetcher);
	assert.deepEqual(bodies[0].allowedStreets, ['Main Street']);
	for (const body of bodies.slice(1)) assert.equal('allowedStreets' in body, false);
});

test('handleGenerate passes the list through and reports which streets were used and not found', async () => {
	const { bodies, fetcher } = recording(() =>
		json(strictServed({ allowedStreetsUsed: ['Main Street'], allowedStreetsNotFound: ['Nowhere Lane'] })),
	);
	const res = await handleGenerate(
		AUTH,
		ask({ preference: 'quiet_strict', allowedStreets: ['Main Street', 'Nowhere Lane'] }),
		CFG,
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	assert.deepEqual(bodies[0].allowedStreets, ['Main Street', 'Nowhere Lane']);
	assert.ok(res.status === 200);
	assert.equal(res.body.preferenceApplied, 'quiet_strict');
	assert.deepEqual(res.body.allowedStreetsUsed, ['Main Street']);
	assert.deepEqual(res.body.allowedStreetsNotFound, ['Nowhere Lane']);
});

test('handleGenerate does not carry the list, or a report on it, for another preference', async () => {
	const { bodies, fetcher } = recording(() =>
		json({
			found: true,
			coordinates: LOOP,
			distanceM: TARGET,
			preferenceApplied: 'quiet',
			allowedStreetsUsed: ['Main Street'],
		}),
	);
	const res = await handleGenerate(
		AUTH,
		ask({ preference: 'quiet', allowedStreets: ['Main Street'] }),
		CFG,
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	assert.equal('allowedStreets' in bodies[0], false);
	assert.equal('allowedStreetsUsed' in res.body, false);
});

test('a sidecar that refuses the newer field is asked again for the strict loop without it', async () => {
	const { bodies, fetcher } = recording((body) =>
		'allowedStreets' in body ? json({ error: 'unknown field' }, 400) : json(strictServed()),
	);
	const res = await handleGenerate(
		AUTH,
		ask({ preference: 'quiet_strict', allowedStreets: ['Main Street'] }),
		CFG,
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	assert.equal(bodies.length, 2);
	assert.equal(bodies[1].preference, 'quiet_strict');
	assert.equal('allowedStreets' in bodies[1], false);
	assert.ok(res.status === 200);
	assert.equal(res.body.preferenceApplied, 'quiet_strict');
	// Nothing was reported, so the page can say the streets were not considered.
	assert.equal('allowedStreetsUsed' in res.body, false);
	assert.equal('allowedStreetsNotFound' in res.body, false);
});

test('a sidecar that refuses the strict ask too still serves a route, and says strict was not served', async () => {
	const { bodies, fetcher } = recording((body) =>
		'preference' in body
			? json({ error: 'unknown preference' }, 400)
			: json({ found: true, coordinates: LOOP, distanceM: TARGET }),
	);
	const res = await handleGenerate(
		AUTH,
		ask({ preference: 'quiet_strict', allowedStreets: ['Main Street'] }),
		CFG,
		{ fetcher, proChecker: asPro },
	);
	assert.equal(bodies.length, 3);
	assert.ok(res.status === 200);
	assert.equal(res.body.preferenceApplied, undefined);
	assert.equal(res.body.strictFallbackReason, 'unavailable');
});

test('an unserved strict ask still reports the streets that were not found', async () => {
	const { fetcher } = recording(() =>
		json({
			found: false,
			largestClean: null,
			strictFallbackReason: 'distance',
			quietNetworkM: 1200,
			allowedStreetsNotFound: ['Nowhere Lane'],
			allowedStreetsUsed: ['Main Street'],
		}),
	);
	const res = await handleGenerate(
		AUTH,
		ask({ preference: 'quiet_strict', allowedStreets: ['Nowhere Lane'] }),
		CFG,
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 422);
	assert.deepEqual(res.body, {
		error: 'no usable route',
		strictFallbackReason: 'distance',
		quietNetworkM: 1200,
		allowedStreetsNotFound: ['Nowhere Lane'],
	});
});

test('parseAllowedStreets drops a list it cannot read whole', () => {
	assert.deepEqual(parseAllowedStreets({ allowedStreetsUsed: ['Main Street'], allowedStreetsNotFound: [] }), {
		allowedStreetsUsed: ['Main Street'],
		allowedStreetsNotFound: [],
	});
	assert.deepEqual(parseAllowedStreets({ allowedStreetsUsed: ['Main Street', 4] }), {});
	assert.deepEqual(parseAllowedStreets({ allowedStreetsNotFound: ['a', 'b', 'c', 'd'] }), {});
	assert.deepEqual(parseAllowedStreets(null), {});
});

test('parseStrictOutcome reads a served strict loop: crossings, padding and the allowed streets', () => {
	const crossings = [
		{ point: [0.01, 0], roadName: 'High Street', roadClass: 'secondary', control: 'signal' },
		{ point: [0, 0.01], control: 'none_mapped' },
	];
	const out = parseStrictOutcome(
		{
			coordinates: LOOP,
			distanceM: TARGET,
			preferenceApplied: 'quiet_strict',
			crossings,
			runOnceShare: 0.8,
			turnArounds: 1,
			padding: { spurs: 1, runTwiceM: 500 },
			allowedStreetsUsed: ['Main Street'],
			allowedStreetsNotFound: [],
		},
		{ targetDistanceM: TARGET, allowedStreets: ['Main Street'] },
	);
	assert.deepEqual(out, {
		served: true,
		padded: true,
		deadEnds: 1,
		runTwiceM: (TARGET * (1 - 0.8)) / 2,
		allowedStreetsUnreported: false,
		allowedStreetsNotNeeded: false,
		crossings: [
			{ point: [0.01, 0], roadName: 'High Street', roadClass: 'secondary', control: 'signal' },
			{ point: [0, 0.01], control: 'none_mapped' },
		],
		allowedStreetsUsed: ['Main Street'],
	});
});

test('parseStrictOutcome keeps "no crossings" apart from "crossings not known"', () => {
	const served = { coordinates: LOOP, distanceM: TARGET, preferenceApplied: 'quiet_strict' };
	const none = parseStrictOutcome({ ...served, crossings: [] }, { targetDistanceM: TARGET });
	const unknown = parseStrictOutcome(served, { targetDistanceM: TARGET });
	assert.ok(none.served && unknown.served);
	assert.deepEqual(none.crossings, []);
	assert.equal(unknown.crossings, undefined);
	assert.equal(none.padded, false);
});

test('a loop the handler says is padded by an unreadable amount still reads as padded', () => {
	const ask = { targetDistanceM: TARGET };
	const served = parseStrictOutcome(
		{ coordinates: LOOP, distanceM: TARGET, preferenceApplied: 'quiet_strict', crossings: [], padding: null },
		ask,
	);
	assert.ok(served.served);
	assert.equal(served.padded, true);

	const offered = parseStrictOutcome(
		{
			strictFallbackReason: 'distance',
			largestQuietLoop: { coordinates: LOOP, distanceM: 3200, shortfallM: 1800, crossings: [], padding: null },
		},
		ask,
	);
	const taken = outcomeOfShorterLoop(offered);
	assert.ok(taken?.served);
	assert.equal(taken.padded, true);
});

test('parseStrictOutcome says how many dead ends a loop runs and how much street it repeats', () => {
	const served = { coordinates: LOOP, distanceM: 4000, preferenceApplied: 'quiet_strict', crossings: [] };
	const ask = { targetDistanceM: TARGET };
	const told = parseStrictOutcome({ ...served, turnArounds: 2, runOnceShare: 0.5 }, ask);
	assert.ok(told.served);
	assert.equal(told.deadEnds, 2);
	// Half of 4 km is on streets run twice, so 1 km of street is.
	assert.equal(told.runTwiceM, 1000);

	const none = parseStrictOutcome({ ...served, turnArounds: 0, runOnceShare: 1 }, ask);
	assert.ok(none.served);
	assert.equal(none.deadEnds, 0);
	assert.equal(none.runTwiceM, 0);

	// Not reported, or not readable, is not the same as none.
	for (const report of [{}, { turnArounds: -1, runOnceShare: 1.2 }]) {
		const unknown = parseStrictOutcome({ ...served, ...report }, ask);
		assert.ok(unknown.served);
		assert.ok(!('deadEnds' in unknown) && !('runTwiceM' in unknown));
	}
});

test('taking the shorter loop reports its own dead ends and repeated street', () => {
	const offered = parseStrictOutcome(
		{
			strictFallbackReason: 'distance',
			turnArounds: 5,
			runOnceShare: 0.1,
			largestQuietLoop: {
				coordinates: LOOP,
				distanceM: 3200,
				shortfallM: 1800,
				crossings: [],
				turnArounds: 1,
				runOnceShare: 0.75,
			},
		},
		{ targetDistanceM: TARGET },
	);
	const taken = outcomeOfShorterLoop(offered);
	assert.ok(taken?.served);
	assert.equal(taken.deadEnds, 1);
	assert.equal(taken.runTwiceM, 400);
});

test('parseStrictOutcome flags allowed streets the answer says nothing about', () => {
	const served = { coordinates: LOOP, distanceM: TARGET, preferenceApplied: 'quiet_strict', crossings: [] };
	const asked = parseStrictOutcome(served, { targetDistanceM: TARGET, allowedStreets: ['Main Street'] });
	const notAsked = parseStrictOutcome(served, { targetDistanceM: TARGET });
	assert.ok(asked.served && notAsked.served);
	assert.equal(asked.allowedStreetsUnreported, true);
	assert.equal(notAsked.allowedStreetsUnreported, false);
});

test('both lists present and empty reads as every street found and none needed', () => {
	const served = { coordinates: LOOP, distanceM: TARGET, preferenceApplied: 'quiet_strict', crossings: [] };
	const out = parseStrictOutcome(
		{ ...served, allowedStreetsUsed: [], allowedStreetsNotFound: [] },
		{ targetDistanceM: TARGET, allowedStreets: ['Main Street'] },
	);
	assert.deepEqual(out, {
		served: true,
		padded: false,
		allowedStreetsUnreported: false,
		allowedStreetsNotNeeded: true,
		crossings: [],
	});
});

test('"not needed" is said only of a street that was found', () => {
	const served = { coordinates: LOOP, distanceM: TARGET, preferenceApplied: 'quiet_strict', crossings: [] };
	const ask = { targetDistanceM: TARGET, allowedStreets: ['Main Street', 'Nowhere Lane'] };
	const noneFound = parseStrictOutcome(
		{ ...served, allowedStreetsUsed: [], allowedStreetsNotFound: ['Main Street', 'Nowhere Lane'] },
		ask,
	);
	const oneFound = parseStrictOutcome(
		{ ...served, allowedStreetsUsed: [], allowedStreetsNotFound: ['Nowhere Lane'] },
		ask,
	);
	const oneUsed = parseStrictOutcome(
		{ ...served, allowedStreetsUsed: ['Main Street'], allowedStreetsNotFound: ['Nowhere Lane'] },
		ask,
	);
	const ignored = parseStrictOutcome(served, ask);
	const notAsked = parseStrictOutcome({ ...served, allowedStreetsUsed: [] }, { targetDistanceM: TARGET });
	assert.ok(noneFound.served && oneFound.served && oneUsed.served && ignored.served && notAsked.served);
	assert.equal(noneFound.allowedStreetsNotNeeded, false);
	assert.equal(oneFound.allowedStreetsNotNeeded, true);
	assert.equal(oneUsed.allowedStreetsNotNeeded, false);
	assert.equal(ignored.allowedStreetsNotNeeded, false);
	assert.equal(ignored.allowedStreetsUnreported, true);
	assert.equal(notAsked.allowedStreetsNotNeeded, false);
	for (const out of [noneFound, oneFound, oneUsed]) assert.equal(out.allowedStreetsUnreported, false);
});

test('parseStrictOutcome reads an unserved ask: the reason, the network and the shorter loop', () => {
	const out = parseStrictOutcome(
		{
			coordinates: LOOP,
			distanceM: TARGET,
			strictFallbackReason: 'crossing_cap',
			quietNetworkM: 9000,
			quietNetworkCapped: true,
			largestQuietLoop: { coordinates: LOOP, distanceM: 3200, shortfallM: 1800, crossings: [] },
			allowedStreetsNotFound: ['Nowhere Lane'],
		},
		{ targetDistanceM: TARGET, allowedStreets: ['Nowhere Lane'] },
	);
	assert.deepEqual(out, {
		served: false,
		reason: 'crossing_cap',
		quietNetworkM: 9000,
		quietNetworkCapped: true,
		shorterQuietLoop: { coordinates: LOOP, distanceM: 3200, shortfallM: 1800, crossings: [] },
		allowedStreetsNotFound: ['Nowhere Lane'],
	});
	// Taking the offer makes it the served strict loop, with its own crossings.
	assert.deepEqual(outcomeOfShorterLoop(out), {
		served: true,
		padded: false,
		allowedStreetsUnreported: false,
		allowedStreetsNotNeeded: false,
		crossings: [],
		allowedStreetsNotFound: ['Nowhere Lane'],
	});
	assert.equal(outcomeOfShorterLoop({ served: false, reason: 'distance' }), null);
});

test('parseStrictOutcome never reads a loop as strict on anything but the body naming it', () => {
	for (const body of [null, {}, { preferenceApplied: 'quiet' }, { crossings: [] }, { preferenceApplied: 7 }]) {
		assert.deepEqual(parseStrictOutcome(body, { targetDistanceM: TARGET }), STRICT_UNAVAILABLE);
	}
	// A shorter loop that does not add up to the ask is not offered.
	const out = parseStrictOutcome(
		{ strictFallbackReason: 'distance', largestQuietLoop: { coordinates: LOOP, distanceM: 3200, shortfallM: 100 } },
		{ targetDistanceM: TARGET },
	);
	assert.deepEqual(out, { served: false, reason: 'distance' });
});

test('crossingLetter counts as the list on the page does, A to Z and then AA', () => {
	assert.deepEqual([0, 1, 25, 26, 27, 52].map(crossingLetter), ['A', 'B', 'Z', 'AA', 'AB', 'BA']);
});
