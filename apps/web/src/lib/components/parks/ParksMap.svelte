<script lang="ts">
	// Every park on one map (decisions § 2612): a marker per park, a link to
	// the park. Each marker is a chip (name and "N courses") over a stem and a
	// dot on the park's point (design B, decisions § 2663). The markers are
	// real links in the DOM, so a keyboard, a screen reader and a crawler
	// reach every park the map shows whole. Where chips would overlap at the
	// current zoom, the parks group by place (groupByPlace, issue #1548): a
	// country, a US census region, a state, or nearby parks inside one state,
	// each marker on its lead park (most courses) and never on an average
	// point. A group's tap fits exactly its parks, at least one zoom step
	// closer (fitView), or, for parks on one spot, lists them in the sheet. A
	// chip near the map's edge slides in to stay whole while its dot stays on
	// the point (chipEdgeShift). The camera frames the parks shown until the
	// reader moves the map; every settled view reports its bounds so the page
	// can count the parks in it.
	import { onDestroy, untrack } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import maplibregl from '#lib/routes/maplibre.ts';
	import 'maplibre-gl/dist/maplibre-gl.css';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	import { mapStyleUrlFromEnv as mapStyleUrl } from '#lib/routes/map-style.svelte.ts';
	import { watchMapResize } from '#lib/routes/map_resize.ts';
	import { lockNorthUp } from '#lib/geo/map_north_up.ts';
	import { hasAcceptedConsent } from '#lib/settings/consent.svelte.ts';
	import { fitView, groupByPlace, type FitFrame, type LatLng, type MapBounds, type PlaceGroup } from '#lib/parks/park_map.ts';
	import { placeName } from '#lib/parks/place_names.svelte.ts';
	import { chipEdgeShift, MARKER_SIZES, markerBox, stemInset } from '#lib/parks/map_marker_clamp.ts';
	import { loadMapView, quietFix, saveMapView } from '#lib/routes/map_view_memory.ts';
	import { openCamera } from '#lib/explore/map_browse.ts';
	import { readerPlace, readerPlaceElement, type ReaderFix, type ReaderPlace } from '#lib/routes/reader_place.ts';
	import { handsFocusToMap } from '#lib/util/focus_handoff.ts';

	const PUBLIC_MAPTILER_KEY = PUBLIC_MAPTILER_KEY_ENV ?? '';

	/** How close a chip may come to the map's side edges. */
	const EDGE_MARGIN = 8;
	/** From this zoom up every park gets its own pill: a crowd's button zooms
	 *  to here at most, so it always parts. */
	const UNGROUP_ZOOM = 14;
	/** The closest a list row's fit to a state's parks comes. */
	const ROW_FIT_MAX_ZOOM = 12;
	/** MapLibre's world is 512 px wide at zoom 0. */
	const TILE_SIZE = 512;

	export interface ParkPin {
		id: string;
		href: string;
		name: string;
		regionCode: string;
		/** Null until the courses are read, or when that read failed. */
		count: number | null;
		point: LatLng;
		/** The signed-in reader has a collection tick here (issue #1586 S4). */
		done?: boolean;
	}

	interface Props {
		parks: ParkPin[];
		label: string;
		/** Every settled view, and whether the reader moved the map to it
		 *  (a drag, pinch or wheel) rather than a fit or a tap. */
		onview?: (bounds: MapBounds, byReader: boolean) => void;
		/** A tap on a group of parks on one spot, which no zoom parts. */
		onspot?: (ids: string[]) => void;
		/** How far the page's own controls (the search, the list sheet) cover
		 *  the map's top and bottom edges right now. */
		cover?: () => { top: number; bottom: number };
		consented?: boolean;
		testid?: string;
		/** A park's tap, in place of following its link: Explore opens the
		 *  park's card first (issue #1558). The marker stays a real link. */
		onparkpick?: (id: string) => void;
		/** The map, once its style has loaded, for a page that draws its own
		 *  layers over the parks (Explore's routes, races, segments, heat). */
		onready?: (map: maplibregl.Map) => void;
		/** Where this map keeps its last view. With one, it opens as every
		 *  browse map does (`openCamera`): the kept view, else the reader's
		 *  place when location is already granted, else a frame round the
		 *  parks. Without one it frames the parks. */
		memoryKey?: string;
	}

	let {
		parks,
		label,
		onview,
		onspot,
		cover,
		consented = $bindable(untrack(() => hasAcceptedConsent())),
		testid,
		onparkpick,
		onready,
		memoryKey,
	}: Props = $props();

	const prefersDark = typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;
	const reducedMotion =
		typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

	let container: HTMLDivElement | undefined = $state();
	let map: maplibregl.Map | null = null;
	let ready = false;
	let readerMoved = false;
	// Unlike readerMoved, never set by the opening itself (a kept view, a quiet fix).
	let touched = false;
	let stopResize: (() => void) | null = null;
	let markers: maplibregl.Marker[] = [];
	let place: ReaderPlace | null = null;
	/** Each marker's chip width and height, read once per layout (placing, a
	 *  resize, the icon font arriving) so a camera move only projects and
	 *  writes. */
	let chipWidths: number[] = [];
	let chipHeights: number[] = [];

	function span(className: string, text?: string): HTMLSpanElement {
		const el = document.createElement('span');
		el.className = className;
		if (text !== undefined) el.textContent = text;
		return el;
	}

	/** The stem and the dot under a chip; the dot marks the exact point. */
	function foot(dotClass: string): HTMLSpanElement[] {
		const stem = span('park-marker-stem');
		const dot = span(`park-marker-dot ${dotClass}`);
		stem.setAttribute('aria-hidden', 'true');
		dot.setAttribute('aria-hidden', 'true');
		return [stem, dot];
	}

	function pill(p: ParkPin): HTMLAnchorElement {
		const a = document.createElement('a');
		a.className = 'park-marker park-pin';
		a.href = p.href;
		a.dataset.testid = 'parks-map-pin';
		const chip = span('park-marker-chip park-pin-chip');
		let label = p.name;
		if (p.count == null) {
			chip.append(span('park-pin-name', p.name));
		} else {
			const courses = m('parks.courseCount', { n: p.count });
			label = m('parks.markerLabel', { park: p.name, count: courses });
			chip.append(span('park-pin-name', p.name), span('park-pin-count', courses));
		}
		if (p.done) {
			label = m('collections.markerDone', { label });
			const done = span('material-symbols park-pin-done', 'check_circle');
			done.setAttribute('aria-hidden', 'true');
			done.dataset.testid = 'parks-map-pin-done';
			chip.prepend(done);
		}
		a.setAttribute('aria-label', label);
		a.append(chip, ...foot('park-marker-dot-park'));
		if (onparkpick) {
			a.addEventListener('click', (e) => {
				if (e.metaKey || e.ctrlKey || e.shiftKey || e.button !== 0) return;
				e.preventDefault();
				onparkpick(p.id);
			});
		}
		return a;
	}

	function rootFontPx(): number {
		return parseFloat(getComputedStyle(document.documentElement).fontSize) || 16;
	}

	/** The map as `fitView` frames it: room for a marker's chip above its
	 *  point and half a chip each side, inside whatever covers the map. */
	function fitFrame(minZoom: number, maxZoom: number): FitFrame | null {
		if (!map) return null;
		const el = map.getContainer();
		const box = markerBox(rootFontPx());
		const covered = cover?.() ?? { top: 0, bottom: 0 };
		const side = box.chipWidth / 2 + EDGE_MARGIN;
		return {
			width: el.clientWidth,
			height: el.clientHeight,
			padding: {
				top: covered.top + box.height + EDGE_MARGIN,
				right: side,
				bottom: covered.bottom + 2 * EDGE_MARGIN,
				left: side,
			},
			tileSize: TILE_SIZE,
			minZoom,
			maxZoom,
		};
	}

	function show(camera: { center: LatLng; zoom: number }) {
		if (!map) return;
		readerMoved = true;
		touched = true;
		map.easeTo({
			center: [camera.center.lng, camera.center.lat],
			zoom: camera.zoom,
			duration: reducedMotion ? 0 : 600,
		});
	}

	/** A group's tap: exactly its parks, at least one zoom step closer. */
	function groupCamera(members: ParkPin[]) {
		if (!map) return null;
		const frame = fitFrame(Math.min(map.getZoom() + 1, UNGROUP_ZOOM), UNGROUP_ZOOM);
		return frame
			? fitView(
					members.map((p) => p.point),
					frame,
				)
			: null;
	}

	function groupButton(members: ParkPin[], group: PlaceGroup): HTMLButtonElement {
		const n = members.length;
		const b = document.createElement('button');
		b.type = 'button';
		b.className = 'park-marker park-group';
		b.dataset.testid = 'parks-map-group';
		b.dataset.level = group.level;
		const place = placeName(group.level, group.key);
		// Parks on one spot cannot part by zooming, so their tap lists them.
		const spot = groupCamera(members) === null;
		const label = spot
			? m('parks.mapGroupListLabel', { n })
			: place
				? m('parks.mapPlaceGroupLabel', { n, place })
				: m('parks.mapGroupLabel', { n });
		b.setAttribute('aria-label', label);
		b.title = label;
		// A count bubble rather than a named pill: a pill as wide as a park's
		// name let only two markers across a phone, so neighbouring states
		// merged and their parks went unmarked (issue #1556). The place is in
		// the label and in the sheet.
		const chip = span('park-marker-chip park-group-chip');
		chip.append(span('park-group-count', String(n)));
		b.append(chip, ...foot('park-marker-dot-group'));
		b.addEventListener('click', () => {
			// The reader's own move: a list the sheet was holding gives way.
			gestured = true;
			const camera = groupCamera(members);
			if (camera) show(camera);
			else onspot?.(members.map((p) => p.id));
		});
		return b;
	}

	const chipOf = (marker: maplibregl.Marker) => marker.getElement().firstElementChild as HTMLElement | null;

	/** Reads every chip's width and height in one pass, before any chip is
	 *  written; the height sets how near its end the stem may sit. */
	function measureChips() {
		chipWidths = markers.map((marker) => chipOf(marker)?.offsetWidth ?? 0);
		chipHeights = markers.map((marker) => chipOf(marker)?.offsetHeight ?? 0);
	}

	/** Slides each chip in from the map's side edges (decisions § 2663). Runs
	 *  on every camera move, so it reads no layout: widths come from
	 *  measureChips and positions from the map's own projection. */
	function clampChips() {
		if (!map) return;
		const width = map.getContainer().clientWidth;
		const shifts = markers.map((marker, i) => {
			const w = chipWidths[i] ?? 0;
			const inset = stemInset(chipHeights[i] ?? 0);
			return chipEdgeShift(map!.project(marker.getLngLat()).x, w, width, EDGE_MARGIN, w / 2 - inset);
		});
		markers.forEach((marker, i) => {
			const chip = chipOf(marker);
			if (chip) chip.style.translate = shifts[i] === 0 ? '' : `${shifts[i]}px 0`;
		});
	}

	function relayoutChips() {
		measureChips();
		clampChips();
	}

	function placePins() {
		for (const marker of markers) marker.remove();
		markers = [];
		chipWidths = [];
		chipHeights = [];
		if (!map) return;
		// Grouped where the markers will be drawn once slid in from the edges,
		// with boxes sized from the reader's text size (decisions § 2663).
		const box = markerBox(rootFontPx());
		const width = map.getContainer().clientWidth;
		const inset = stemInset(box.chipHeight);
		const groups: PlaceGroup[] =
			map.getZoom() >= UNGROUP_ZOOM
				? parks.map((_, i) => ({ level: 'park', key: null, members: [i], anchor: i }))
				: groupByPlace(
						parks.map((p) => ({
							id: p.id,
							name: p.name,
							regionCode: p.regionCode,
							courses: p.count,
							at: map!.project([p.point.lng, p.point.lat]),
						})),
						box,
						(x, w) => {
							const chip = w - MARKER_SIZES.airPx;
							return chipEdgeShift(x, chip, width, EDGE_MARGIN, chip / 2 - inset);
						},
					);
		for (const g of groups) {
			const members = g.members.map((i) => parks[i]);
			const at = parks[g.anchor];
			const element = members.length === 1 ? pill(at) : groupButton(members, g);
			markers.push(new maplibregl.Marker({ element, anchor: 'bottom' }).setLngLat([at.point.lng, at.point.lat]).addTo(map));
		}
		relayoutChips();
		// The first measure can run before the icon font has loaded, when the
		// crowd chip's glyph is still the word "zoom_in"; measure again once it has.
		const placed = markers;
		void document.fonts.ready.then(() => {
			if (markers === placed) relayoutChips();
		});
	}

	function frame(animate: boolean, points: LatLng[] = parks.map((p) => p.point)) {
		if (!map || points.length === 0) return;
		const box = map.getContainer();
		if (box.clientWidth === 0 || box.clientHeight === 0) return;
		let w = Infinity;
		let s = Infinity;
		let e = -Infinity;
		let n = -Infinity;
		for (const p of points) {
			w = Math.min(w, p.lng);
			e = Math.max(e, p.lng);
			s = Math.min(s, p.lat);
			n = Math.max(n, p.lat);
		}
		const pad = Math.max(24, Math.min(80, Math.round(Math.min(box.clientWidth, box.clientHeight) / 6)));
		const covered = cover?.() ?? { top: 0, bottom: 0 };
		// On a short map the covers give way first, so the parks still fit.
		const room = Math.max(0, box.clientHeight - 2 * pad - 48);
		const extra = covered.top + covered.bottom;
		const k = extra > room ? room / extra : 1;
		map.fitBounds(
			[
				[w, s],
				[e, n],
			],
			{
				padding: { top: pad + covered.top * k, bottom: pad + covered.bottom * k, left: pad, right: pad },
				maxZoom: 12,
				duration: animate && !reducedMotion ? 600 : 0,
			},
		);
	}

	// Whether the reader has moved the map since the last report.
	let gestured = false;

	function report() {
		if (!map || !onview) return;
		const b = map.getBounds();
		const byReader = gestured;
		gestured = false;
		onview({ south: b.getSouth(), west: b.getWest(), north: b.getNorth(), east: b.getEast() }, byReader);
	}

	/** Fits the map to some parks (a list row's state); one spot is centred. */
	export function fitParks(points: LatLng[]) {
		if (!map || points.length === 0) return;
		const frame = fitFrame(0, ROW_FIT_MAX_ZOOM);
		const camera = frame ? fitView(points, frame) : null;
		show(camera ?? { center: points[0], zoom: Math.max(map.getZoom(), ROW_FIT_MAX_ZOOM - 2) });
	}

	/** Centres the map on one thing the reader picked, close enough to see it. */
	export function focus(point: LatLng, zoom = 14) {
		if (!map) return;
		readerMoved = true;
		touched = true;
		gestured = true;
		map.flyTo({ center: [point.lng, point.lat], zoom: Math.max(map.getZoom(), zoom), duration: reducedMotion ? 0 : 800 });
	}

	/** Marks the reader's place, with its accuracy ring, above the pins and
	 *  under a focused one; a later fix moves it. */
	export function showReaderPlace(fix: ReaderFix) {
		if (!map) return;
		if (!place) {
			const element = readerPlaceElement();
			element.style.zIndex = '1';
			place = readerPlace(map, new maplibregl.Marker({ element }).setLngLat([fix.lng, fix.lat]).addTo(map));
		}
		place.show(fix);
	}

	/** One zoom step in or out, for a browse page's own + / − buttons. */
	// A tap during the previous step's ease adds to where that step is going,
	// not to the zoom it has reached so far, so two quick taps are two steps.
	let zoomTarget: number | null = null;
	export function zoomBy(delta: number) {
		if (!map) return;
		readerMoved = true;
		touched = true;
		gestured = true;
		const from = zoomTarget !== null && map.isMoving() ? zoomTarget : map.getZoom();
		zoomTarget = Math.min(map.getMaxZoom(), Math.max(map.getMinZoom(), from + delta));
		map.easeTo({ zoom: zoomTarget, duration: reducedMotion ? 0 : 300 });
	}

	/** Frames a box ([[west, south], [east, north]]), as close as street level. */
	export function fitBox(box: [[number, number], [number, number]]) {
		if (!map) return;
		readerMoved = true;
		touched = true;
		gestured = true;
		map.fitBounds(box, { padding: 48, maxZoom: 14, duration: reducedMotion ? 0 : 800 });
	}

	/** Whether the reader has moved the map, by a gesture or a control. */
	export function readerTouched(): boolean {
		return touched;
	}

	/** Opens on what a search handed to the page names (`searchOpening`):
	 *  several are framed, one is centred at `pickZoom`. No later kept view,
	 *  quiet fix or frame round the parks moves the map again. */
	export function openOn(points: LatLng[], pickZoom: number) {
		if (!map || points.length === 0) return;
		readerMoved = true;
		if (points.length === 1) map.jumpTo({ center: [points[0].lng, points[0].lat], zoom: pickZoom });
		else frame(false, points);
	}

	/** Where the map looks now, for a link that opens another map there. */
	export function camera(): { lat: number; lng: number; zoom: number } | null {
		if (!map) return null;
		const c = map.getCenter();
		return { lat: c.lat, lng: c.lng, zoom: map.getZoom() };
	}

	/** Centres the map on a place the reader asked for (Near me). */
	export function showPlace(point: LatLng) {
		if (!map) return;
		readerMoved = true;
		touched = true;
		gestured = true;
		map.flyTo({ center: [point.lng, point.lat], zoom: 9, duration: reducedMotion ? 0 : 800 });
	}

	$effect(() => {
		if (!consented || !container || map) return;
		const kept = memoryKey ? loadMapView(memoryKey) : null;
		const opening = openCamera({ remembered: kept !== null, locationGranted: false });
		map = new maplibregl.Map({
			container,
			style: mapStyleUrl(PUBLIC_MAPTILER_KEY, prefersDark),
			center: kept ? [kept.lng, kept.lat] : [-78, 38],
			zoom: kept ? kept.zoom : 4,
		});
		// A browse map's zoom buttons are the template's own control stack.
		if (!memoryKey) map.addControl(new maplibregl.NavigationControl({ showCompass: false }), 'bottom-right');
		if (opening === 'remembered') readerMoved = true;
		else if (memoryKey) {
			// Location is only read when already granted, so opening never asks;
			// it wins over the frame unless the reader has moved the map.
			void quietFix().then((at) => {
				if (!at || !map || readerMoved) return;
				readerMoved = true;
				map.jumpTo({ center: [at.lng, at.lat], zoom: 12 });
			});
		}
		if (memoryKey) {
			const key = memoryKey;
			map.on('moveend', () => {
				if (!map) return;
				const c = map.getCenter();
				saveMapView(key, { lat: c.lat, lng: c.lng, zoom: map.getZoom() });
			});
		}
		stopResize = watchMapResize(container, map);
		lockNorthUp(map);
		for (const kind of ['dragstart', 'zoomstart', 'rotatestart', 'pitchstart'] as const) {
			map.on(kind, (e: { originalEvent?: Event }) => {
				if (e.originalEvent) {
					readerMoved = true;
					touched = true;
					gestured = true;
				}
			});
		}
		map.on('resize', () => {
			if (!readerMoved) frame(false);
			relayoutChips();
		});
		map.on('move', clampChips);
		map.on('moveend', report);
		map.on('zoomend', () => {
			if (ready) placePins();
		});
		map.on('load', () => {
			ready = true;
			placePins();
			if (!readerMoved) frame(false);
			report();
			if (map) onready?.(map);
		});
	});

	$effect(() => {
		void parks;
		untrack(() => {
			if (!ready) return;
			placePins();
			if (!readerMoved) frame(true);
			report();
		});
	});

	onDestroy(() => {
		stopResize?.();
		for (const marker of markers) marker.remove();
		place?.remove();
		map?.remove();
	});
</script>

{#if consented}
	<div class="parks-map" bind:this={container} role="region" aria-label={label} data-testid={testid}></div>
{:else}
	<!-- audit/cookie-consent: MapTiler logs the requester IP per tile fetch, so
	     the map waits for consent or an explicit "Load map", as RunMap does. -->
	<div class="parks-map-consent" data-testid={testid ? `${testid}-consent` : undefined}>
		<p>
			{m('runMap.consentPrefix')}<strong>MapTiler</strong>{m('runMap.consentMiddle')}<strong>{m('runMap.loadMap')}</strong>{m('runMap.consentBeforeLink')}<a href="/cookie-notice">{m('runMap.cookieNotice')}</a>{m('runMap.consentSuffix')}
		</p>
		<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocusToMap(() => (consented = true), () => container)}>
			{m('runMap.loadMap')}
		</button>
	</div>
{/if}

<style>
	.parks-map {
		width: 100%;
		height: 100%;
	}
	.parks-map-consent {
		display: flex;
		flex-direction: column;
		align-items: flex-start;
		justify-content: center;
		gap: var(--space-sm);
		height: 100%;
		box-sizing: border-box;
		padding: var(--space-xl) var(--space-md);
		background: var(--color-bg-secondary);
	}
	.parks-map-consent p {
		margin: 0;
		max-width: var(--page-measure);
	}
	/* Design B (decisions § 2663, issue #1508): one chip family. A marker is
	   a column of chip, stem and dot, anchored bottom-centre on its point. */
	:global(.park-marker) {
		display: flex;
		flex-direction: column;
		align-items: center;
		padding: 0;
		border: 0;
		background: none;
		color: var(--color-text);
		font: inherit;
		text-decoration: none;
		cursor: pointer;
	}
	:global(.park-marker:focus-visible) {
		outline: none;
		z-index: 2;
	}
	:global(.park-marker-chip) {
		display: inline-flex;
		align-items: center;
		box-sizing: border-box;
		min-height: var(--tap-target-min);
		padding-block: var(--space-xs);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-pill);
		background: var(--color-surface);
		box-shadow: var(--shadow-md);
		font-size: 0.875rem;
		font-weight: 700;
		letter-spacing: -0.01em;
		line-height: 1.2;
		white-space: nowrap;
	}
	:global(.park-marker:hover .park-marker-chip) {
		border-color: var(--color-primary);
	}
	:global(.park-marker:focus-visible .park-marker-chip) {
		box-shadow:
			0 0 0 2px var(--color-surface),
			0 0 0 4px var(--color-primary);
	}
	:global(.park-marker:active .park-marker-chip) {
		scale: 0.97;
	}
	@media (prefers-reduced-motion: no-preference) {
		:global(.park-marker-chip) {
			transition: scale var(--transition-fast);
		}
	}
	:global(.park-marker-stem) {
		width: 2px;
		height: var(--space-sm);
		background: color-mix(in srgb, var(--color-text) 28%, transparent);
	}
	:global(.park-marker-dot) {
		box-sizing: border-box;
		width: 10px;
		height: 10px;
		border: 2px solid var(--color-surface);
		border-radius: var(--radius-pill);
		box-shadow: var(--shadow-sm);
	}
	:global(.park-marker-dot-park) {
		background: var(--color-success-strong);
	}
	:global(.park-marker-dot-group) {
		background: var(--color-primary);
	}
	:global(.park-pin-chip) {
		gap: var(--space-sm);
		max-width: 10.5rem;
		padding-inline: 0.875rem 0.375rem;
	}
	:global(.park-pin-name) {
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	:global(.park-pin-done) {
		flex-shrink: 0;
		font-size: 1.1rem;
		color: var(--color-success-text);
	}
	:global(.park-pin-count) {
		display: inline-flex;
		align-items: center;
		flex-shrink: 0;
		height: 1.875rem;
		padding-inline: 0.625rem;
		border-radius: var(--radius-pill);
		background: var(--color-success-light);
		color: var(--color-success-text);
		font-size: 0.75rem;
		font-weight: 800;
		letter-spacing: 0;
		font-variant-numeric: tabular-nums;
	}
	:global(.park-group-chip) {
		justify-content: center;
		min-width: 48px;
		padding-inline: 0.25rem;
	}
	:global(.park-group-count) {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		flex-shrink: 0;
		min-width: 2rem;
		height: 2rem;
		padding-inline: var(--space-xs);
		box-sizing: border-box;
		border-radius: var(--radius-pill);
		background: var(--color-primary);
		color: var(--color-on-primary);
		font-weight: 800;
		font-variant-numeric: tabular-nums;
	}
</style>
