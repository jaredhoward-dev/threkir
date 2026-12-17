import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
	markerFromWaypoint,
	markersForLines,
	readWaypoint,
	type GpxWaypoint,
	type ImportedMarker,
	type WaypointElement,
} from './route_marker_import';
import { toRouteGpxWithMarkers } from './route_gpx';

const fixture = JSON.parse(
	readFileSync(
		new URL('../../../../../fixtures/route_marker_import_cases.json', import.meta.url),
		'utf8',
	),
) as {
	cases: { key: string; gpx: string; routes: ImportedMarker[][] }[];
	caps: {
		lines: [number, number][][];
		cases: {
			key: string;
			runs: { count: number; near?: number; turn?: boolean }[];
			kept: number[];
		}[];
	};
	round_trip: { line: [number, number][]; markers: ImportedMarker[] };
};

/** The few parts of a DOM the reader uses: node has no DOMParser, and the browser's own is covered by tests-e2e/routes/import-markers.spec.ts. */
class El implements WaypointElement {
	children: El[] = [];
	private text = '';
	constructor(
		readonly localName: string,
		private readonly attributes: Map<string, string>,
	) {}
	get textContent(): string {
		return this.text + this.children.map((c) => c.textContent).join('');
	}
	append(text: string): void {
		this.text += text;
	}
	getAttribute(name: string): string | null {
		return this.attributes.get(name) ?? null;
	}
	all(tag: string): El[] {
		return this.children.flatMap((c) => [...(c.localName === tag ? [c] : []), ...c.all(tag)]);
	}
}

const unescape = (s: string) =>
	s
		.replaceAll('&lt;', '<')
		.replaceAll('&gt;', '>')
		.replaceAll('&quot;', '"')
		.replaceAll('&#39;', "'")
		.replaceAll('&amp;', '&');

function parse(xml: string): El {
	const root = new El('#document', new Map());
	const open = [root];
	for (const [, close, tag, attrs, empty, text] of xml
		.replace(/<\?.*?\?>/g, '')
		.matchAll(/<(\/?)([\w:]+)((?:\s+[\w:]+="[^"]*")*)\s*(\/?)>|([^<]+)/g)) {
		if (text !== undefined) open[open.length - 1].append(unescape(text));
		else if (close) open.pop();
		else {
			const attributes = new Map(
				[...attrs.matchAll(/([\w:]+)="([^"]*)"/g)].map((a) => [a[1], unescape(a[2])] as const),
			);
			const el = new El(tag.replace(/^.*:/, ''), attributes);
			open[open.length - 1].children.push(el);
			if (!empty) open.push(el);
		}
	}
	return root;
}

/** As `parseGpx` reads a file: tracks, else planned routes, and the points are markers only beside a line. */
function read(gpx: string): ImportedMarker[][] {
	const doc = parse(gpx);
	const point = (el: El) => ({
		lat: Number(el.getAttribute('lat')),
		lng: Number(el.getAttribute('lon')),
	});
	let lines = doc.all('trk').map((t) => t.all('trkpt').map(point));
	if (lines.length === 0) lines = doc.all('rte').map((r) => r.all('rtept').map(point));
	if (lines.length === 0) return [[]];
	return markersForLines(doc.all('wpt').flatMap((el) => readWaypoint(el) ?? []), lines);
}

test('every fixture file reads to its markers', () => {
	for (const c of fixture.cases) assert.deepEqual(read(c.gpx), c.routes, c.key);
});

test('the app’s own export comes back as it went out', () => {
	const { line, markers } = fixture.round_trip;
	const gpx = toRouteGpxWithMarkers('Ridge', line.map(([lat, lng]) => [lng, lat]), [], markers);
	assert.deepEqual(read(gpx), [markers]);
});

const wpt = (over: Partial<GpxWaypoint>): GpxWaypoint => ({
	lat: 10, lng: 20, name: '', cmt: '', desc: '', sym: '', type: '', ...over,
});

test('a service this build does not know is left out of the services', () => {
	const marker = markerFromWaypoint(
		wpt({ type: 'aid_station', desc: 'Services: food, massage, water' }),
	);
	assert.deepEqual(marker?.meta, { services: ['water', 'food'] });
});

test('a file with too many points stops where the fixture says', () => {
	const lines = fixture.caps.lines.map((line) => line.map(([lat, lng]) => ({ lat, lng })));
	for (const c of fixture.caps.cases) {
		const points = c.runs.flatMap((run, r) =>
			Array.from({ length: run.count }, (_, i) =>
				wpt({
					...(run.near === undefined ? {} : lines[run.near][0]),
					name: `P${r}-${i}`,
					type: run.turn ? 'Left' : '',
				}),
			),
		);
		assert.deepEqual(markersForLines(points, lines).map((m) => m.length), c.kept, c.key);
	}
});

test('with no line to belong to, no point is a marker', () => {
	assert.deepEqual(markersForLines([wpt({ name: 'A' })], []), []);
	assert.deepEqual(markersForLines([wpt({ name: 'A' })], [[{ lat: 10, lng: 20 }]]), [[]]);
});
