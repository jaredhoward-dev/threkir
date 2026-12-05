import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
	countInView,
	countryOf,
	coursePreviewExtent,
	fitView,
	groupByPlace,
	groupOverlapping,
	parkMarkerPoint,
	parseCoursePreview,
	pointInView,
	summarisePlaces,
	usCensusRegion,
	type CoursePreview,
	type FitFrame,
	type LatLng,
	type MapBounds,
	type PlaceBox,
	type PlaceGroup,
	type PlacePark,
	type PlaceSummary,
	type ScreenPoint,
} from './park_map';

// The TS reader of fixtures/park_map_cases.json, the case table the Dart twin
// (apps/mobile_android/test/park_map_test.dart) reads too.
const REPO = join(dirname(fileURLToPath(import.meta.url)), '..', '..', '..', '..', '..');
type Pt = { lat: number | null; lng: number | null };
type Box = { width: number; height: number };
type Camera = { center: LatLng; zoom: number };
type Slide = { viewWidth: number; margin: number; air: number; stemInset: number };

/** The edge clamp a case's `slide` describes, as the maps hand it to
 *  `groupByPlace`: a marker `w` wide less its air slides as a chip that wide. */
function slideOf(s: Slide) {
	return (x: number, w: number) => {
		const chip = w - s.air;
		const left = x - chip / 2;
		const hi = s.viewWidth - s.margin - chip;
		const target = hi < s.margin ? (s.viewWidth - chip) / 2 : Math.min(hi, Math.max(s.margin, left));
		const limit = Math.max(0, chip / 2 - s.stemInset);
		return Math.min(limit, Math.max(-limit, target - left));
	};
}
const fx = JSON.parse(readFileSync(join(REPO, 'fixtures', 'park_map_cases.json'), 'utf-8')) as {
	markerCases: { name: string; centroid: Pt | null; lines: Pt[][]; point: LatLng | null }[];
	viewCases: { name: string; bounds: MapBounds; points: (LatLng | null)[]; inView: boolean[] }[];
	overlapCases: { name: string; box: Box; points: ScreenPoint[]; groups: number[][] }[];
	previewCases: { name: string; raw: unknown; preview: CoursePreview | null; extent: LatLng[] }[];
	placeBox: PlaceBox;
	placeCases: { name: string; slide?: Slide; parks: PlacePark[]; groups: PlaceGroup[] }[];
	censusCases: { regionCode: string; region: string | null }[];
	summaryCases: ({ name: string; regionCodes: string[] } & PlaceSummary)[];
	fitFrame: Omit<FitFrame, 'minZoom'>;
	fitCases: { name: string; points: LatLng[]; minZoom: number; camera: Camera | null }[];
	tapBox: PlaceBox;
	tapCases: {
		name: string;
		tap: string;
		after: 'split' | 'maxZoom' | 'list';
		camera: Camera;
		parks: (Omit<PlacePark, 'at'> & { point: LatLng })[];
	}[];
};
const { markerCases, viewCases, overlapCases, previewCases } = fx;

for (const c of markerCases) {
	test(`marker: ${c.name}`, () => {
		const got = parkMarkerPoint(c.centroid, c.lines);
		if (c.point === null) {
			assert.equal(got, null);
			return;
		}
		assert.ok(got);
		assert.ok(Math.abs(got.lat - c.point.lat) < 1e-9, `lat ${got.lat}`);
		assert.ok(Math.abs(got.lng - c.point.lng) < 1e-9, `lng ${got.lng}`);
	});
}

for (const c of viewCases) {
	test(`view: ${c.name}`, () => {
		assert.deepEqual(
			c.points.map((p) => pointInView(p, c.bounds)),
			c.inView,
		);
		assert.equal(countInView(c.points, c.bounds), c.inView.filter(Boolean).length);
	});
}

for (const c of overlapCases) {
	test(`overlap: ${c.name}`, () => {
		assert.deepEqual(groupOverlapping(c.points, c.box), c.groups);
	});
}

for (const c of previewCases) {
	test(`preview: ${c.name}`, () => {
		const got = parseCoursePreview(c.raw);
		assert.deepEqual(got, c.preview);
		assert.deepEqual(coursePreviewExtent(got), c.extent);
	});
}

const rank = (p: PlacePark) => [-(p.courses ?? 0), p.name, p.id] as const;
const before = (a: PlacePark, b: PlacePark) => {
	const [x, y] = [rank(a), rank(b)];
	return x[0] !== y[0] ? x[0] < y[0] : x[1] !== y[1] ? x[1] < y[1] : x[2] < y[2];
};

for (const c of fx.placeCases) {
	test(`place: ${c.name}`, () => {
		const got = groupByPlace(c.parks, fx.placeBox, c.slide ? slideOf(c.slide) : undefined);
		assert.deepEqual(got, c.groups);
		assert.deepEqual(
			got.flatMap((g) => g.members).sort((a, b) => a - b),
			c.parks.map((_, i) => i),
		);
		for (const g of got) {
			const members = g.members.map((i) => c.parks[i]);
			// Members are listed most courses first.
			for (const m of members.slice(1)) assert.ok(before(members[0], m), `${members[0].id} leads ${m.id}`);
			// The marker sits on its anchor, the member nearest the members' middle.
			assert.ok(g.members.includes(g.anchor), 'the anchor is one of the group');
			const mid = {
				x: members.reduce((t, m) => t + m.at.x, 0) / members.length,
				y: members.reduce((t, m) => t + m.at.y, 0) / members.length,
			};
			const dist = (p: PlacePark) => (p.at.x - mid.x) ** 2 + (p.at.y - mid.y) ** 2;
			for (const m of members) assert.ok(dist(c.parks[g.anchor]) <= dist(m), `${c.parks[g.anchor].id} is nearest the middle`);
			const codes = members.map((m) => m.regionCode);
			if (g.level === 'park') assert.equal(members.length, 1);
			// A group is named by a place every member is in, never by one of several.
			if (g.level === 'country') assert.ok(codes.every((r) => countryOf(r) === g.key));
			if (g.level === 'censusRegion') assert.ok(codes.every((r) => usCensusRegion(r) === g.key));
			if (g.level === 'region') assert.ok(codes.every((r) => r === g.key));
			if (g.level === 'area') {
				assert.equal(g.key, null);
				assert.ok(
					codes.every((r) => r === codes[0]) || !codes.every((r) => countryOf(r) === countryOf(codes[0])),
					'an area is nearby parks in one state, or neighbours in no one country',
				);
			}
		}
	});
}

for (const c of fx.censusCases) {
	test(`census region: ${c.regionCode}`, () => {
		assert.equal(usCensusRegion(c.regionCode), c.region);
	});
}

for (const c of fx.summaryCases) {
	test(`summary: ${c.name}`, () => {
		assert.deepEqual(summarisePlaces(c.regionCodes), { place: c.place, regions: c.regions });
	});
}

function assertCamera(got: Camera | null, want: Camera | null) {
	if (want === null) {
		assert.equal(got, null);
		return;
	}
	assert.ok(got);
	assert.ok(Math.abs(got.zoom - want.zoom) < 1e-9, `zoom ${got.zoom}`);
	assert.ok(Math.abs(got.center.lat - want.center.lat) < 1e-9, `lat ${got.center.lat}`);
	assert.ok(Math.abs(got.center.lng - want.center.lng) < 1e-9, `lng ${got.center.lng}`);
}

for (const c of fx.fitCases) {
	test(`fit: ${c.name}`, () => {
		assertCamera(fitView(c.points, { ...fx.fitFrame, minZoom: c.minZoom }), c.camera);
	});
}

// Web Mercator, as both maps draw it: a point's pixel on a map of the fit
// frame's size whose centre is the camera's.
function screenAt(point: LatLng, camera: Camera): ScreenPoint {
	const world = fx.fitFrame.tileSize * 2 ** camera.zoom;
	const x = (lng: number) => (lng + 180) / 360;
	const y = (lat: number) => {
		const phi = (lat * Math.PI) / 180;
		return (1 - Math.log(Math.tan(Math.PI / 4 + phi / 2)) / Math.PI) / 2;
	};
	return {
		x: (x(point.lng) - x(camera.center.lng)) * world + fx.fitFrame.width / 2,
		y: (y(point.lat) - y(camera.center.lat)) * world + fx.fitFrame.height / 2,
	};
}

for (const c of fx.tapCases) {
	test(`tap: ${c.name}`, () => {
		const placed = (camera: Camera) =>
			groupByPlace(
				c.parks.map((p) => ({ ...p, at: screenAt(p.point, camera) })),
				fx.tapBox,
			);
		const tapped = placed(c.camera).find((g) => c.parks[g.members[0]].id === c.tap);
		assert.ok(tapped && tapped.members.length > 1, 'the tapped marker stands for several parks');
		const next = fitView(
			tapped.members.map((i) => c.parks[i].point),
			{ ...fx.fitFrame, minZoom: Math.min(c.camera.zoom + 1, fx.fitFrame.maxZoom) },
		);
		if (c.after === 'list') {
			assert.equal(next, null);
			return;
		}
		assert.ok(next);
		assert.ok(next.zoom > c.camera.zoom, 'the tap always comes closer');
		assert.ok(next.zoom >= c.camera.zoom + 1 || next.zoom === fx.fitFrame.maxZoom);
		assert.ok(next.zoom <= fx.fitFrame.maxZoom);
		if (c.after === 'maxZoom') {
			assert.equal(next.zoom, fx.fitFrame.maxZoom);
			return;
		}
		const whole = placed(next).some((g) => tapped.members.every((i) => g.members.includes(i)));
		assert.equal(whole, false, 'the tapped group splits');
	});
}
