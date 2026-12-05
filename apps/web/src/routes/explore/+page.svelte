<script lang="ts">
	import { onDestroy, onMount } from 'svelte';
	import { page } from '$app/state';
	import { goto, pushState, replaceState } from '$app/navigation';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { routeSurfaceLabel } from '#lib/i18n/enum_labels.svelte.ts';
	import MapBrowsePage from '#lib/components/MapBrowsePage.svelte';
	import type { MapLayerOption } from '#lib/components/MapLayersSection.svelte';
	import ParksMap, { type ParkPin } from '#lib/components/parks/ParksMap.svelte';
	import {
		fetchAllParkCourses,
		fetchDiscoverableRoutesInBbox,
		fetchGlobalSegmentSummaries,
		fetchHeatmapPoints,
		fetchParks,
		fetchUpcomingRacesInBbox,
		type DiscoverableRoutePin,
		type GlobalSegmentSummary,
		type Park,
		type ParkCourseSummary,
		type UpcomingRacePin,
	} from '#lib/core/data.ts';
	import { ParkCourseRouteLookup } from '#lib/parks/park_course_routes.svelte.ts';
	import { parkMarkerPoint, coursePreviewExtent, pointInView, type MapBounds } from '#lib/parks/park_map.ts';
	import { regionName, regionSlug } from '#lib/parks/park_courses.ts';
	import { parkSearchMatches, parkSearchTerms } from '#lib/parks/any_time_courses.ts';
	import { fold } from '#lib/segments/catalogue_browse.ts';
	import { filterViewport, type DistanceBucket, type ExplorePin, type ExploreSort } from '#lib/routes/explore_viewport.ts';
	import { basemapIsDarkFromEnv } from '#lib/routes/map-style.svelte.ts';
	import { mapLayerColour } from '#lib/routes/basemap_contrast.ts';
	import { haversineMetres } from '#lib/geo/haversine.ts';
	import { formatDistance, getUnit } from '#lib/format/units.svelte.ts';
	import { formatDate } from '#lib/format/time.ts';
	import {
		browseHref,
		DEFAULT_LAYERS,
		filtersBadgeCount,
		layerSummary,
		locateAction,
		parseFacets,
		parseLayers,
		parseSort,
		sheetState,
		type MapFacets,
		type LocatePermission,
		type MapLayerId,
	} from '#lib/explore/map_browse.ts';
	import { ExploreOverlays, type OverlayHit, type PinLayer } from '#lib/explore/explore_overlays.ts';

	// Explore (issue #1558, owner decision 2026-12-05): one map with layers on
	// the shared MapBrowsePage template. Routes, Park courses, Races, Segments
	// and Heat are switches in Filters; the URL carries the layers, the facets,
	// the search and the list, so back, forward and a shared link reopen the
	// same map. Park courses are the parks map's own markers (grouped by
	// place, count bubbles); the rest are drawn over the same map. A park
	// course is a park marker, never an anonymous route: an official route
	// that is a park course's route (`park_courses.route_id`) is left out of
	// the Routes layer, and a catalogue segment that is a park course out of
	// Segments.

	const PUBLIC_MAPTILER_KEY = PUBLIC_MAPTILER_KEY_ENV ?? '';
	const MEMORY_KEY = 'explore_map_last_view';
	const prefersDark = typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;
	const dark = basemapIsDarkFromEnv(PUBLIC_MAPTILER_KEY, prefersDark);

	const on = $derived(parseLayers(page.url.searchParams.get('show')));
	const narrowed = $derived(parseFacets(page.url.searchParams));
	const listOpen = $derived(page.url.searchParams.get('view') === 'list');
	const sort = $derived(parseSort(page.url.searchParams.get('sort')));
	let query = $state(page.url.searchParams.get('q') ?? '');
	let filtersOpen = $state(false);

	const layerLabel: Record<MapLayerId, () => string> = {
		routes: () => m('explore.layerRoutes'),
		parks: () => m('explore.layerParks'),
		races: () => m('explore.layerRaces'),
		segments: () => m('explore.layerSegments'),
		heat: () => m('explore.layerHeat'),
	};
	const layerOptions = $derived<MapLayerOption[]>([
		{ id: 'routes', label: layerLabel.routes(), note: m('explore.layerRoutesNote'), colour: mapLayerColour('routes', dark) },
		{ id: 'parks', label: layerLabel.parks(), note: m('explore.layerParksNote'), colour: mapLayerColour('parks', dark) },
		{ id: 'races', label: layerLabel.races(), note: m('explore.layerRacesNote'), colour: mapLayerColour('races', dark) },
		{ id: 'segments', label: layerLabel.segments(), note: m('explore.layerSegmentsNote'), colour: mapLayerColour('segments', dark) },
		{ id: 'heat', label: layerLabel.heat(), note: m('explore.layerHeatNote'), colour: mapLayerColour('heat', dark) },
	]);

	function go(next: { layers?: MapLayerId[]; facets?: Partial<MapFacets>; list?: boolean; sort?: ExploreSort }, push = false) {
		const href = browseHref('/explore', page.url.searchParams, {
			layers: next.layers ?? on,
			facets: { ...narrowed, ...next.facets },
			query,
			list: next.list ?? listOpen,
			sort: next.sort ?? sort,
		});
		void goto(href, { replaceState: !push, keepFocus: true, noScroll: true });
	}

	let queryTimer: ReturnType<typeof setTimeout> | undefined;
	$effect(() => {
		const q = query;
		clearTimeout(queryTimer);
		queryTimer = setTimeout(() => {
			if ((page.url.searchParams.get('q') ?? '') !== q.trim()) go({});
		}, 300);
		return () => clearTimeout(queryTimer);
	});
	const terms = $derived(parkSearchTerms(query));
	const named = (name: string) => terms.length === 0 || terms.every((t) => fold(name).includes(t));

	// --- Data ---------------------------------------------------------------

	let parks = $state<Park[]>([]);
	let courses = $state<ParkCourseSummary[]>([]);
	let coursesKnown = $state(false);
	let segments = $state<GlobalSegmentSummary[]>([]);
	let routes = $state<DiscoverableRoutePin[]>([]);
	let races = $state<UpcomingRacePin[]>([]);
	let heat = $state<{ id: string; lat: number; lng: number }[]>([]);
	let loading = $state(true);
	let failed = $state(false);
	const parkRoutes = new ParkCourseRouteLookup();

	let view = $state<MapBounds | null>(null);
	let mapRef: ReturnType<typeof ParksMap> | undefined = $state();
	let overlays = $state<ExploreOverlays | null>(null);

	async function loadCatalogues() {
		failed = false;
		const [p, c, s] = await Promise.allSettled([fetchParks(), fetchAllParkCourses(), fetchGlobalSegmentSummaries()]);
		if (p.status === 'fulfilled') parks = p.value;
		if (c.status === 'fulfilled') {
			courses = c.value;
			coursesKnown = true;
		}
		if (s.status === 'fulfilled') segments = s.value;
		if (p.status === 'rejected' || s.status === 'rejected') failed = true;
		loading = false;
	}

	let viewTimer: ReturnType<typeof setTimeout> | undefined;
	let viewGen = 0;
	async function loadView(b: MapBounds, layers: readonly MapLayerId[]) {
		const gen = ++viewGen;
		const bbox = { minLng: b.west, minLat: b.south, maxLng: b.east, maxLat: b.north };
		let viewFailed = false;
		const jobs: Promise<unknown>[] = [];
		function guard<T>(job: Promise<T>, take: (v: T) => void) {
			jobs.push(
				job.then(
					(v) => {
						if (gen === viewGen) take(v);
					},
					() => {
						viewFailed = true;
					},
				),
			);
		}
		if (layers.includes('routes'))
			guard(fetchDiscoverableRoutesInBbox({ ...bbox, limit: 200 }), (v) => {
				routes = v;
				void parkRoutes.check(v.filter((r) => r.is_official).map((r) => r.id));
			});
		if (layers.includes('races')) guard(fetchUpcomingRacesInBbox(bbox), (v) => (races = v));
		if (layers.includes('heat'))
			guard(fetchHeatmapPoints(bbox), (v) => (heat = v.map((p) => ({ id: '', lat: p.lat, lng: p.lng }))));
		await Promise.all(jobs);
		if (gen === viewGen) failed = viewFailed;
	}

	$effect(() => {
		const b = view;
		const layers = on;
		if (!b) return;
		clearTimeout(viewTimer);
		viewTimer = setTimeout(() => void loadView(b, layers), 250);
		return () => clearTimeout(viewTimer);
	});

	onMount(() => void loadCatalogues());
	onDestroy(() => {
		clearTimeout(viewTimer);
		clearTimeout(queryTimer);
	});

	// --- What the layers show -------------------------------------------------

	const parkCourseSegments = $derived(new Set(courses.map((c) => c.segment.id)));
	const coursesByPark = $derived.by(() => {
		const out = new Map<string, ParkCourseSummary[]>();
		for (const c of courses) out.set(c.park_id, [...(out.get(c.park_id) ?? []), c]);
		return out;
	});

	const parkPins = $derived.by<ParkPin[]>(() => {
		if (!on.includes('parks')) return [];
		const out: ParkPin[] = [];
		for (const p of parks) {
			const own = coursesByPark.get(p.id) ?? [];
			const matches =
				terms.length === 0 ||
				parkSearchMatches(terms, { parkName: p.name, regionCode: p.region_code }) ||
				own.some((c) => parkSearchMatches(terms, { courseName: c.segment.name, parkName: p.name, regionCode: p.region_code }));
			if (!matches) continue;
			const point = parkMarkerPoint(
				{ lat: p.centroid_lat, lng: p.centroid_lng },
				own.map((c) => coursePreviewExtent(c.segment.preview)),
			);
			if (!point) continue;
			out.push({
				id: p.id,
				href: `/parks/${regionSlug(p.region_code)}/${p.slug}`,
				name: p.name,
				regionCode: p.region_code,
				count: coursesKnown ? own.length : null,
				point,
			});
		}
		return out;
	});

	interface Item {
		layer: Exclude<MapLayerId, 'heat'>;
		id: string;
		name: string;
		meta: string;
		href: string;
		lat: number;
		lng: number;
		line?: [number, number][];
	}

	function narrow(pin: ExplorePin): boolean {
		return filterViewport([pin], { ...narrowed, unit: getUnit(), featuredOnly: false }).length === 1;
	}

	const routeItems = $derived.by<Item[]>(() => {
		if (!on.includes('routes')) return [];
		const out: Item[] = [];
		for (const r of routes) {
			if (r.is_official && (!parkRoutes.known(r.id) || parkRoutes.isParkCourse(r.id))) continue;
			if (!named(r.name)) continue;
			const pin = { id: r.id, name: r.name, lat: r.lat, lng: r.lng, distanceM: r.distance_m, surface: r.surface, featured: r.is_featured, runCount: r.run_count };
			if (!narrow(pin)) continue;
			out.push({
				layer: 'routes',
				id: r.id,
				name: r.name,
				meta: `${formatDistance(r.distance_m)} · ${routeSurfaceLabel(r.surface)}`,
				href: `/routes/${r.id}`,
				lat: r.lat,
				lng: r.lng,
			});
		}
		return out;
	});

	const raceItems = $derived.by<Item[]>(() =>
		on.includes('races')
			? races
					.filter((r) => named(r.name))
					.map((r) => ({
						layer: 'races' as const,
						id: r.id,
						name: r.name,
						meta: [formatDate(r.race_date), r.distance_m ? formatDistance(r.distance_m) : null, r.location_label]
							.filter((s): s is string => !!s)
							.join(' · '),
						href: `/races/${r.id}`,
						lat: r.lat,
						lng: r.lng,
					}))
			: [],
	);

	const segmentItems = $derived.by<Item[]>(() => {
		if (!on.includes('segments')) return [];
		const out: Item[] = [];
		for (const s of segments) {
			const start = s.preview?.line[0];
			if (!start || parkCourseSegments.has(s.id) || !named(s.name)) continue;
			const pin = { id: s.id, name: s.name, lat: start.lat, lng: start.lng, distanceM: s.distance_m, surface: s.surface, featured: false, runCount: 0 };
			if (!narrow(pin)) continue;
			out.push({
				layer: 'segments',
				id: s.id,
				name: s.name,
				meta: `${formatDistance(s.distance_m)} · ${routeSurfaceLabel(s.surface)}`,
				href: `/segments/${s.id}`,
				lat: start.lat,
				lng: start.lng,
				line: (s.preview?.line ?? []).map((w) => [w.lng, w.lat] as [number, number]),
			});
		}
		return out;
	});

	const parkItems = $derived<Item[]>(
		parkPins.map((p) => ({
			layer: 'parks' as const,
			id: p.id,
			name: p.name,
			meta: [p.count != null ? m('parks.courseCount', { n: p.count }) : null, regionName(p.regionCode)]
				.filter((s): s is string => !!s)
				.join(' · '),
			href: p.href,
			lat: p.point.lat,
			lng: p.point.lng,
		})),
	);

	const allItems = $derived([...parkItems, ...routeItems, ...raceItems, ...segmentItems]);
	const center = $derived(view ? { lat: (view.south + view.north) / 2, lng: (view.west + view.east) / 2 } : null);
	const inView = $derived.by(() => {
		const b = view;
		const items = b ? allItems.filter((i) => pointInView(i, b)) : allItems;
		const c = center;
		return c
			? [...items].sort((a, z) => haversineMetres(c.lat, c.lng, a.lat, a.lng) - haversineMetres(c.lat, c.lng, z.lat, z.lng))
			: items;
	});
	const closest = $derived.by(() => {
		const c = center;
		if (!c || inView.length > 0) return null;
		let best: Item | null = null;
		let bestD = Infinity;
		for (const i of allItems) {
			const d = haversineMetres(c.lat, c.lng, i.lat, i.lng);
			if (d < bestD) {
				best = i;
				bestD = d;
			}
		}
		return best ? { item: best, distance: formatDistance(bestD) } : null;
	});

	$effect(() => {
		const o = overlays;
		if (!o) return;
		o.setPins('routes', routeItems, on.includes('routes'));
		o.setPins('races', raceItems, on.includes('races'));
		o.setPins('segments', segmentItems, on.includes('segments'));
		o.setHeat(heat, on.includes('heat'));
	});

	// --- Selection: pushed, so back closes the card before leaving ------------

	let pick = $state<Item[] | null>(null);
	const selected = $derived.by(() => {
		const key = page.state.exploreSel;
		if (!key) return null;
		const at = key.indexOf(':');
		const layer = key.slice(0, at);
		const id = key.slice(at + 1);
		return allItems.find((i) => i.layer === layer && i.id === id) ?? null;
	});

	$effect(() => {
		const o = overlays;
		const s = selected;
		if (!o) return;
		o.select(s && s.layer !== 'parks' ? { layer: s.layer as PinLayer, id: s.id } : null, s?.line ?? []);
	});

	function select(item: Item) {
		pick = null;
		const state = { ...page.state, exploreSel: `${item.layer}:${item.id}` };
		// One history entry per open card, so one back closes it.
		if (page.state.exploreSel) replaceState('', state);
		else pushState('', state);
	}

	function closeCard() {
		pick = null;
		if (page.state.exploreSel) history.back();
	}

	function onpick(hits: OverlayHit[]) {
		const items = hits
			.map((h) => allItems.find((i) => i.layer === h.layer && i.id === h.id))
			.filter((i): i is Item => !!i);
		if (items.length === 1) select(items[0]);
		else if (items.length > 1) pick = items;
		else if (page.state.exploreSel) closeCard();
		else pick = null;
	}

	function onspot(ids: string[]) {
		const items = parkItems.filter((p) => ids.includes(p.id));
		if (items.length === 1) select(items[0]);
		else pick = items;
	}

	// --- Locate ---------------------------------------------------------------

	let locating = $state(false);
	let note = $state<string | null>(null);

	async function permission(): Promise<LocatePermission> {
		if (typeof navigator === 'undefined' || !navigator.geolocation) return 'unsupported';
		try {
			const status = await navigator.permissions?.query({ name: 'geolocation' });
			return (status?.state as LocatePermission | undefined) ?? 'prompt';
		} catch {
			return 'prompt';
		}
	}

	async function locate() {
		note = null;
		const action = locateAction(await permission());
		if (action === 'refused') {
			note = m('mapBrowse.locationRefused');
			return;
		}
		if (action === 'unsupported') {
			note = m('mapBrowse.locationUnsupported');
			return;
		}
		locating = true;
		navigator.geolocation.getCurrentPosition(
			(pos) => {
				locating = false;
				mapRef?.focus({ lat: pos.coords.latitude, lng: pos.coords.longitude }, 12);
			},
			(err) => {
				locating = false;
				note = err.code === err.PERMISSION_DENIED ? m('mapBrowse.locationRefused') : m('mapBrowse.locationFailed');
			},
			{ enableHighAccuracy: false, maximumAge: 60_000, timeout: 10_000 },
		);
	}

	const sheet = $derived(
		pick
			? ('selected' as const)
			: sheetState({ selected: selected !== null, layersOn: on.length, failed, loading, inView: inView.length }),
	);
	const summary = $derived(layerSummary(on, (id) => layerLabel[id](), m('mapBrowse.nothingShown')));
	const announce = $derived(
		on.length === 0 ? m('mapBrowse.nothingShown') : `${m('mapBrowse.inView', { count: inView.length })} · ${summary}`,
	);

	const tagFor: Record<Item['layer'], () => string> = {
		routes: () => m('explore.tagRoute'),
		parks: () => m('explore.tagPark'),
		races: () => m('explore.tagRace'),
		segments: () => m('explore.tagSegment'),
	};
	const openFor: Record<Item['layer'], () => string> = {
		routes: () => m('explore.openRoute'),
		parks: () => m('explore.openPark'),
		races: () => m('explore.openRace'),
		segments: () => m('explore.openSegment'),
	};
	const distanceOptions = $derived<[DistanceBucket, string][]>(
		getUnit() === 'mi'
			? [
					['any', m('routeExplorer.distanceAny')],
					['short', m('routeExplorer.distanceUnder3Mi')],
					['medium', m('routeExplorer.distance3to6Mi')],
					['long', m('routeExplorer.distance6to13Mi')],
					['ultra', m('routeExplorer.distance13MiPlus')],
				]
			: [
					['any', m('routeExplorer.distanceAny')],
					['short', m('routeExplorer.distanceUnder5Km')],
					['medium', m('routeExplorer.distance5to10Km')],
					['long', m('routeExplorer.distance10to21Km')],
					['ultra', m('routeExplorer.distance21KmPlus')],
				],
	);
</script>

<svelte:head>
	<title>{m('explore.pageTitle')}</title>
</svelte:head>

<MapBrowsePage
	idPrefix="explore"
	heading={m('explore.pageTitle')}
	bind:query
	bind:filtersOpen
	searchLabel={m('explore.searchLabel')}
	layers={layerOptions}
	{on}
	onlayers={(layers) => go({ layers })}
	badgeCount={filtersBadgeCount(narrowed)}
	inView={inView.length}
	{sheet}
	{listOpen}
	onlist={(open) => go({ list: open }, open)}
	onretry={() => {
		void loadCatalogues();
		if (view) void loadView(view, on);
	}}
	resetLabel={m('explore.resetLayers')}
	onresetlayers={() => go({ layers: [...DEFAULT_LAYERS] })}
	onlocate={locate}
	onzoom={(delta) => mapRef?.zoomBy(delta)}
	{locating}
	{note}
	ondismissnote={() => (note = null)}
	{announce}
>
	{#snippet map()}
		<ParksMap
			bind:this={mapRef}
			parks={parkPins}
			label={m('explore.mapLabel')}
			memoryKey={MEMORY_KEY}
			onview={(b) => {
				view = b;
				pick = null;
			}}
			{onspot}
			onparkpick={(id) => {
				const item = parkItems.find((p) => p.id === id);
				if (item) select(item);
			}}
			onready={(instance) => (overlays = new ExploreOverlays(instance, dark, onpick))}
			testid="explore-map"
		/>
	{/snippet}

	{#snippet facets()}
		<label class="field">
			<span>{m('routeExplorer.filterDistance')}</span>
			<select
				value={narrowed.distance}
				onchange={(e) => go({ facets: { distance: e.currentTarget.value as DistanceBucket } })}
				data-testid="explore-filter-distance"
			>
				{#each distanceOptions as [key, label] (key)}
					<option value={key}>{label}</option>
				{/each}
			</select>
		</label>
		<label class="field">
			<span>{m('routeExplorer.filterSurface')}</span>
			<select
				value={narrowed.surface ?? ''}
				onchange={(e) => go({ facets: { surface: e.currentTarget.value || null } })}
				data-testid="explore-filter-surface"
			>
				<option value="">{m('routeExplorer.surfaceAny')}</option>
				<option value="road">{routeSurfaceLabel('road')}</option>
				<option value="trail">{routeSurfaceLabel('trail')}</option>
				<option value="mixed">{routeSurfaceLabel('mixed')}</option>
			</select>
		</label>
	{/snippet}

	{#snippet card()}
		{#if pick}
			<h2 class="card-title">{m('explore.which')}</h2>
			<ul class="rows">
				{#each pick as item (`${item.layer}:${item.id}`)}
					<li>
						<button type="button" class="row" onclick={() => select(item)} data-testid="explore-pick-{item.layer}-{item.id}">
							<span class="dot" style:background={mapLayerColour(item.layer, dark)} aria-hidden="true"></span>
							<span class="row-text"><span class="row-name">{item.name}</span><span class="row-meta">{item.meta}</span></span>
						</button>
					</li>
				{/each}
			</ul>
			<button type="button" class="btn btn-secondary" onclick={() => (pick = null)}>{m('modal.close')}</button>
		{:else if selected}
			<div class="card-head">
				<span class="tag" style:--tag-colour={mapLayerColour(selected.layer, dark)}>{tagFor[selected.layer]()}</span>
				<button type="button" class="close" aria-label={m('modal.close')} onclick={closeCard} data-testid="explore-card-close">
					<span class="material-symbols" aria-hidden="true">close</span>
				</button>
			</div>
			<h2 class="card-title" data-testid="explore-card-title">{selected.name}</h2>
			{#if selected.meta}<p class="card-meta">{selected.meta}</p>{/if}
			<div class="actions">
				<button type="button" class="btn btn-secondary" onclick={() => selected && mapRef?.focus(selected, 14)}>
					{m('explore.zoomTo')}
				</button>
				<a class="btn btn-primary" href={selected.href} data-testid="explore-card-open">{openFor[selected.layer]()}</a>
			</div>
		{/if}
	{/snippet}

	{#snippet list()}
		<ul class="rows">
			{#each inView as item (`${item.layer}:${item.id}`)}
				<li>
					<button type="button" class="row" onclick={() => select(item)} data-testid="explore-row-{item.layer}-{item.id}">
						<span class="dot" style:background={mapLayerColour(item.layer, dark)} aria-hidden="true"></span>
						<span class="row-text"><span class="row-name">{item.name}</span><span class="row-meta">{item.meta}</span></span>
					</button>
				</li>
			{/each}
		</ul>
	{/snippet}

	{#snippet empty()}
		<p>{m('explore.emptyHint')}</p>
		{#if closest}
			<p data-testid="explore-closest">{m('explore.closest', { name: closest.item.name, distance: closest.distance })}</p>
			<button type="button" class="btn btn-secondary" onclick={() => closest && mapRef?.focus(closest.item, 12)}>
				{m('explore.showClosest')}
			</button>
		{/if}
	{/snippet}
</MapBrowsePage>

<style>
	.rows {
		list-style: none;
		margin: 0;
		padding: 0;
	}
	.row {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		width: 100%;
		min-height: var(--tap-target-min);
		padding: var(--space-xs) 0;
		border: none;
		border-top: 1px solid var(--color-border);
		background: none;
		color: var(--color-text);
		font: inherit;
		text-align: start;
		cursor: pointer;
	}
	.row:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	.dot {
		flex: none;
		width: 0.75rem;
		height: 0.75rem;
		border-radius: 50%;
	}
	.row-text {
		display: flex;
		flex-direction: column;
		min-width: 0;
	}
	.row-name {
		font-weight: 600;
	}
	.row-meta,
	.card-meta {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.card-head {
		display: flex;
		align-items: center;
		justify-content: space-between;
	}
	.tag {
		padding: 0.1rem 0.55rem;
		border-radius: 999px;
		border: 1.5px solid var(--tag-colour);
		font-size: 0.75rem;
		font-weight: 600;
	}
	.close {
		display: grid;
		place-items: center;
		min-width: var(--tap-target-min);
		min-height: var(--tap-target-min);
		border: none;
		background: none;
		color: var(--color-text-secondary);
		cursor: pointer;
	}
	.card-title {
		margin: var(--space-xs) 0 0;
		font-size: 1.15rem;
	}
	.card-meta {
		margin: var(--space-2xs) 0 var(--space-sm);
	}
	.actions {
		display: flex;
		gap: var(--space-sm);
	}
	.actions > * {
		flex: 1;
		text-align: center;
	}
</style>
