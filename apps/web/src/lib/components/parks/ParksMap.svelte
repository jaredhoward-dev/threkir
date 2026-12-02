<script lang="ts">
	// Every park on one map (decisions § 2612): a marker per park, a link to
	// the park. Each marker is a chip (name and "N courses") over a stem and a
	// dot on the park's point (design B, decisions § 2663). The markers are
	// real links in the DOM, so a keyboard, a screen reader and a crawler
	// reach every park the map shows whole. Where chips would overlap at the
	// current zoom, one "N parks" marker stands for the crowd and zooms in on
	// it (groupOverlapping); parks with more courses are placed first, so they
	// keep their own chip. A chip near the map's edge slides in to stay whole
	// while its dot stays on the point (chipEdgeShift). The camera frames the
	// parks shown until the reader moves the map; every settled view reports
	// its bounds so the page can count the parks in it.
	import { onDestroy, untrack } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import maplibregl from '#lib/routes/maplibre.ts';
	import 'maplibre-gl/dist/maplibre-gl.css';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	import { mapStyleUrlFromEnv as mapStyleUrl } from '#lib/routes/map-style.svelte.ts';
	import { watchMapResize } from '#lib/routes/map_resize.ts';
	import { hasAcceptedConsent } from '#lib/settings/consent.svelte.ts';
	import { groupOverlapping, type LatLng, type MapBounds } from '#lib/parks/park_map.ts';
	import { chipEdgeShift, clampedCentres, markerBox, stemInset } from '#lib/parks/map_marker_clamp.ts';

	const PUBLIC_MAPTILER_KEY = PUBLIC_MAPTILER_KEY_ENV ?? '';

	/** How close a chip may come to the map's side edges. */
	const EDGE_MARGIN = 8;
	/** From this zoom up every park gets its own pill: a crowd's button zooms
	 *  to here at most, so it always parts. */
	const UNGROUP_ZOOM = 14;

	export interface ParkPin {
		id: string;
		href: string;
		name: string;
		/** Null until the courses are read, or when that read failed. */
		count: number | null;
		point: LatLng;
	}

	interface Props {
		parks: ParkPin[];
		label: string;
		onview?: (bounds: MapBounds) => void;
		consented?: boolean;
		testid?: string;
	}

	let { parks, label, onview, consented = $bindable(untrack(() => hasAcceptedConsent())), testid }: Props = $props();

	const prefersDark = typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;
	const reducedMotion =
		typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

	let container: HTMLDivElement | undefined = $state();
	let map: maplibregl.Map | null = null;
	let ready = false;
	let readerMoved = false;
	let stopResize: (() => void) | null = null;
	let markers: maplibregl.Marker[] = [];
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
		if (p.count == null) {
			a.setAttribute('aria-label', p.name);
			chip.append(span('park-pin-name', p.name));
		} else {
			const courses = m('parks.courseCount', { n: p.count });
			a.setAttribute('aria-label', m('parks.markerLabel', { park: p.name, count: courses }));
			chip.append(span('park-pin-name', p.name), span('park-pin-count', courses));
		}
		a.append(chip, ...foot('park-marker-dot-park'));
		return a;
	}

	function groupButton(members: ParkPin[]): HTMLButtonElement {
		const b = document.createElement('button');
		b.type = 'button';
		b.className = 'park-marker park-group';
		b.dataset.testid = 'parks-map-group';
		b.setAttribute('aria-label', m('parks.mapGroupLabel', { n: members.length }));
		const chip = span('park-marker-chip park-group-chip');
		const glyph = span('material-symbols park-group-zoom', 'zoom_in');
		glyph.setAttribute('aria-hidden', 'true');
		chip.append(
			span('park-group-count', String(members.length)),
			span('park-group-noun', m('parks.mapGroupNoun', { n: members.length })),
			glyph,
		);
		b.append(chip, ...foot('park-marker-dot-group'));
		b.addEventListener('click', () => {
			if (!map) return;
			readerMoved = true;
			const lngs = members.map((p) => p.point.lng);
			const lats = members.map((p) => p.point.lat);
			map.fitBounds(
				[
					[Math.min(...lngs), Math.min(...lats)],
					[Math.max(...lngs), Math.max(...lats)],
				],
				{ padding: 72, maxZoom: UNGROUP_ZOOM, duration: reducedMotion ? 0 : 600 },
			);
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
		const ordered = [...parks].sort((a, b) => (b.count ?? 0) - (a.count ?? 0) || a.name.localeCompare(b.name));
		// Grouped on where the chips will be once slid in from the edges, with
		// boxes sized from the reader's text size (decisions § 2663).
		const box = markerBox(parseFloat(getComputedStyle(document.documentElement).fontSize) || 16);
		const groups =
			map.getZoom() >= UNGROUP_ZOOM
				? ordered.map((_, i) => [i])
				: groupOverlapping(
						clampedCentres(
							ordered.map((p) => map!.project([p.point.lng, p.point.lat])),
							box.chipWidth,
							map.getContainer().clientWidth,
							EDGE_MARGIN,
							stemInset(box.chipHeight),
						),
						box,
					);
		for (const g of groups) {
			const members = g.map((i) => ordered[i]);
			const element = members.length === 1 ? pill(members[0]) : groupButton(members);
			const lng = members.reduce((sum, p) => sum + p.point.lng, 0) / members.length;
			const lat = members.reduce((sum, p) => sum + p.point.lat, 0) / members.length;
			markers.push(new maplibregl.Marker({ element, anchor: 'bottom' }).setLngLat([lng, lat]).addTo(map));
		}
		relayoutChips();
		// The first measure can run before the icon font has loaded, when the
		// crowd chip's glyph is still the word "zoom_in"; measure again once it has.
		const placed = markers;
		void document.fonts.ready.then(() => {
			if (markers === placed) relayoutChips();
		});
	}

	function frame(animate: boolean) {
		if (!map || parks.length === 0) return;
		const box = map.getContainer();
		if (box.clientWidth === 0 || box.clientHeight === 0) return;
		let w = Infinity;
		let s = Infinity;
		let e = -Infinity;
		let n = -Infinity;
		for (const p of parks) {
			w = Math.min(w, p.point.lng);
			e = Math.max(e, p.point.lng);
			s = Math.min(s, p.point.lat);
			n = Math.max(n, p.point.lat);
		}
		const pad = Math.max(24, Math.min(80, Math.round(Math.min(box.clientWidth, box.clientHeight) / 6)));
		map.fitBounds(
			[
				[w, s],
				[e, n],
			],
			{ padding: pad, maxZoom: 12, duration: animate && !reducedMotion ? 600 : 0 },
		);
	}

	function report() {
		if (!map || !onview) return;
		const b = map.getBounds();
		onview({ south: b.getSouth(), west: b.getWest(), north: b.getNorth(), east: b.getEast() });
	}

	/** Centres the map on a place the reader asked for (Near me). */
	export function showPlace(point: LatLng) {
		if (!map) return;
		readerMoved = true;
		map.flyTo({ center: [point.lng, point.lat], zoom: 9, duration: reducedMotion ? 0 : 800 });
	}

	$effect(() => {
		if (!consented || !container || map) return;
		map = new maplibregl.Map({
			container,
			style: mapStyleUrl(PUBLIC_MAPTILER_KEY, prefersDark),
			center: [-78, 38],
			zoom: 4,
		});
		map.addControl(new maplibregl.NavigationControl({ showCompass: false }), 'bottom-right');
		stopResize = watchMapResize(container, map);
		for (const kind of ['dragstart', 'zoomstart', 'rotatestart', 'pitchstart'] as const) {
			map.on(kind, (e: { originalEvent?: Event }) => {
				if (e.originalEvent) readerMoved = true;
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
			frame(false);
			report();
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
		<button type="button" class="btn btn-secondary btn-sm" onclick={() => (consented = true)}>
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
		gap: 0.625rem;
		padding-inline: 0.375rem var(--space-md);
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
	:global(.park-group-zoom) {
		color: var(--color-text-tertiary);
		font-size: 1rem;
	}
</style>
