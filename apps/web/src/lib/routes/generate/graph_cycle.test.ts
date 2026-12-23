import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
	buildGraphCycleUrl,
	fetchGraphCycle,
	GraphCycleError,
	MAX_CROSSINGS,
	parseGraphCycle,
	parseLargestCleanM,
	parseLargestQuietLoop,
	parsePreferenceApplied,
	parseQuietNetwork,
	parseStrictFallbackReason,
	parseStrictLoop,
} from './graph_cycle';
import { handleGenerate } from './handler';
import type { Fetcher } from './graphhopper';

const GC = 'http://gc.local';
const GH = 'http://gh.local';

// Tier-gate fixtures (same shape as generate.test.ts): these tests exercise
// the engine chain, so they run as a Pro caller via the proChecker seam.
const AUTH = 'Bearer test-token';
const GATE_CFG = {
	publicSupabaseUrl: 'http://127.0.0.1:24321',
	publicSupabaseAnonKey: 'sb_publishable_fake_local_anon_key',
	bypassPaywallEnabled: false,
};
const asPro = async () => 'pro' as const;

function squareLoop(cx: number, cy: number, half: number): [number, number][] {
	return [
		[cx - half, cy - half],
		[cx + half, cy - half],
		[cx + half, cy + half],
		[cx - half, cy + half],
		[cx - half, cy - half],
	];
}

/// A sidecar /cycle response. found=true carries the loop; found=false is the
/// loop-poor signal. `largestCleanM` (when given) sets the largestClean.distanceM
/// the sidecar reports in both cases.
function gcResponse(
	found: boolean,
	coords?: [number, number][],
	distanceM?: number,
	areaEfficiency = 0.6,
	largestCleanM?: number,
): Response {
	const largestClean =
		largestCleanM === undefined ? null : { distanceM: largestCleanM, areaEfficiency: 0.3 };
	const body = found
		? { found: true, coordinates: coords, distanceM, areaEfficiency, largestClean }
		: { found: false, largestClean };
	return new Response(JSON.stringify(body), {
		status: 200,
		headers: { 'content-type': 'application/json' },
	});
}

function ghResponse(coords: [number, number][], distanceM: number): Response {
	return new Response(
		JSON.stringify({ paths: [{ distance: distanceM, points: { coordinates: coords } }] }),
		{ status: 200, headers: { 'content-type': 'application/json' } },
	);
}

/// Route a mocked fetcher by which engine the URL targets.
function byEngine(onCycle: Fetcher, onRoundTrip: Fetcher): Fetcher {
	return (url, init) => (url.includes('/cycle') ? onCycle(url, init) : onRoundTrip(url, init));
}

// --- graph_cycle.ts client ---

test('buildGraphCycleUrl appends /cycle and strips a trailing slash', () => {
	assert.equal(buildGraphCycleUrl(GC), `${GC}/cycle`);
	assert.equal(buildGraphCycleUrl(`${GC}/`), `${GC}/cycle`);
});

test('parseGraphCycle returns the loop when found', () => {
	const got = parseGraphCycle({ found: true, coordinates: squareLoop(0, 0, 0.01), distanceM: 5005 });
	assert.ok(got);
	assert.equal(got.distanceM, 5005);
	assert.equal(got.coordinates.length, 5);
});

test('parseGraphCycle returns null on loop-poor / malformed payloads', () => {
	assert.equal(parseGraphCycle({ found: false, largestClean: null }), null);
	assert.equal(parseGraphCycle({ found: true }), null); // no coordinates
	assert.equal(parseGraphCycle({}), null);
	assert.equal(parseGraphCycle(null), null);
	// found:true but distance ≤ 0 is not a usable loop.
	assert.equal(parseGraphCycle({ found: true, coordinates: squareLoop(0, 0, 0.01), distanceM: 0 }), null);
});

test('parseGraphCycle drops non-finite coordinate pairs', () => {
	const got = parseGraphCycle({
		found: true,
		coordinates: [[0, 0], ['x', 1], [1, 1]],
		distanceM: 100,
	});
	assert.ok(got);
	assert.equal(got.coordinates.length, 2);
});

test('parseLargestCleanM extracts the largest clean loop length, else null', () => {
	assert.equal(parseLargestCleanM({ largestClean: { distanceM: 12822 } }), 12822);
	// Reported even on a loop-poor (found:false) payload.
	assert.equal(parseLargestCleanM({ found: false, largestClean: { distanceM: 4500 } }), 4500);
	assert.equal(parseLargestCleanM({ largestClean: null }), null);
	assert.equal(parseLargestCleanM({}), null);
	assert.equal(parseLargestCleanM(null), null);
	assert.equal(parseLargestCleanM({ largestClean: { distanceM: 0 } }), null);
	assert.equal(parseLargestCleanM({ largestClean: { distanceM: 'x' } }), null);
});

test('fetchGraphCycle throws unconfigured when the base URL is empty', async () => {
	await assert.rejects(
		() => fetchGraphCycle({ baseUrl: undefined, start: { lat: 0, lng: 0 }, targetDistanceM: 5000 }),
		(e: unknown) => e instanceof GraphCycleError && e.kind === 'unconfigured',
	);
});

test('fetchGraphCycle throws upstream on a non-2xx response', async () => {
	const fetcher: Fetcher = async () => new Response('boom', { status: 500 });
	await assert.rejects(
		() => fetchGraphCycle({ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000 }, fetcher),
		(e: unknown) => e instanceof GraphCycleError && e.kind === 'upstream',
	);
});

test('fetchGraphCycle throws upstream when the fetch itself rejects', async () => {
	const fetcher: Fetcher = async () => {
		throw new Error('econnrefused');
	};
	await assert.rejects(
		() => fetchGraphCycle({ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000 }, fetcher),
		(e: unknown) => e instanceof GraphCycleError && e.kind === 'upstream',
	);
});

test('fetchGraphCycle returns a null loop on a loop-poor result', async () => {
	const fetcher: Fetcher = async () => gcResponse(false);
	const got = await fetchGraphCycle({ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000 }, fetcher);
	assert.equal(got.loop, null);
	assert.equal(got.largestCleanM, null);
});

test('fetchGraphCycle returns the loop on success', async () => {
	const fetcher: Fetcher = async () => gcResponse(true, squareLoop(0, 0, 0.01), 4980);
	const got = await fetchGraphCycle({ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000 }, fetcher);
	assert.ok(got.loop);
	assert.equal(got.loop.distanceM, 4980);
});

test('fetchGraphCycle surfaces largestCleanM even when loop-poor', async () => {
	const fetcher: Fetcher = async () => gcResponse(false, undefined, undefined, 0.6, 12822);
	const got = await fetchGraphCycle({ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000 }, fetcher);
	assert.equal(got.loop, null);
	assert.equal(got.largestCleanM, 12822);
});

test('fetchGraphCycle POSTs a JSON body with the start + target and the key header', async () => {
	let seenInit: RequestInit | undefined;
	const fetcher: Fetcher = async (_u, init) => {
		seenInit = init;
		return gcResponse(true, squareLoop(0, 0, 0.01), 5000);
	};
	await fetchGraphCycle(
		{ baseUrl: GC, start: { lat: 40, lng: -74 }, targetDistanceM: 5000, apiKey: 'sekret' },
		fetcher,
	);
	assert.equal(seenInit?.method, 'POST');
	const headers = seenInit?.headers as Record<string, string>;
	assert.equal(headers['X-Engine-Key'], 'sekret');
	assert.equal(headers['content-type'], 'application/json');
	const body = JSON.parse(seenInit?.body as string);
	assert.deepEqual(body.start, { lat: 40, lng: -74 });
	assert.equal(body.targetDistanceM, 5000);
});

test('fetchGraphCycle carries a preference on the body, and omits the key when unset', async () => {
	let seenInit: RequestInit | undefined;
	const fetcher: Fetcher = async (_u, init) => {
		seenInit = init;
		return gcResponse(true, squareLoop(0, 0, 0.01), 5000);
	};
	await fetchGraphCycle(
		{ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000, preference: 'scenic' },
		fetcher,
	);
	assert.equal(JSON.parse(seenInit?.body as string).preference, 'scenic');

	await fetchGraphCycle({ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000 }, fetcher);
	// Absent, not null: "no preference" must be the byte-for-byte request the
	// sidecar has always answered.
	assert.equal('preference' in JSON.parse(seenInit?.body as string), false);
});

test('parsePreferenceApplied accepts only the shared vocabulary', () => {
	assert.equal(parsePreferenceApplied({ preferenceApplied: 'quiet' }), 'quiet');
	assert.equal(parsePreferenceApplied({ preferenceApplied: 'cul_de_sac' }), 'cul_de_sac');
	// Fail-closed: a value we can't read is "not applied", never "applied".
	assert.equal(parsePreferenceApplied({ preferenceApplied: 'elevation' }), null);
	assert.equal(parsePreferenceApplied({ preferenceApplied: null }), null);
	assert.equal(parsePreferenceApplied({ preferenceApplied: true }), null);
	assert.equal(parsePreferenceApplied({}), null);
	assert.equal(parsePreferenceApplied(null), null);
});

// --- quiet_strict: the crossing list and the reason it was not served ---

const CROSSING = {
	point: [-77, 40],
	roadName: 'Mill Road',
	roadClass: 'secondary',
	control: 'signal',
};

function strictServed(extra: Record<string, unknown>): Response {
	return new Response(
		JSON.stringify({
			found: true,
			coordinates: squareLoop(0, 0, 0.0056),
			distanceM: 5000,
			preferenceApplied: 'quiet_strict',
			preferenceShare: 1,
			...extra,
		}),
		{ status: 200, headers: { 'content-type': 'application/json' } },
	);
}

function askStrict(fetcher: Fetcher, cfg: Record<string, unknown>, preference = 'quiet_strict') {
	return handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000, seeds: 1, preference },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: GH, ...cfg },
		{ fetcher, proChecker: asPro },
	);
}

test('parseStrictLoop keeps readable fields and leaves the rest absent', () => {
	assert.deepEqual(
		parseStrictLoop({ crossings: [CROSSING], runOnceShare: 0.8, turnArounds: 2 }),
		{ crossings: [CROSSING], runOnceShare: 0.8, turnArounds: 2 },
	);
	// None crossed is a fact and survives; not reported is not a fact.
	assert.deepEqual(parseStrictLoop({ crossings: [] }), { crossings: [] });
	for (const bad of [null, {}, { crossings: null, runOnceShare: '1', turnArounds: 1.5 }, { runOnceShare: 1.2, turnArounds: -1 }]) {
		assert.deepEqual(parseStrictLoop(bad), {}, JSON.stringify(bad));
	}
});

test('parseStrictLoop drops the whole list when one crossing is unreadable', () => {
	for (const bad of [null, {}, { point: [1] }, { point: ['1', 2] }, { point: [null, 2] }, { point: [181, 2] }, { point: [1, -90.5] }, { point: [NaN, 2] }, { point: [1, Infinity] }]) {
		assert.deepEqual(parseStrictLoop({ crossings: [CROSSING, bad] }), {}, JSON.stringify(bad));
	}
});

test('parseStrictLoop bounds the list and the road text', () => {
	const many = (n: number) => ({ crossings: Array.from({ length: n }, () => CROSSING) });
	assert.equal(parseStrictLoop(many(MAX_CROSSINGS)).crossings?.length, MAX_CROSSINGS);
	// Dropped whole, not cut short: a shortened list understates the roads.
	assert.deepEqual(parseStrictLoop(many(MAX_CROSSINGS + 1)), {});

	const edge = { point: [-180, 90], control: 'stop', roadName: 'n'.repeat(255), roadClass: 'c'.repeat(255) };
	assert.deepEqual(parseStrictLoop({ crossings: [edge] }).crossings, [edge]);
	// Text too long to be a map tag is left out; the crossing itself stays.
	const long = { ...edge, roadName: 'n'.repeat(256), roadClass: 'c'.repeat(256) };
	assert.deepEqual(parseStrictLoop({ crossings: [long] }).crossings, [{ point: [-180, 90], control: 'stop' }]);
});

test('parseStrictLoop reads an unknown control as none mapped and omits an unknown road', () => {
	assert.deepEqual(parseStrictLoop({ crossings: [{ point: [1, 2], control: 'hovercraft', roadName: '' }] }), {
		crossings: [{ point: [1, 2], control: 'none_mapped' }],
	});
});

test('parseStrictFallbackReason accepts only the sidecar vocabulary', () => {
	for (const r of ['start_not_quiet', 'crossing_cap', 'distance', 'undetermined']) {
		assert.equal(parseStrictFallbackReason({ strictFallbackReason: r }), r);
	}
	for (const bad of [null, {}, { strictFallbackReason: 'unavailable' }, { strictFallbackReason: 3 }]) {
		assert.equal(parseStrictFallbackReason(bad), null);
	}
});

test('handleGenerate passes a strict loop\'s crossings and shape through', async () => {
	let sent: string | undefined;
	const res = await askStrict(async (_u, init) => {
		sent = JSON.parse(init?.body as string).preference;
		return strictServed({ crossings: [CROSSING], runOnceShare: 0.8, turnArounds: 1 });
	}, {});
	assert.equal(sent, 'quiet_strict');
	assert.deepEqual(res, {
		status: 200,
		body: {
			coordinates: squareLoop(0, 0, 0.0056),
			distanceM: 5000,
			preferenceApplied: 'quiet_strict',
			crossings: [CROSSING],
			runOnceShare: 0.8,
			turnArounds: 1,
		},
	});
});

test('handleGenerate names why strict was not served, whichever engine served instead', async () => {
	const answer = (body: Record<string, unknown>) => async () =>
		new Response(JSON.stringify(body), { status: 200 });
	const plain = { found: true, coordinates: squareLoop(0, 0, 0.0056), distanceM: 5000 };
	const roundTrip: Fetcher = async () => ghResponse(squareLoop(0, 0, 0.0056), 5000);
	const refuses: Fetcher = async (_u, init) =>
		String(init?.body).includes('preference')
			? new Response('unknown field', { status: 400 })
			: answer(plain)();
	const cases: [string, Fetcher, Record<string, unknown>, string][] = [
		['sidecar fell back', answer({ ...plain, strictFallbackReason: 'crossing_cap' }), {}, 'crossing_cap'],
		['sidecar found nothing, round_trip served', answer({ found: false, strictFallbackReason: 'start_not_quiet' }), {}, 'start_not_quiet'],
		['a reason we cannot read', answer({ ...plain, strictFallbackReason: 'weather' }), {}, 'unavailable'],
		['a sidecar that dropped the ask', answer(plain), {}, 'unavailable'],
		['a sidecar that refused the field', refuses, {}, 'unavailable'],
		['sidecar down', async () => new Response('down', { status: 503 }), {}, 'unavailable'],
		['sidecar too slow', async () => { throw new DOMException('aborted', 'AbortError'); }, {}, 'unavailable'],
		['sidecar not configured', roundTrip, { graphCycleUrl: undefined }, 'unavailable'],
	];
	for (const [label, onCycle, cfg, want] of cases) {
		const res = await askStrict(byEngine(onCycle, roundTrip), cfg);
		assert.equal(res.status, 200, label);
		if (res.status !== 200) continue;
		assert.equal(res.body.strictFallbackReason, want, label);
		assert.equal(res.body.preferenceApplied, undefined, label);
		assert.equal(res.body.crossings, undefined, label);
	}
});

const SHORT_LOOP = {
	coordinates: squareLoop(0, 0, 0.0013),
	distanceM: 1200,
	shortfallM: 3800,
	crossings: [CROSSING],
	runOnceShare: 0.9,
	turnArounds: 1,
};

test('parseQuietNetwork keeps a readable length and errs towards "at least"', () => {
	assert.deepEqual(parseQuietNetwork({ quietNetworkM: 2400 }), { quietNetworkM: 2400 });
	// No quiet street at the start is a measured fact, not a missing one.
	assert.deepEqual(parseQuietNetwork({ quietNetworkM: 0, quietNetworkCapped: false }), { quietNetworkM: 0 });
	for (const flag of [true, 'yes', 1]) {
		assert.deepEqual(parseQuietNetwork({ quietNetworkM: 200000, quietNetworkCapped: flag }), {
			quietNetworkM: 200000,
			quietNetworkCapped: true,
		});
	}
	for (const bad of [null, {}, { quietNetworkM: '2400' }, { quietNetworkM: -1 }, { quietNetworkM: NaN }, { quietNetworkM: Infinity }, { quietNetworkM: 200002, quietNetworkCapped: true }, { quietNetworkCapped: true }]) {
		assert.deepEqual(parseQuietNetwork(bad), {}, JSON.stringify(bad));
	}
});

test('parseStrictLoop keeps padding that agrees with the loop, and never hides it', () => {
	const loop = { distanceM: 2400, runOnceShare: 0.5, turnArounds: 2, crossings: [] };
	const padding = { spurs: 2, runTwiceM: 600 };
	assert.deepEqual(parseStrictLoop({ ...loop, padding }).padding, padding);
	for (const none of [undefined, null]) {
		assert.equal('padding' in parseStrictLoop({ ...loop, padding: none }), false);
	}
	for (const bad of [{}, 3, true, { spurs: 1, runTwiceM: 600 }, { spurs: 2 }, { spurs: '2', runTwiceM: 600 }, { spurs: 2, runTwiceM: 300 }, { spurs: 2, runTwiceM: 1200 }, { spurs: 2, runTwiceM: NaN }]) {
		assert.equal(parseStrictLoop({ ...loop, padding: bad }).padding, null, JSON.stringify(bad));
	}
	for (const missing of ['distanceM', 'runOnceShare', 'turnArounds']) {
		assert.equal(parseStrictLoop({ ...loop, padding, [missing]: undefined }).padding, null, missing);
	}
	assert.equal(parseStrictLoop({ ...loop, runOnceShare: 1, turnArounds: 0, padding: { spurs: 0, runTwiceM: 0 } }).padding, null);
});

test('handleGenerate says when the served or the offered loop is padded', async () => {
	const padding = { spurs: 1, runTwiceM: 1000 };
	const served = await askStrict(async () => strictServed({ runOnceShare: 0.6, turnArounds: 1, padding }), {});
	assert.equal(served.status, 200);
	if (served.status === 200) assert.deepEqual(served.body.padding, padding);

	const offer = { ...SHORT_LOOP, padding: { spurs: 1, runTwiceM: 60 } };
	const missed = await askStrict(
		async () => new Response(JSON.stringify({ found: false, strictFallbackReason: 'distance', largestQuietLoop: offer }), { status: 200 }),
		{ graphhopperUrl: undefined },
	);
	assert.deepEqual(missed, {
		status: 422,
		body: { error: 'no usable route', strictFallbackReason: 'distance', largestQuietLoop: offer },
	});
});

test('parseLargestQuietLoop takes only a whole loop that says how short it is', () => {
	assert.deepEqual(parseLargestQuietLoop({ largestQuietLoop: { ...SHORT_LOOP, areaEfficiency: 0.7 } }, 5000), SHORT_LOOP);
	const unreadableCrossing = parseLargestQuietLoop({ largestQuietLoop: { ...SHORT_LOOP, crossings: [null] } }, 5000);
	assert.equal(unreadableCrossing?.distanceM, 1200);
	assert.equal(unreadableCrossing?.crossings, undefined);

	const bad: Record<string, unknown>[] = [
		{ shortfallM: undefined },
		{ shortfallM: 0 },
		{ shortfallM: 100 },
		{ distanceM: 5000, shortfallM: 0 },
		{ distanceM: 6000, shortfallM: -1000 },
		{ distanceM: '1200' },
		{ coordinates: undefined },
		{ coordinates: SHORT_LOOP.coordinates.slice(0, 3) },
		{ coordinates: [SHORT_LOOP.coordinates[0], [0, null], ...SHORT_LOOP.coordinates.slice(1)] },
		{ coordinates: [[0, 91], ...SHORT_LOOP.coordinates.slice(1, 4), [0, 91]] },
		// Four readable corners that never come home, then one 11 m from home.
		{ coordinates: SHORT_LOOP.coordinates.slice(0, 4) },
		{ coordinates: [...SHORT_LOOP.coordinates.slice(0, 4), [-0.0013, -0.0012]] },
	];
	for (const b of bad) {
		assert.equal(parseLargestQuietLoop({ largestQuietLoop: { ...SHORT_LOOP, ...b } }, 5000), null, JSON.stringify(b));
	}
	for (const none of [null, {}, { largestQuietLoop: null }, { largestQuietLoop: 3 }]) {
		assert.equal(parseLargestQuietLoop(none, 5000), null);
	}
});

test('handleGenerate offers the shorter quiet loop beside the served one, never as it', async () => {
	const missed = { strictFallbackReason: 'distance', quietNetworkM: 2400, largestQuietLoop: SHORT_LOOP };
	const plain = { coordinates: squareLoop(0, 0, 0.0056), distanceM: 5000 };
	for (const sidecar of [{ found: true, ...plain, ...missed }, { found: false, ...missed }]) {
		const res = await askStrict(
			byEngine(
				async () => new Response(JSON.stringify(sidecar), { status: 200 }),
				async () => ghResponse(plain.coordinates, plain.distanceM),
			),
			{},
		);
		assert.deepEqual(res, { status: 200, body: { ...plain, ...missed } }, `found: ${sidecar.found}`);
	}
});

test('a 422 to a strict ask still explains itself and offers the shorter loop', async () => {
	const missed = { strictFallbackReason: 'distance', quietNetworkM: 2400, largestQuietLoop: SHORT_LOOP };
	const noRoute: Fetcher = async () => new Response(JSON.stringify({ paths: [] }), { status: 200 });
	// Geometry with no reported distance parses, and pickBestLoop then rejects it.
	const unusable: Fetcher = async () =>
		new Response(JSON.stringify({ paths: [{ points: { coordinates: squareLoop(0, 0, 0.0056) } }] }), { status: 200 });
	const routes: [string, Fetcher, Record<string, unknown>][] = [
		['no GraphHopper', noRoute, { graphhopperUrl: undefined }],
		['GraphHopper answers no_route', noRoute, {}],
		['no GraphHopper loop is usable', unusable, {}],
	];
	const ask = (label: string, extra: Record<string, unknown>, preference?: string) => {
		const [, onRoundTrip, cfg] = routes.find(([l]) => l === label)!;
		const sidecar: Fetcher = async () => new Response(JSON.stringify({ found: false, ...extra }), { status: 200 });
		return askStrict(byEngine(sidecar, onRoundTrip), cfg, preference);
	};
	for (const [label] of routes) {
		assert.deepEqual(await ask(label, missed), { status: 422, body: { error: 'no usable route', ...missed } }, label);
		// The offer is validated here as it is beside a served loop.
		const lying = { ...missed, largestQuietLoop: { ...SHORT_LOOP, shortfallM: 0 } };
		assert.deepEqual(
			await ask(label, lying),
			{ status: 422, body: { error: 'no usable route', strictFallbackReason: 'distance', quietNetworkM: 2400 } },
			label,
		);
		for (const pref of ['quiet', 'scenic', 'cul_de_sac', '']) {
			const res = await ask(label, missed, pref);
			assert.equal(JSON.stringify(res), '{"status":422,"body":{"error":"no usable route"}}', `${label}, ${pref || 'none'}`);
		}
	}
});

test('handleGenerate reports the network of a served strict loop, and no offer', async () => {
	const res = await askStrict(
		async () => strictServed({ quietNetworkM: 200000, quietNetworkCapped: true, largestQuietLoop: SHORT_LOOP }),
		{},
	);
	assert.deepEqual(res, {
		status: 200,
		body: {
			coordinates: squareLoop(0, 0, 0.0056),
			distanceM: 5000,
			preferenceApplied: 'quiet_strict',
			quietNetworkM: 200000,
			quietNetworkCapped: true,
		},
	});
});

test('no other request gains a strict field, whatever the sidecar volunteers', async () => {
	const noisy = {
		crossings: [CROSSING],
		runOnceShare: 1,
		turnArounds: 0,
		padding: { spurs: 1, runTwiceM: 100 },
		strictFallbackReason: 'distance',
		quietNetworkM: 2400,
		quietNetworkCapped: true,
		largestQuietLoop: SHORT_LOOP,
	};
	for (const pref of ['quiet', 'scenic', 'cul_de_sac', '']) {
		const served = await askStrict(async () => strictServed({ ...noisy, preferenceApplied: pref }), {}, pref);
		const fellBack = await askStrict(
			byEngine(
				async () => new Response(JSON.stringify({ found: false, ...noisy }), { status: 200 }),
				async () => ghResponse(squareLoop(0, 0, 0.0056), 5000),
			),
			{},
			pref,
		);
		for (const res of [served, fellBack]) {
			assert.equal(res.status, 200, pref);
			const extra = Object.keys(res.body).filter(
				(k) => !['coordinates', 'distanceM', 'preferenceApplied'].includes(k),
			);
			assert.deepEqual(extra, [], `${pref || 'no preference'} gained ${extra.join(', ')}`);
		}
	}
});

test('fetchGraphCycle reports the preference the sidecar actually applied', async () => {
	const withApplied: Fetcher = async () =>
		new Response(
			JSON.stringify({
				found: true,
				coordinates: squareLoop(0, 0, 0.01),
				distanceM: 5000,
				preferenceApplied: 'quiet',
			}),
			{ status: 200, headers: { 'content-type': 'application/json' } },
		);
	const got = await fetchGraphCycle(
		{ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000, preference: 'quiet' },
		withApplied,
	);
	assert.equal(got.preferenceApplied, 'quiet');

	// The sidecar's own unweighted retry served this one — the ask went unmet,
	// and asking for it is not evidence it landed.
	const unweighted: Fetcher = async () => gcResponse(true, squareLoop(0, 0, 0.01), 5000);
	const fallback = await fetchGraphCycle(
		{ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000, preference: 'quiet' },
		unweighted,
	);
	assert.equal(fallback.preferenceApplied, null);
});

test('fetchGraphCycle omits the key header when no apiKey is set', async () => {
	let seenInit: RequestInit | undefined;
	const fetcher: Fetcher = async (_u, init) => {
		seenInit = init;
		return gcResponse(true, squareLoop(0, 0, 0.01), 5000);
	};
	await fetchGraphCycle({ baseUrl: GC, start: { lat: 0, lng: 0 }, targetDistanceM: 5000 }, fetcher);
	const headers = seenInit?.headers as Record<string, string>;
	assert.equal(headers['X-Engine-Key'], undefined);
});

// --- handler integration: graph-cycle FIRST, round_trip fallback ---

test('handleGenerate uses graph-cycle first and skips round_trip on a clean loop', async () => {
	let rtCalled = false;
	const fetcher = byEngine(
		async () => gcResponse(true, squareLoop(0, 0, 0.0056), 5050),
		async () => {
			rtCalled = true;
			return ghResponse(squareLoop(0, 0, 0.0056), 5000);
		},
	);
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: GH },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	if (res.status === 200) assert.equal(res.body.distanceM, 5050);
	assert.equal(rtCalled, false, 'round_trip must not run when graph-cycle returns a loop');
});

test('handleGenerate falls back to round_trip when graph-cycle is loop-poor', async () => {
	let rtCalled = false;
	const fetcher = byEngine(
		async () => gcResponse(false),
		async () => {
			rtCalled = true;
			return ghResponse(squareLoop(0, 0, 0.0056), 5000);
		},
	);
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: GH },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	assert.equal(rtCalled, true, 'round_trip must run when graph-cycle is loop-poor');
});

test('handleGenerate threads largestLoopM into the round_trip fallback body', async () => {
	// graph-cycle is loop-poor near 5 km but reports a 12.8 km clean loop nearby;
	// round_trip then serves a ~5 km out-and-back. The handler must surface the
	// 12.8 km largest-clean so the client can offer the 3-way choice.
	const fetcher = byEngine(
		async () => gcResponse(false, undefined, undefined, 0.6, 12822),
		async () => ghResponse(squareLoop(0, 0, 0.0056), 5000),
	);
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: GH },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	if (res.status === 200) assert.equal(res.body.largestLoopM, 12822);
});

test('handleGenerate omits largestLoopM when it is not meaningfully larger than served', async () => {
	// The reported largest-clean (5100 m) is within 5% of the served 5000 m loop —
	// offering it as a "better" loop would be noise, so the body must omit it.
	const fetcher = byEngine(
		async () => gcResponse(false, undefined, undefined, 0.6, 5100),
		async () => ghResponse(squareLoop(0, 0, 0.0056), 5000),
	);
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: GH },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	if (res.status === 200) assert.equal(res.body.largestLoopM, undefined);
});

test('handleGenerate omits largestLoopM when graph-cycle serves a clean loop directly', async () => {
	const fetcher = byEngine(
		async () => gcResponse(true, squareLoop(0, 0, 0.0056), 5050, 0.6, 12822),
		async () => ghResponse(squareLoop(0, 0, 0.0056), 5000),
	);
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: GH },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	// graph-cycle's own in-band loop is served — no fallback, no shortfall choice.
	if (res.status === 200) {
		assert.equal(res.body.distanceM, 5050);
		assert.equal(res.body.largestLoopM, undefined);
	}
});

test('handleGenerate falls back to round_trip when the sidecar errors', async () => {
	let rtCalled = false;
	const fetcher = byEngine(
		async () => new Response('down', { status: 503 }),
		async () => {
			rtCalled = true;
			return ghResponse(squareLoop(0, 0, 0.0056), 5000);
		},
	);
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: GH },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	assert.equal(rtCalled, true, 'an unreachable sidecar must fall back, not fail the request');
});

test('handleGenerate → 422 when graph-cycle is loop-poor and no fallback engine is configured', async () => {
	// The sidecar ANSWERED — this start simply has no loop. A 502 here would
	// reach the Lambda's engine_unreachable log line and page the on-call over
	// a runner's street layout.
	const fetcher: Fetcher = async () => gcResponse(false);
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: undefined },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 422);
	assert.deepEqual(res.body, { error: 'no usable route' });
});

test('handleGenerate → 502 when the sidecar THROWS and no fallback engine is configured', async () => {
	// Distinct path from the loop-poor (found:false → null) case above: here the
	// sidecar errors, fetchGraphCycle throws, the catch swallows it, and with no
	// GraphHopper to fall back to this IS an outage — the one branch here that
	// should page anyone.
	const fetcher: Fetcher = async () => new Response('down', { status: 503 });
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: undefined },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 502);
	assert.deepEqual(res.body, { error: 'route engine unavailable' });
});

test('handleGenerate serves graph-cycle alone (no GraphHopper) on a clean loop', async () => {
	const fetcher: Fetcher = async () => gcResponse(true, squareLoop(0, 0, 0.0056), 4990);
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphCycleUrl: GC, graphhopperUrl: undefined },
		{ fetcher, proChecker: asPro },
	);
	assert.equal(res.status, 200);
	if (res.status === 200) assert.equal(res.body.distanceM, 4990);
});

test('handleGenerate → 501 when neither engine is configured', async () => {
	const res = await handleGenerate(
		AUTH,
		{ start: { lat: 0, lng: 0 }, targetDistanceM: 5000 },
		{ ...GATE_CFG, graphhopperUrl: undefined },
	);
	assert.equal(res.status, 501);
});
