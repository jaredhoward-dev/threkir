<script lang="ts">
	import { onDestroy, onMount, untrack } from 'svelte';
	import { page } from '$app/state';
	import { goto, pushState, replaceState } from '$app/navigation';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { routeSurfaceLabel } from '#lib/i18n/enum_labels.svelte.ts';
	import MapBrowsePage from '#lib/components/MapBrowsePage.svelte';
	import RunSurfaceTabs from '#lib/components/RunSurfaceTabs.svelte';
	import RoutesViewNav from '#lib/components/RoutesViewNav.svelte';
	import ListRow from '#lib/components/ListRow.svelte';
	import ExploreRows, { type ExploreRow } from '#lib/components/ExploreRows.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import { askSignInAgain } from '#lib/components/SignInUnread.svelte';
	import UnverifiedTag from '#lib/components/UnverifiedTag.svelte';
	import type { MapLayerOption } from '#lib/components/MapLayersSection.svelte';
	import ParksMap, { type ParkPin } from '#lib/components/parks/ParksMap.svelte';
	import {
		bookmarkRoute,
		fetchAllParkCourses,
		fetchClippedRouteForViewer,
		fetchClubsInBbox,
		fetchDiscoverableRoutesInBbox,
		fetchClublessGroupRunsEnabled,
		fetchExploreNearest,
		fetchGlobalSegmentSummaries,
		fetchHeatmapPoints,
		fetchParkTicks,
		fetchParks,
		fetchPublicEventsInBbox,
		fetchUpcomingRacesInBbox,
		searchPublicRoutes,
		unbookmarkRoute,
		type ClubPin,
		type DiscoverableRoutePin,
		type DiscoverFilter,
		type GlobalSegmentSummary,
		type Park,
		type ParkCourseSummary,
		type UpcomingRacePin,
	} from '#lib/core/data.ts';
	import { currentSession } from '#lib/core/session.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { isSignInUnread } from '#lib/core/supabase_error.ts';
	import { tickedParkIds } from '#lib/parks/park_collections.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import type { PublicRouteSummary } from '#lib/routes/route_list_columns.ts';
	import { searchPlaces, type PlaceSearchResult } from '#lib/routes/geocoding.ts';
	import { EXPLORE_MAP_VIEW_KEY } from '#lib/routes/map_view_memory.ts';
	import { ParkCourseRouteLookup } from '#lib/parks/park_course_routes.svelte.ts';
	import { parkMarkerPoint, coursePreviewExtent, pointInView, type MapBounds } from '#lib/parks/park_map.ts';
	import { regionName, regionSlug } from '#lib/parks/park_courses.ts';
	import { parkSearchMatches, parkSearchTerms } from '#lib/parks/any_time_courses.ts';
	import { courseSearch, searchedCourseSlug } from '#lib/parks/course_preview.ts';
	import { fold } from '#lib/segments/catalogue_browse.ts';
	import {
		distanceBucketBounds,
		filterViewport,
		type DistanceBucket,
		type ExplorePin,
		type ExploreSort,
	} from '#lib/routes/explore_viewport.ts';
	import { basemapIsDarkFromEnv } from '#lib/routes/map-style.svelte.ts';
	import { haversineMetres } from '#lib/geo/haversine.ts';
	import { formatDistance, formatElevation, getUnit } from '#lib/format/units.svelte.ts';
	import { activeFormatLocale, formatDate } from '#lib/format/time.ts';
	import {
		CLUB_EVENTS_SHOWN,
		clubEventHref,
		formatClubEventStart,
		groupClubEvents,
		type ClubEvent,
		type ClubEventRow,
	} from '#lib/explore/club_events.ts';
	import {
		browseHref,
		buildRouteHref,
		DEFAULT_LAYERS,
		filtersBadgeCount,
		layerSummary,
		LENSES,
		LOCATE_ZOOM,
		locateReader,
		parseFacets,
		parseLayers,
		parseSort,
		routesTabView,
		ROUTES_CAP,
		routesCapped,
		searchOpening,
		sheetState,
		sortBrowseItems,
		unreadParts,
		type OwnRead,
		type MapAt,
		type MapFacets,
		type MapLayerId,
	} from '#lib/explore/map_browse.ts';
	import { routeHrefFromExplore } from '#lib/explore/legacy_redirects.ts';
	import { closestForView, listColumnView, type ListColumnView } from '#lib/explore/explore_list.ts';
	import { ExploreOverlays, pinColour, type OverlayHit, type PinLayer } from '#lib/explore/explore_overlays.ts';
	import { loadPersonalHeat, type PersonalHeat } from '#lib/explore/personal_heat.ts';
	import { closeEntry } from '#lib/util/step_back.ts';

	// Explore (issue #1558, owner decision 2026-12-05): one map with layers on
	// the shared MapBrowsePage template. Routes, Park courses, Races, Club
	// events, Segments and Heat are switches in Filters; the URL carries the layers, the facets,
	// the search, the list and its order, so back, forward and a shared link
	// reopen the same map. Park courses are the parks map's own markers
	// (grouped by place, count bubbles); the rest are drawn over the same map.
	// A park course is a park marker, never an anonymous route: an official
	// route that is a park course's route (`park_courses.route_id`) is left out
	// of the Routes layer, and a catalogue segment that is a park course out of
	// Segments.
	//
	// It does what the separate map pages did, so they redirect here: the
	// routes read takes the lens and the distance to the server, the search
	// finds a route or a place anywhere and flies to it, a route's card saves
	// it, the list sorts, Heat draws everyone's routes or the reader's own
	// runs with club pins, and an empty view names the closest thing per layer
	// and offers to build a route there.

	const PUBLIC_MAPTILER_KEY = PUBLIC_MAPTILER_KEY_ENV ?? '';
	const MEMORY_KEY = EXPLORE_MAP_VIEW_KEY;
	const prefersDark = typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;
	const dark = basemapIsDarkFromEnv(PUBLIC_MAPTILER_KEY, prefersDark);

	const on = $derived(parseLayers(page.url.searchParams.get('show')));
	const narrowed = $derived(parseFacets(page.url.searchParams));
	const listOpen = $derived(page.url.searchParams.get('view') === 'list');
	const sort = $derived(parseSort(page.url.searchParams.get('sort')));
	const signedIn = $derived(auth.loggedIn);

	// Opened from the Routes tab (issue #1642), a wide screen keeps the run
	// surface's header and tabs above the list and the map, so Mine is one
	// click away and Routes and Segments are the same page. A phone keeps the
	// map-first page: no large header above a map there (issue #1631, rule 2).
	const WIDE = '(min-width: 64rem)';
	let wide = $state(typeof window !== 'undefined' && window.matchMedia(WIDE).matches);
	onMount(() => {
		const query = window.matchMedia(WIDE);
		const onChange = () => (wide = query.matches);
		query.addEventListener('change', onChange);
		return () => query.removeEventListener('change', onChange);
	});
	const tabView = $derived(routesTabView(page.url.searchParams, on));
	const columnView = $derived(listColumnView(wide, tabView));
	const headed = $derived(columnView !== null);
	/// "Where you've run" is the signed-in runner's own; signed out, Heat is everyone's.
	const heatSource = $derived(narrowed.heat === 'mine' && (signedIn || auth.checkingSignIn) ? 'mine' : 'popular');
	const range = $derived(distanceBucketBounds(narrowed.distance, getUnit()));
	const handedQuery = page.url.searchParams.get('q') ?? '';
	let query = $state(handedQuery);
	let filtersOpen = $state(false);

	const layerLabel: Record<MapLayerId, () => string> = {
		routes: () => m('explore.layerRoutes'),
		parks: () => m('explore.layerParks'),
		races: () => m('explore.layerRaces'),
		events: () => m('explore.layerEvents'),
		segments: () => m('explore.layerSegments'),
		heat: () => m('explore.layerHeat'),
	};
	const layerOptions = $derived<MapLayerOption[]>([
		{ id: 'routes', label: layerLabel.routes(), note: m('explore.layerRoutesNote'), colour: pinColour('routes', dark) },
		{ id: 'parks', label: layerLabel.parks(), note: m('explore.layerParksNote'), colour: pinColour('parks', dark) },
		{ id: 'races', label: layerLabel.races(), note: m('explore.layerRacesNote'), colour: pinColour('races', dark) },
		{ id: 'events', label: layerLabel.events(), note: m('explore.layerEventsNote'), colour: pinColour('events', dark) },
		{ id: 'segments', label: layerLabel.segments(), note: m('explore.layerSegmentsNote'), colour: pinColour('segments', dark) },
		{ id: 'heat', label: layerLabel.heat(), note: m('explore.layerHeatNote'), colour: pinColour('clubs', dark) },
	]);

	function go(next: { layers?: MapLayerId[]; facets?: Partial<MapFacets>; list?: boolean; sort?: ExploreSort }, push = false) {
		const href = browseHref('/explore', page.url.searchParams, {
			layers: next.layers ?? on,
			facets: { ...narrowed, ...next.facets },
			query,
			list: next.list ?? listOpen,
			sort: next.sort ?? sort,
		});
		// A rewrite in place keeps the open card: goto would otherwise clear
		// page.state, so clearing the search after picking a result closed it.
		return goto(href, { replace: !push, reset: false, state: push ? {} : page.state });
	}

	let queryTimer: ReturnType<typeof setTimeout> | undefined;
	$effect(() => {
		const q = query;
		clearTimeout(queryTimer);
		queryTimer = setTimeout(() => {
			if ((page.url.searchParams.get('q') ?? '') !== q.trim()) go({});
			void runSearch(q.trim());
		}, 300);
		return () => clearTimeout(queryTimer);
	});
	const terms = $derived(parkSearchTerms(query));
	const named = (name: string) => terms.length === 0 || terms.every((t) => fold(name).includes(t));

	// --- Data ---------------------------------------------------------------

	// The reads of the runner's own that failed on a sign-in that could not be
	// refreshed in an open app. Opened by its address, none of them is sent and
	// `auth.signInUnread` says so; the layout opens the page afresh when the
	// sign-in comes back.
	let ownUnread = $state.raw<ReadonlySet<OwnRead>>(new Set());
	const NEVER_ASKED: readonly OwnRead[] = ['heat', 'ticks', 'routes'];
	function settled(part: OwnRead, error: unknown) {
		const now = new Set(untrack(() => ownUnread));
		if (isSignInUnread(error)) now.add(part);
		else now.delete(part);
		ownUnread = now;
	}
	const OWN_MISSING: Record<OwnRead, () => string> = {
		heat: () => m('personalHeatmap.errorTitle'),
		ticks: () => m('collections.ticksFailed'),
		view: () => m('mapBrowse.loadFailed'),
		routes: () => m('routesPage.loadError'),
	};
	// Said in the list only: the map stands without its ticks.
	let ticksFailed = $state(false);
	let unreadNoteShown = $state(true);
	const unreadNote = $derived.by(() => {
		if (!unreadNoteShown) return null;
		const unread = auth.signInUnread ? new Set([...ownUnread, ...NEVER_ASKED]) : ownUnread;
		const parts = unreadParts(on, narrowed.heat, unread);
		if (parts.length === 0) return null;
		// The heat's line is a title with no stop of its own.
		return parts.reduceRight(
			(rest, part) =>
				part === 'heat'
					? m('common.sentencePair', { first: OWN_MISSING.heat(), second: rest })
					: `${OWN_MISSING[part]()} ${rest}`,
			m('shell.signInUnreadBody'),
		);
	});
	$effect(() => {
		if (!auth.user || untrack(() => ownUnread.size) === 0) return;
		untrack(() => {
			ownUnread = new Set();
			void loadTicks();
			void loadSavedIds();
			if (mineState === 'failed') void loadMine();
			if (viewFailed && view) void loadView(view, read);
		});
	});

	let parks = $state<Park[]>([]);
	let ticked = $state<Set<string>>(new Set());
	let courses = $state<ParkCourseSummary[]>([]);
	let coursesKnown = $state(false);
	let segments = $state<GlobalSegmentSummary[]>([]);
	let routes = $state<DiscoverableRoutePin[]>([]);
	let routesFull = $state(false);
	let races = $state<UpcomingRacePin[]>([]);
	let eventRows = $state<ClubEventRow[]>([]);
	let clubs = $state<ClubPin[]>([]);
	let heat = $state<{ id: string; lat: number; lng: number }[]>([]);
	let loading = $state(true);
	let viewLoading = $state(false);
	let parksFailed = $state(false);
	let segmentsFailed = $state(false);
	let viewFailed = $state(false);
	const failed = $derived(
		(parksFailed && on.includes('parks')) || (segmentsFailed && on.includes('segments')) || viewFailed,
	);
	const parkRoutes = new ParkCourseRouteLookup();

	let view = $state<MapBounds | null>(null);
	let camera = $state<MapAt | null>(null);
	let mapRef: ReturnType<typeof ParksMap> | undefined = $state();
	let overlays = $state<ExploreOverlays | null>(null);

	async function loadTicks() {
		await auth.ready();
		ticksFailed = false;
		if (!auth.loggedIn) return;
		try {
			ticked = tickedParkIds(await fetchParkTicks());
			settled('ticks', null);
		} catch (e) {
			console.error('Explore: park ticks failed', e);
			settled('ticks', e);
			ticksFailed = !isSignInUnread(e);
		}
	}

	async function loadCatalogues() {
		const [p, c, s] = await Promise.allSettled([
			fetchParks(),
			fetchAllParkCourses(),
			fetchGlobalSegmentSummaries(),
			loadTicks(),
		]);
		if (p.status === 'fulfilled') parks = p.value;
		if (c.status === 'fulfilled') {
			courses = c.value;
			coursesKnown = true;
		}
		if (s.status === 'fulfilled') segments = s.value;
		parksFailed = p.status === 'rejected';
		segmentsFailed = s.status === 'rejected';
		loading = false;
	}

	interface ViewRead {
		layers: readonly MapLayerId[];
		lens: DiscoverFilter;
		range: { min: number | null; max: number | null };
		heat: 'popular' | 'mine';
		clubs: boolean;
	}

	let viewTimer: ReturnType<typeof setTimeout> | undefined;
	let viewGen = 0;
	async function loadView(b: MapBounds, read: ViewRead) {
		const gen = ++viewGen;
		viewLoading = true;
		const bbox = { minLng: b.west, minLat: b.south, maxLng: b.east, maxLat: b.north };
		let anyFailed = false;
		let refused: unknown = null;
		const jobs: Promise<unknown>[] = [];
		function guard<T>(job: Promise<T>, take: (v: T) => void) {
			jobs.push(
				job.then(
					(v) => {
						if (gen === viewGen) take(v);
					},
					(e) => {
						anyFailed = true;
						if (isSignInUnread(e)) refused = e;
					},
				),
			);
		}
		if (read.layers.includes('routes'))
			// A visitor's answer to the friends lens is no routes at all.
			guard((read.lens === 'friends' ? currentSession() : Promise.resolve()).then(() => fetchDiscoverableRoutesInBbox({ ...bbox, limit: ROUTES_CAP, filter: read.lens, range: read.range })), (v) => {
				routes = v;
				routesFull = routesCapped(v.length);
				void parkRoutes.check(v.filter((r) => r.is_official).map((r) => r.id));
			});
		if (read.layers.includes('races'))
			guard(fetchUpcomingRacesInBbox({ ...bbox, officialOnly: read.lens === 'official' }), (v) => (races = v));
		if (read.layers.includes('events')) guard(fetchPublicEventsInBbox(bbox), (v) => (eventRows = v));
		if (read.layers.includes('heat') && read.heat === 'popular')
			guard(fetchHeatmapPoints(bbox), (v) => (heat = v.map((p) => ({ id: '', lat: p.lat, lng: p.lng }))));
		if (read.layers.includes('heat') && read.clubs) guard(fetchClubsInBbox(bbox), (v) => (clubs = v));
		await Promise.all(jobs);
		if (gen === viewGen) {
			viewFailed = anyFailed;
			settled('view', refused);
			viewLoading = false;
		}
	}

	const read = $derived<ViewRead>({ layers: on, lens: narrowed.lens, range, heat: heatSource, clubs: narrowed.clubs });
	$effect(() => {
		const b = view;
		const r = read;
		if (!b) return;
		clearTimeout(viewTimer);
		viewTimer = setTimeout(() => void loadView(b, r), 250);
		return () => clearTimeout(viewTimer);
	});

	// --- "Where you've run" ------------------------------------------------

	let mine = $state<PersonalHeat | null>(null);
	let mineState = $state<'idle' | 'loading' | 'ready' | 'failed'>('idle');
	let mineProgress = $state<{ done: number; total: number } | null>(null);
	let mineNoteShown = $state(true);

	async function loadMine() {
		mineState = 'loading';
		mineNoteShown = true;
		try {
			mine = await loadPersonalHeat((done, total) => (mineProgress = { done, total }));
			mineState = 'ready';
			settled('heat', null);
			if (mine.bounds) mapRef?.fitBox(mine.bounds);
		} catch (e) {
			console.warn('explore personal heat failed', e);
			settled('heat', e);
			mineState = 'failed';
		}
	}

	$effect(() => {
		if (on.includes('heat') && heatSource === 'mine' && mineState === 'idle' && overlays) void loadMine();
	});

	const mineNote = $derived.by(() => {
		if (!mineNoteShown || !on.includes('heat') || heatSource !== 'mine') return null;
		if (mineState === 'loading')
			return mineProgress && mineProgress.total > 0
				? m('personalHeatmap.loadingProgress', { n: mineProgress.done, total: mineProgress.total })
				: m('personalHeatmap.loading');
		if (mineState === 'failed') return m('personalHeatmap.errorTitle');
		if (mineState === 'ready' && mine)
			return mine.runs === 0
				? m('common.sentencePair', { first: m('personalHeatmap.emptyTitle'), second: m('personalHeatmap.emptyBody') })
				: m('personalHeatmap.legendSummary', { n: mine.runs });
		return null;
	});

	// --- Saved routes --------------------------------------------------------

	let savedIds = $state<Set<string>>(new Set());
	/// Unread saves are neither saved nor not: the bookmark claims no state and
	/// a press only ever saves (decisions § 3672).
	let savesUnread = $state(false);
	let saveBusy = $state<Set<string>>(new Set());

	async function loadSavedIds() {
		await auth.ready();
		if (!auth.loggedIn) return;
		const { data, error } = await supabase.from('saved_routes').select('route_id').limit(1000);
		savesUnread = error !== null;
		settled('routes', error);
		if (error) {
			console.warn('[explore] saved routes read failed', error);
			return;
		}
		savedIds = new Set(data.map((r) => r.route_id as string));
	}

	$effect(() => {
		if (selected?.layer === 'routes' && untrack(() => savesUnread)) void loadSavedIds();
	});

	async function toggleSave(item: Item) {
		if (!auth.loggedIn || saveBusy.has(item.id)) return;
		saveBusy = new Set([...saveBusy, item.id]);
		const wasSaved = savedIds.has(item.id);
		try {
			if (wasSaved) {
				await unbookmarkRoute(item.id);
				const next = new Set(savedIds);
				next.delete(item.id);
				savedIds = next;
				showToast(m('routeExplorer.toastRemoved', { name: item.name }));
			} else {
				await bookmarkRoute(item.id);
				savedIds = new Set([...savedIds, item.id]);
				showToast(m('routeExplorer.toastSaved', { name: item.name }), 'success');
			}
		} catch (e) {
			showToast(m('routeExplorer.toastBookmarkError', { error: errorCopy(e, m, 'routeExplorer.toastBookmarkError') }), 'error');
		} finally {
			const next = new Set(saveBusy);
			next.delete(item.id);
			saveBusy = next;
		}
	}

	let canPostRun = $state(false);

	onMount(() => {
		void loadCatalogues();
		void loadSavedIds();
		void fetchClublessGroupRunsEnabled().then((open) => (canPostRun = open));
		if (import.meta.env.DEV) {
			(window as unknown as { __exploreSettled?: () => boolean }).__exploreSettled = () =>
				!loading && !viewLoading && view !== null;
		}
	});
	onDestroy(() => {
		clearTimeout(viewTimer);
		clearTimeout(queryTimer);
		clearTimeout(nearestTimer);
		if (import.meta.env.DEV && typeof window !== 'undefined') {
			(window as unknown as { __exploreSettled?: unknown; __exploreMap?: unknown }).__exploreSettled = undefined;
			(window as unknown as { __exploreMap?: unknown }).__exploreMap = undefined;
		}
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
				href: `/parks/${regionSlug(p.region_code)}/${p.slug}${courseSearch(
					'',
					searchedCourseSlug(
						terms,
						{ name: p.name, regionCode: p.region_code },
						own.map((c) => ({ slug: c.slug, name: c.segment.name })),
					),
				)}`,
				name: p.name,
				regionCode: p.region_code,
				done: ticked.has(p.id),
				count: coursesKnown ? own.length : null,
				point,
			});
		}
		return out;
	});

	type ItemLayer = PinLayer | 'parks';
	interface Item {
		layer: ItemLayer;
		id: string;
		name: string;
		meta: string;
		href: string;
		lat: number;
		lng: number;
		line?: [number, number][];
		runCount?: number;
		official?: boolean;
		/** A club pin's upcoming events (the Events layer), soonest first. */
		events?: ClubEvent[];
		clubSlug?: string | null;
		/** A runner's posted group run (decisions § 2982): named by its title, opened on its own page. */
		hostRun?: boolean;
	}

	function narrow(pin: ExplorePin): boolean {
		return filterViewport([pin], { ...narrowed, unit: getUnit(), featuredOnly: false }).length === 1;
	}

	function routeMeta(distanceM: number, elevationM: number | null, surface: string | null): string {
		return [formatDistance(distanceM), elevationM ? `${formatElevation(elevationM)} ↑` : null, surface ? routeSurfaceLabel(surface) : null]
			.filter((s): s is string => !!s)
			.join(' · ');
	}

	/// A route the search found off the map, until the map's own read has it.
	let extra = $state<Item | null>(null);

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
				meta: routeMeta(r.distance_m, r.elevation_m, r.surface),
				href: routeHrefFromExplore(r.id, page.url.searchParams),
				lat: r.lat,
				lng: r.lng,
				runCount: r.run_count,
				official: r.is_official,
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

	/// One pin per club at the club's public point (issue #1596). The search
	/// narrows by club name or any of its event titles.
	const eventItems = $derived.by<Item[]>(() => {
		if (!on.includes('events')) return [];
		const out: Item[] = [];
		for (const c of groupClubEvents(eventRows)) {
			const events = terms.length === 0 || named(c.clubName) ? c.events : c.events.filter((e) => named(e.title));
			if (events.length === 0) continue;
			if (c.hostRun) {
				const run = events[0];
				out.push({
					layer: 'events',
					id: c.clubId,
					name: run.title,
					meta: [
						m('groupRun.hostedBy', { name: c.clubName }),
						...(run.courseName ? [m('eventCourse.page.runs', { course: run.courseName })] : []),
						m('explore.eventNext', { when: formatClubEventStart(run, activeFormatLocale()) }),
					].join(' · '),
					href: clubEventHref(c, run.id),
					lat: c.lat,
					lng: c.lng,
					hostRun: true,
				});
				continue;
			}
			out.push({
				layer: 'events',
				id: c.clubId,
				name: c.clubName,
				meta: [
					m('explore.eventCount', { n: events.length }),
					m('explore.eventNext', { when: formatClubEventStart(events[0], activeFormatLocale()) }),
				].join(' · '),
				href: `/clubs/${c.clubSlug ?? c.clubId}`,
				lat: c.lat,
				lng: c.lng,
				events,
				clubSlug: c.clubSlug,
			});
		}
		return out;
	});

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

	// A search the link carried takes the map to what it names, once the
	// catalogues and the map are both there (decisions § 2971).
	let searchAnswered = false;
	$effect(() => {
		if (loading || !overlays) return;
		untrack(() => {
			const points = [...parkItems, ...segmentItems].map((i) => ({ lat: i.lat, lng: i.lng }));
			const opening = searchOpening({
				handed: handedQuery,
				query,
				matches: points.length,
				touched: mapRef?.readerTouched() ?? false,
				answered: searchAnswered,
			});
			searchAnswered = true;
			if (opening !== 'none') mapRef?.openOn(points, 13);
		});
	});

	const clubItems = $derived.by<Item[]>(() =>
		on.includes('heat') && narrowed.clubs
			? clubs
					.filter((c) => named(c.name))
					.map((c) => ({
						layer: 'clubs' as const,
						id: c.id,
						name: c.name,
						meta: [m('routeHeatmap.memberCount', { n: c.member_count }), c.location_label]
							.filter((s): s is string => !!s)
							.join(' · '),
						href: `/clubs/${c.slug ?? c.id}`,
						lat: c.lat,
						lng: c.lng,
					}))
			: [],
	);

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

	const allItems = $derived.by(() => {
		const out = [...parkItems, ...routeItems, ...raceItems, ...eventItems, ...segmentItems, ...clubItems];
		const x = extra;
		if (x && !out.some((i) => i.layer === x.layer && i.id === x.id)) out.push(x);
		return out;
	});
	const center = $derived(view ? { lat: (view.south + view.north) / 2, lng: (view.west + view.east) / 2 } : null);
	const inView = $derived.by(() => {
		const b = view;
		return b ? allItems.filter((i) => i !== extra && pointInView(i, b)) : allItems;
	});
	const listed = $derived(sortBrowseItems(inView, sort, center));
	const capped = $derived(on.includes('routes') && routesFull);

	$effect(() => {
		const o = overlays;
		if (!o) return;
		const extraRoute = extra && !routeItems.some((r) => r.id === extra?.id) ? [extra] : [];
		o.setPins('routes', [...routeItems, ...extraRoute], on.includes('routes'));
		o.setPins('races', raceItems, on.includes('races'));
		o.setPins('events', eventItems, on.includes('events'));
		o.setPins('segments', segmentItems, on.includes('segments'));
		o.setPins('clubs', clubItems, clubItems.length > 0);
		o.setHeat(heat, on.includes('heat') && heatSource === 'popular');
		o.setMineHeat(mine, on.includes('heat') && heatSource === 'mine');
	});

	// --- The empty view: the closest thing per layer -----------------------------

	interface Closest {
		layer: ItemLayer;
		name: string;
		lat: number;
		lng: number;
		distanceM: number;
	}
	let closest = $state<Closest[]>([]);
	let nearestTimer: ReturnType<typeof setTimeout> | undefined;
	let nearestGen = 0;

	function nearestLocal(items: readonly Item[], c: { lat: number; lng: number }): Closest | null {
		let best: Closest | null = null;
		for (const i of items) {
			const d = haversineMetres(c.lat, c.lng, i.lat, i.lng);
			if (!best || d < best.distanceM) best = { layer: i.layer, name: i.name, lat: i.lat, lng: i.lng, distanceM: d };
		}
		return best;
	}

	async function findClosest(c: { lat: number; lng: number }, r: ViewRead) {
		const gen = ++nearestGen;
		const local = [nearestLocal(parkItems, c), nearestLocal(segmentItems, c)].filter((x): x is Closest => !!x);
		closest = local;
		const layers = (['routes', 'races', 'events'] as const).filter((l) => r.layers.includes(l));
		if (layers.length === 0) return;
		try {
			const rows = await fetchExploreNearest({ ...c, layers: [...layers], filter: r.lens, range: r.range });
			if (gen !== nearestGen) return;
			const remote = rows
				.filter((x) => x.layer !== 'routes' || named(x.name))
				.map((x) => ({ layer: x.layer, name: x.name, lat: x.lat, lng: x.lng, distanceM: x.distance_m }));
			closest = [...remote, ...local].sort((a, z) => a.distanceM - z.distanceM);
		} catch (e) {
			console.warn('explore nearest read failed', e);
		}
	}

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
		o.select(s && s.layer !== 'parks' ? { layer: s.layer, id: s.id } : null, (s && (s.line ?? routeLines[s.id])) ?? []);
	});

	function select(item: Item) {
		pick = null;
		const state = { ...page.state, exploreSel: `${item.layer}:${item.id}` };
		// One history entry per open card, so one back closes it.
		if (page.state.exploreSel) replaceState('', state);
		else pushState('', state);
		if (item.layer === 'routes' && !item.line) void loadLine(item);
	}

	/// Route lines read for a card, kept so a later read of the view does not
	/// blank the selected route's line.
	let routeLines = $state<Record<string, [number, number][]>>({});

	async function loadLine(item: Item) {
		if (routeLines[item.id]) return;
		try {
			const pts = await fetchClippedRouteForViewer(item.id);
			routeLines = { ...routeLines, [item.id]: pts.map((p) => [p.lng, p.lat] as [number, number]) };
		} catch (e) {
			console.warn('explore route line read failed', e);
		}
	}

	function closeCard() {
		pick = null;
		if (!page.state.exploreSel) return;
		void closeEntry(async () => {
			await new Promise((settled) => setTimeout(settled));
			return !page.state.exploreSel;
		});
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

	// --- Search anywhere -------------------------------------------------------

	let foundRoutes = $state<PublicRouteSummary[]>([]);
	let foundPlaces = $state<PlaceSearchResult[]>([]);
	let searching = $state(false);
	let routesSearchFailed = $state(false);
	let placesUnavailable = $state(false);
	let searchGen = 0;
	const searchShown = $derived(query.trim().length >= 2);

	async function runSearch(q: string) {
		const gen = ++searchGen;
		if (q.length < 2) {
			foundRoutes = [];
			foundPlaces = [];
			searching = false;
			return;
		}
		searching = true;
		const [r, p] = await Promise.allSettled([
			on.includes('routes')
				? searchPublicRoutes({
						query: q,
						minDistanceM: range.min ?? undefined,
						maxDistanceM: range.max ?? undefined,
						surface: narrowed.surface ?? undefined,
						featuredOnly: narrowed.lens === 'featured',
						sort: 'popular',
						limit: 6,
					})
				: Promise.resolve({ rows: [] as PublicRouteSummary[] }),
			searchPlaces(q, 4, undefined, center ? { proximity: center } : undefined),
		]);
		if (gen !== searchGen) return;
		searching = false;
		routesSearchFailed = r.status === 'rejected';
		foundRoutes = r.status === 'fulfilled' ? r.value.rows : [];
		if (p.status === 'fulfilled' && p.value.status === 'ok') {
			foundPlaces = p.value.results;
			placesUnavailable = false;
		} else if (p.status === 'rejected' || p.value.status === 'unavailable') {
			foundPlaces = [];
			placesUnavailable = true;
		}
	}

	async function openFoundRoute(r: PublicRouteSummary) {
		query = '';
		try {
			const pts = await fetchClippedRouteForViewer(r.id);
			if (pts.length === 0) return;
			const line = pts.map((p) => [p.lng, p.lat] as [number, number]);
			const item: Item = {
				layer: 'routes',
				id: r.id,
				name: r.name ?? '',
				meta: routeMeta(r.distance_m ?? 0, r.elevation_m ?? null, r.surface ?? null),
				href: routeHrefFromExplore(r.id, page.url.searchParams),
				lat: pts[0].lat,
				lng: pts[0].lng,
				line,
				runCount: r.run_count ?? 0,
				official: !!r.is_official,
			};
			extra = item;
			const lngs = pts.map((p) => p.lng);
			const lats = pts.map((p) => p.lat);
			mapRef?.fitBox([
				[Math.min(...lngs), Math.min(...lats)],
				[Math.max(...lngs), Math.max(...lats)],
			]);
			select(item);
		} catch (e) {
			console.warn('explore search route read failed', e);
			locateNote = m('mapBrowse.loadFailed');
		}
	}

	function openPlace(p: PlaceSearchResult) {
		query = '';
		mapRef?.focus({ lat: p.lat, lng: p.lng }, 13);
	}

	function itemRows(items: readonly Item[], idPrefix: string): ExploreRow[] {
		return items.map((item) => ({
			key: `${item.layer}:${item.id}`,
			name: item.name,
			meta: item.meta,
			colour: pinColour(item.layer, dark),
			testid: `${idPrefix}-${item.layer}-${item.id}`,
			onpick: () => select(item),
		}));
	}

	const foundRouteRows = $derived<ExploreRow[]>(
		foundRoutes.map((r) => ({
			key: r.id,
			name: r.name,
			meta: routeMeta(r.distance_m ?? 0, r.elevation_m ?? null, r.surface ?? null),
			colour: pinColour('routes', dark),
			testid: 'explore-search-result',
			onpick: () => void openFoundRoute(r),
		})),
	);

	const foundPlaceRows = $derived<ExploreRow[]>(
		foundPlaces.map((p, i) => ({
			key: String(i),
			name: p.name,
			icon: 'place',
			testid: 'explore-place-result',
			onpick: () => openPlace(p),
		})),
	);

	// --- Locate ---------------------------------------------------------------

	let locating = $state(false);
	let locateNote = $state<string | null>(null);

	async function locate() {
		locateNote = null;
		locating = true;
		const found = await locateReader(navigator);
		locating = false;
		if (!found.at) {
			locateNote = m(found.note);
			return;
		}
		mapRef?.showReaderPlace({ ...found.at, accuracyM: found.accuracyM });
		mapRef?.focus(found.at, LOCATE_ZOOM);
	}

	const sheet = $derived(
		pick
			? ('selected' as const)
			: sheetState({ selected: selected !== null, layersOn: on.length, failed, loading, inView: inView.length }),
	);
	const isEmpty = $derived(sheet === 'empty');
	$effect(() => {
		const c = center;
		const r = read;
		clearTimeout(nearestTimer);
		if (!isEmpty || !c) {
			closest = [];
			return;
		}
		nearestTimer = setTimeout(() => void findClosest(c, r), 300);
		return () => clearTimeout(nearestTimer);
	});

	const summary = $derived(layerSummary(on, (id) => layerLabel[id](), m('mapBrowse.nothingShown')));
	const countLine = $derived(
		capped ? m('mapBrowse.inViewCapped', { count: inView.length }) : m('mapBrowse.inView', { count: inView.length }),
	);
	const announce = $derived(on.length === 0 ? m('mapBrowse.nothingShown') : `${countLine} · ${summary}`);

	const tagFor: Record<ItemLayer, () => string> = {
		routes: () => m('explore.tagRoute'),
		parks: () => m('explore.tagPark'),
		races: () => m('explore.tagRace'),
		events: () => m('explore.tagEvents'),
		segments: () => m('explore.tagSegment'),
		clubs: () => m('explore.tagClub'),
	};
	const emptyTitleFor: Record<ListColumnView, () => string> = {
		routes: () => m('exploreList.emptyRoutesTitle'),
		segments: () => m('exploreList.emptySegmentsTitle'),
	};
	const closestFor: Record<ListColumnView, (name: string, distance: string) => string> = {
		routes: (name, distance) => m('exploreList.closestRoute', { name, distance }),
		segments: (name, distance) => m('exploreList.closestSegment', { name, distance }),
	};
	const openFor: Record<ItemLayer, () => string> = {
		routes: () => m('explore.openRoute'),
		parks: () => m('explore.openPark'),
		races: () => m('explore.openRace'),
		events: () => m('explore.openClub'),
		segments: () => m('explore.openSegment'),
		clubs: () => m('explore.openClub'),
	};
	const lensOptions = $derived(
		LENSES.filter((l) => l !== 'friends' || signedIn).map((l) => ({
			id: l,
			label: {
				popular: m('routeHeatmap.lensPopular'),
				official: m('routeHeatmap.lensOfficial'),
				featured: m('routeHeatmap.lensFeatured'),
				friends: m('routeHeatmap.lensFriends'),
				hidden_gems: m('routeHeatmap.lensHiddenGems'),
			}[l],
			hint: {
				popular: m('routeHeatmap.lensPopularHint'),
				official: m('routeHeatmap.lensOfficialHint'),
				featured: m('routeHeatmap.lensFeaturedHint'),
				friends: m('routeHeatmap.lensFriendsHint'),
				hidden_gems: m('routeHeatmap.lensHiddenGemsHint'),
			}[l],
		})),
	);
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

{#if headed}
	<div class="run-surface" data-testid="explore-run-surface">
		<RunSurfaceTabs active="routes" />
		<RoutesViewNav view={tabView === 'segments' ? 'explore-segments' : 'routes'} />
	</div>
{/if}

<div class={{ 'under-header': headed }}>
<MapBrowsePage
	idPrefix="explore"
	{headed}
	heading={m('explore.pageTitle')}
	bind:query
	bind:filtersOpen
	searchLabel={m('explore.searchLabel')}
	layers={layerOptions}
	{on}
	onlayers={(layers) => go({ layers })}
	badgeCount={filtersBadgeCount(narrowed)}
	inView={inView.length}
	{capped}
	{sheet}
	{listOpen}
	onlist={(open) => go({ list: open }, open)}
	onretry={async () => {
		await Promise.all([loadCatalogues(), view ? loadView(view, read) : undefined]);
	}}
	resetLabel={m('explore.resetLayers')}
	onresetlayers={() => go({ layers: [...DEFAULT_LAYERS] })}
	onlocate={locate}
	onzoom={(delta) => mapRef?.zoomBy(delta)}
	{locating}
	note={locateNote ?? unreadNote ?? mineNote}
	noteAction={locateNote
		? null
		: unreadNote
			? { label: m('mapBrowse.retry'), run: askSignInAgain }
			: mineNote && mineState === 'failed'
				? { label: m('mapBrowse.retry'), run: loadMine }
				: null}
	ondismissnote={() => {
		if (locateNote) locateNote = null;
		else if (unreadNote) unreadNoteShown = false;
		else mineNoteShown = false;
	}}
	{announce}
	results={searchShown ? searchResults : undefined}
>
	{#snippet map()}
		<ParksMap
			bind:this={mapRef}
			parks={parkPins}
			label={m('explore.mapLabel')}
			memoryKey={MEMORY_KEY}
			onview={(b) => {
				view = b;
				camera = mapRef?.camera() ?? null;
				pick = null;
			}}
			{onspot}
			onparkpick={(id) => {
				const item = parkItems.find((p) => p.id === id);
				if (item) select(item);
			}}
			onready={(instance) => {
				overlays = new ExploreOverlays(instance, dark, onpick);
				if (import.meta.env.DEV) (window as unknown as { __exploreMap?: unknown }).__exploreMap = instance;
			}}
			testid="explore-map"
		/>
	{/snippet}

	{#snippet facets()}
		{#if on.includes('routes')}
			<label class="field">
				<span>{m('explore.lensLabel')}</span>
				<select
					value={narrowed.lens}
					onchange={(e) => go({ facets: { lens: e.currentTarget.value as DiscoverFilter } })}
					aria-describedby="explore-lens-hint"
					data-testid="explore-filter-lens"
				>
					{#each lensOptions as lens (lens.id)}
						<option value={lens.id}>{lens.label}</option>
					{/each}
				</select>
			</label>
			<small id="explore-lens-hint" class="field-hint">{lensOptions.find((l) => l.id === narrowed.lens)?.hint ?? ''}</small>
		{/if}
		{#if on.includes('routes') || on.includes('segments')}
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
		{/if}
		{#if on.includes('heat')}
			{#if signedIn}
				<label class="field">
					<span>{m('explore.heatSourceLabel')}</span>
					<select
						value={heatSource}
						onchange={(e) => go({ facets: { heat: e.currentTarget.value === 'mine' ? 'mine' : 'popular' } })}
						data-testid="explore-filter-heat"
					>
						<option value="popular">{m('explore.heatPopular')}</option>
						<option value="mine">{m('exploreMap.whereYouRan')}</option>
					</select>
				</label>
			{/if}
			<ListRow
				kind="toggle"
				title={m('routeHeatmap.clubs')}
				subtitle={m('explore.clubsNote')}
				checked={narrowed.clubs}
				onchange={(checked) => go({ facets: { clubs: checked } })}
				testid="explore-filter-clubs"
			/>
		{/if}
	{/snippet}

	{#snippet card()}
		{#if pick}
			<h2 class="card-title">{m('explore.which')}</h2>
			<ExploreRows rows={itemRows(pick, 'explore-pick')} cards={headed} />
			<button type="button" class="btn btn-secondary" onclick={() => (pick = null)}>{m('modal.close')}</button>
		{:else if selected}
			<div class="card-head">
				<span class="tag" style:--tag-colour={pinColour(selected.layer, dark)}>{tagFor[selected.layer]()}</span>
				<button type="button" class="close" aria-label={m('modal.close')} onclick={closeCard} data-testid="explore-card-close">
					<span class="material-symbols" aria-hidden="true">close</span>
				</button>
			</div>
			<a class="card-title-link" href={selected.href} data-testid="explore-card-title-link">
				<h2 class="card-title" data-testid="explore-card-title">{selected.name}</h2>
				<span class="material-symbols" aria-hidden="true">chevron_right</span>
			</a>
			{#if selected.official}
				<p class="card-official" data-testid="explore-card-official">{m('exploreMap.officialCourse')}</p>
			{/if}
			{#if selected.hostRun}
				<p class="card-unverified"><UnverifiedTag testid="explore-card-unverified" /></p>
			{/if}
			{#if selected.meta}<p class="card-meta">{selected.meta}</p>{/if}
			{#if selected.events}
				{const club = $derived({ clubId: selected.id, clubSlug: selected.clubSlug ?? null, hostRun: false })}
				<ul class="rows" data-testid="explore-card-events">
					{#each selected.events.slice(0, CLUB_EVENTS_SHOWN) as ev (ev.id)}
						<li>
							<a class="row" href={clubEventHref(club, ev.id)} data-testid="explore-card-event-{ev.id}">
								<span class="row-text">
									<span class="row-name">{ev.title}</span>
									{#if ev.courseName}
										<span class="row-meta" data-testid="explore-card-event-course"
											>{m('eventCourse.page.runs', { course: ev.courseName })}</span
										>
									{/if}
									<span class="row-meta">{formatClubEventStart(ev, activeFormatLocale())}</span>
								</span>
							</a>
						</li>
					{/each}
				</ul>
			{/if}
			<div class="actions">
				{#if selected.layer === 'routes' && signedIn}
					{const saved = $derived(savedIds.has(selected.id))}
					<button
						type="button"
						class="btn btn-secondary"
						aria-pressed={savesUnread && !saved ? undefined : saved}
						aria-disabled={saveBusy.has(selected.id)}
						onclick={() => selected && void toggleSave(selected)}
						data-testid="explore-card-save"
					>
						<span class="material-symbols" aria-hidden="true">{saved ? 'bookmark' : 'bookmark_add'}</span>
						{saved ? m('routeExplorer.removeFromLibrary') : m('routeExplorer.saveToLibrary')}
					</button>
				{:else}
					<button type="button" class="btn btn-secondary" onclick={() => selected && mapRef?.focus(selected, 14)}>
						{m('explore.zoomTo')}
					</button>
				{/if}
				<a class="btn btn-primary" href={selected.href} data-testid="explore-card-open"
					>{selected.hostRun ? m('groupRun.openRun') : openFor[selected.layer]()}</a
				>
			</div>
		{/if}
	{/snippet}

	{#snippet list()}
		<label class="sort">
			<span>{m('exploreMap.sortLabel')}</span>
			<select value={sort} onchange={(e) => go({ sort: e.currentTarget.value as ExploreSort })} data-testid="explore-sort">
				<option value="nearest">{m('exploreMap.sortNearest')}</option>
				<option value="most_run">{m('routeExplorer.sortMostRun')}</option>
				<option value="name">{m('exploreMap.sortName')}</option>
			</select>
		</label>
		<div class="live-region" role="status">
			{#if ticksFailed && on.includes('parks')}
				<p class="ticks-failed" data-testid="explore-ticks-failed">
					<span>{m('collections.ticksFailed')}</span>
					<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(loadTicks, ['[data-testid="explore-ticks-failed"] button', '[data-testid="explore-sort"]'])}>
						{m('mapBrowse.retry')}
					</button>
				</p>
			{/if}
		</div>
		<ExploreRows rows={itemRows(listed, 'explore-row')} cards={headed} testid={headed ? 'explore-cards' : undefined} />
	{/snippet}

	{#snippet empty()}
		{#if columnView}
			{@render columnEmpty(columnView)}
		{:else}
			{@render sheetEmpty()}
		{/if}
	{/snippet}
</MapBrowsePage>
</div>

{#snippet columnEmpty(view: ListColumnView)}
	{const near = $derived(closestForView(view, closest))}
	<EmptyState
		class="explore-list-empty"
		icon="explore"
		headingLevel={3}
		title={emptyTitleFor[view]()}
		text={near ? closestFor[view](near.name, formatDistance(near.distanceM)) : m('exploreList.emptyHint')}
		data-testid="explore-list-empty"
	>
		{#snippet actions()}
			{#if near}
				<button type="button" class="btn btn-primary" onclick={() => mapRef?.focus(near, 13)} data-testid="explore-list-show-closest">
					{m('exploreList.showOnMap')}
				</button>
			{/if}
			{#if camera}
				<a class="btn btn-secondary" href={buildRouteHref(camera)} data-testid="explore-build-here">
					<span class="material-symbols" aria-hidden="true">route</span>
					{m('explore.buildHere')}
				</a>
			{/if}
			{#if canPostRun && on.includes('events')}
				<a class="btn btn-secondary" href="/group-runs/new" data-testid="explore-post-group-run">
					<span class="material-symbols" aria-hidden="true">event</span>
					{m('groupRun.postCta')}
				</a>
			{/if}
		{/snippet}
	</EmptyState>
{/snippet}

{#snippet sheetEmpty()}
	<p>{m('explore.emptyHint')}</p>
	{#if closest.length > 0}
		<h3 class="sub">{m('explore.nearestHeading')}</h3>
		<ul class="rows" data-testid="explore-closest">
			{#each closest as c (`${c.layer}:${c.name}`)}
				<li>
					<button
						type="button"
						class="row"
						onclick={() => mapRef?.focus(c, 13)}
						data-testid="explore-closest-{c.layer}"
					>
						<span class="dot" style:background={pinColour(c.layer, dark)} aria-hidden="true"></span>
						<span class="row-text">
							<span class="row-name">{m('explore.closest', { name: c.name, distance: formatDistance(c.distanceM) })}</span>
							<span class="row-meta">{tagFor[c.layer]()} · {m('explore.showClosest')}</span>
						</span>
					</button>
				</li>
			{/each}
		</ul>
	{/if}
	<div class="empty-actions">
		{#if camera}
			<a class="btn btn-secondary" href={buildRouteHref(camera)} data-testid="explore-build-here">
				<span class="material-symbols" aria-hidden="true">route</span>
				{m('explore.buildHere')}
			</a>
		{/if}
		{#if canPostRun && on.includes('events')}
			<a class="btn btn-secondary" href="/group-runs/new" data-testid="explore-post-group-run">
				<span class="material-symbols" aria-hidden="true">event</span>
				{m('groupRun.postCta')}
			</a>
		{/if}
	</div>
{/snippet}

{#snippet searchResults()}
	<div aria-live="polite">
		{#if searching}
			<p class="search-note">{m('routeExplorer.searchingStatus')}</p>
		{/if}
	</div>
	{#if on.includes('routes')}
		<h3 class="sub">{m('explore.searchRoutesHeading')}</h3>
		{#if routesSearchFailed}
			<p class="search-note" role="alert">{m('routeExplorer.searchErrorTitle')}</p>
		{:else if !searching && foundRoutes.length === 0}
			<p class="search-note">{m('routeExplorer.emptyNoMatch')}</p>
		{:else}
			<ExploreRows rows={foundRouteRows} cards={headed} />
		{/if}
	{/if}
	<h3 class="sub">{m('explore.searchPlacesHeading')}</h3>
	{#if placesUnavailable}
		<p class="search-note" role="alert">{m('explore.searchPlacesFailed')}</p>
	{:else}
		<ExploreRows rows={foundPlaceRows} cards={headed} />
	{/if}
{/snippet}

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
	a.row {
		text-decoration: none;
	}
	.under-header :global(.explore-list-empty) {
		align-self: stretch;
		padding: var(--space-lg) var(--space-md);
	}
	.empty-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.run-surface {
		padding: var(--page-padding-y) var(--page-padding-x) 0;
	}
	.under-header {
		padding: 0 var(--page-padding-x);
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
	.card-title-link {
		display: flex;
		align-items: center;
		gap: var(--space-2xs);
		min-width: 0;
		color: inherit;
		text-decoration: none;
	}
	.card-title-link .card-title {
		min-width: 0;
		overflow-wrap: anywhere;
	}
	.card-title-link:hover .card-title {
		text-decoration: underline;
	}
	.card-title-link .material-symbols {
		flex-shrink: 0;
		margin-top: var(--space-xs);
		color: var(--color-primary);
	}
	.card-meta {
		margin: var(--space-2xs) 0 var(--space-sm);
	}
	.card-unverified {
		margin: var(--space-2xs) 0 0;
	}
	.card-official {
		margin: var(--space-2xs) 0 0;
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-primary-text);
	}
	.actions {
		display: flex;
		gap: var(--space-sm);
	}
	.actions > * {
		flex: 1;
		text-align: center;
	}
	.sub {
		margin: var(--space-sm) 0 var(--space-2xs);
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-text-secondary);
	}
	.search-note {
		margin: var(--space-2xs) 0;
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.ticks-failed {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs) var(--space-sm);
		margin: var(--space-sm) 0;
		font-size: 0.85rem;
	}
	.sort {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		margin-block: var(--space-xs);
		font-size: 0.85rem;
	}
	.field-hint {
		color: var(--color-text-secondary);
	}
</style>
