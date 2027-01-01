<script lang="ts">
	import { handsFocus, handsFocusToMap } from '#lib/util/focus_handoff.ts';
	import { BRAND_URLS } from '#lib/assets/brand.ts';
	import { onMount, onDestroy, untrack } from 'svelte';
	import maplibregl from '#lib/routes/maplibre.ts';
	import { zoomStep } from '#lib/routes/map_whole_view.ts';
	import MapControlStack from '#lib/components/MapControlStack.svelte';
	import { LOCATE_ZOOM, locateReader } from '#lib/explore/map_browse.ts';
	import { readerPlace, readerPlaceElement, type ReaderPlace } from '#lib/routes/reader_place.ts';
	import MapSheet from '#lib/components/MapSheet.svelte';
	import 'maplibre-gl/dist/maplibre-gl.css';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	const PUBLIC_MAPTILER_KEY = PUBLIC_MAPTILER_KEY_ENV ?? '';
	import { basemapIsDarkFromEnv, mapStyleUrlFromEnv } from '#lib/routes/map-style.svelte.ts';
	import { mapLiveLine } from '#lib/routes/basemap_contrast.ts';
	import { watchMapResize } from '#lib/routes/map_resize.ts';
	import { lockNorthUp } from '#lib/geo/map_north_up.ts';
	import { formatPace, formatDistance } from '#lib/core/mock-data.ts';
	import { formatDuration, formatMomentWithZone } from '#lib/format/time.ts';
	import {
		fetchRouteById,
		fetchRouteMarkers,
		fetchSafetyLivePings,
		fetchSafetyLiveRun,
		setRunExpectedReturn,
	} from '#lib/core/data.ts';
	import { parseSafetyLinkToken, SAFETY_LINK_POLL_MS } from '#lib/safety/safety_live_link.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { buildRoadbook, type RoadbookLeg } from '#lib/routes/roadbook.ts';
	import { RouteLine } from '#lib/routes/route_follow.ts';
	import type { RouteWaypoint } from '#lib/routes/route_geometry.ts';
	import { NO_COURSE_PLACE, coursePlaceAfter, nextCutoffEta } from '#lib/runs/live_cutoff_eta.ts';
	import { readSession } from '#lib/core/session.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { isEntityId } from '#lib/core/entity_id.ts';
	import { dbError } from '#lib/core/supabase_error.ts';
	import { TABLES } from '#lib/core/schema.ts';
	import { hasAcceptedConsent } from '#lib/settings/consent.svelte.ts';
	import {
		isLiveHubConfigured,
		fetchLiveSnapshot,
		openLiveWebSocket,
		type LivePing,
	} from '#lib/runs/live_hub.ts';
	import { runnerHandle, shouldRevealDisplayName } from '#lib/social/runner_handle.ts';
	import {
		freshnessFor,
		isLongSilence,
		liveElapsedS,
		liveEnding,
		raceClockS,
		type Freshness,
	} from '#lib/runs/live_freshness.ts';
	import { motionFor } from '#lib/safety/live_motion.ts';
	import {
		isFinishedStale,
		FEED_CHECK_STALE_MS,
		LIVE_POLL_FALLBACK_MS,
		QUIET_CHECK_MS,
		statusAfterHydrate,
		statusOnPing,
		type SpectatorStatus,
	} from '#lib/runs/live_spectator_status.ts';
	import {
		insertPing,
		pingTimeMs,
		traceLineCoords,
		type TracePing,
	} from '#lib/runs/live_trace.ts';
	import { m } from '#lib/i18n/store.svelte.ts';

	// audit/cookie-consent (2026-05-25): MapTiler tile fetches log
	// requester IPs per tile, so initialising MapLibre before consent
	// has been recorded leaks an EU visitor's IP to a US sub-processor
	// before any banner action. The live spectator page is anon-
	// accessible, so we gate the map init either on the global consent
	// state (banner-accepted) or on an explicit "Load map" click here.
	let mapConsented = $state(false);

	let { data } = $props();

	let mapContainer = $state<HTMLDivElement>();
	let map: maplibregl.Map;
	let runnerMarker: maplibregl.Marker;
	let stopResizeWatch: (() => void) | null = null;
	let elapsed = $state(0);
	let distance = $state(0);
	let currentPace = $state('--:--');
	// Art 9: a ping carries bpm only when the runner has health-data consent
	// on record and the live_overlay gate is open. The server strips it
	// otherwise (the live_run_pings insert trigger and the Go hub, decisions
	// § 2265), so the page shows what it is given.
	let currentBpm = $state<number | null>(null);
	let runnerName = $state<string | null>(null);
	// Owner-only "not back by X" escalation override. Only the run owner
	// viewing their own in-progress broadcast can set it; the RPC re-checks
	// ownership + in_progress, so this is a convenience gate, not the guard.
	let isOwner = $state(false);
	let expectedReturnIso = $state<string | null>(null);
	let expectedReturnInput = $state('');
	let expectedReturnUnread = $state(false);
	let savingReturn = $state(false);
	const expectedReturnDisplay = $derived(
		expectedReturnIso
			? new Date(expectedReturnIso).toLocaleString(undefined, {
					dateStyle: 'medium',
					timeStyle: 'short',
				})
			: '',
	);
	let status = $state<SpectatorStatus>('connecting');
	// A safety contact's link (decisions § 1964): the run is private, so the
	// public reads and the realtime channel show this viewer nothing. The
	// token from the fragment is the capability, checked server-side by the
	// two safety_live_* RPCs, and the feed is polled rather than subscribed.
	let safetyToken: string | null = null;
	let safetyMode = $state(false);
	let safetyPoll: ReturnType<typeof setInterval> | null = null;
	// The newest `at` seen on any ping, from any source: where the safety
	// poll and the realtime poll fallback resume from.
	let pingCursorIso: string | null = null;
	let fallbackPoll: ReturnType<typeof setInterval> | null = null;
	let transportsTornDown = false;
	let backlogDone: Promise<unknown> = Promise.resolve();
	let safetyOwnerName = $state('');
	// Freshness: the ms timestamp of the last ping we rendered, plus a
	// once-a-second clock so "updated N ago" / the stale badge recompute
	// even while no new ping arrives. Without this a runner who lost
	// signal stays a fresh green "LIVE" dot forever (the spectator /
	// SAR staleness-honesty bug).
	let lastPingAtMs = $state<number | null>(null);
	let nowMs = $state(Date.now());
	let freshnessTicker: ReturnType<typeof setInterval> | null = null;
	// Counts freshness ticks so the concluded_at re-check fires ~every 15s
	// (not every second) while live.
	let concludedCheckTick = 0;
	// Flips true on the MapLibre `load` event so the fit-to-trace effect
	// fires once the map is actually ready (not merely consented).
	let mapReady = $state(false);
	const freshness = $derived(lastPingAtMs != null ? freshnessFor(lastPingAtMs, nowMs) : null);
	const isStale = $derived(freshness?.stale ?? false);
	// When this page last heard from the server about the feed, rows or none.
	// "Nothing since then" is only the runner's silence if the page itself
	// could look (decisions § 3522).
	let feedCheckedAtMs = $state<number | null>(null);
	let feedAskedAtMs = 0;
	let hubOpen = false;
	const signalLost = $derived(status === 'live' && isLongSilence(lastPingAtMs, nowMs));
	const feedUnchecked = $derived(
		feedCheckedAtMs == null || nowMs - feedCheckedAtMs > FEED_CHECK_STALE_MS,
	);
	// True once the latest rendered ping carries the privacy-zone
	// `coarse` flag (migration 20270121_001): a ~1 km-coarsened in-zone
	// last-seen fix the DB keeps for SAR. When set, the dot is rendered
	// as approximate and a "last seen near here" badge is shown — a SAR
	// watcher must not read the dot as a precise current position.
	let lastPingCoarse = $state(false);
	// True once the latest ping is a weak-GPS fix (migration 20271112000030):
	// the recorder kept it for distance but not for its line, so it is drawn
	// as an approximate position and never joined into the trace.
	let lastPingWeak = $state(false);
	// The run's own start + conclusion instants, off the `public_runs` row an
	// anonymous spectator can already read. They anchor the race clock, which
	// is a different quantity from the ping's `elapsed_s` and used to be
	// rendered under the same label.
	let startedAtMs = $state<number | null>(null);
	let concludedAtMs = $state<number | null>(null);
	const noPosition = $derived(
		status === 'waiting-gps' && feedCheckedAtMs != null && isLongSilence(startedAtMs, nowMs),
	);

	// Next cut-off card state. Only wired when the run links a PUBLIC route
	// (public_runs nulls route_id otherwise) that carries >=1 cutoff marker.
	// `routeWaypoints` + `cutoffLegs` are seeded once on load; the runner's
	// latest position + a small recent-pings buffer drive the live ETA.
	let routeWaypoints = $state<RouteWaypoint[]>([]);
	let cutoffLegs = $state<RoadbookLeg[]>([]);
	let latestPosition = $state<{ lat: number; lng: number } | null>(null);
	let recentPings = $state<
		Array<{ distance_m: number; elapsed_s: number; at_ms: number | null }>
	>([]);
	const hasCutoffRoute = $derived(cutoffLegs.some((l) => l.cutoff != null));

	// Two windows over one buffer, deliberately different lengths: pace is
	// the last handful of pings (a live number the cut-off ETA projects
	// from), motion needs an hour to state how long a runner has been
	// standing in the same place.
	const PACE_WINDOW_PINGS = 5;
	const MOTION_BUFFER_MS = 60 * 60 * 1000;
	const MOTION_BUFFER_MAX = 1000;

	const recentPaceSecPerKm = $derived.by((): number | null => {
		const window = recentPings.slice(-PACE_WINDOW_PINGS);
		if (window.length < 2) return null;
		const oldest = window[0];
		const newest = window[window.length - 1];
		const dDist = newest.distance_m - oldest.distance_m;
		const dElapsed = newest.elapsed_s - oldest.elapsed_s;
		if (dDist <= 0) return null;
		return dElapsed / (dDist / 1000);
	});

	// A viewer joins at any point of the run and has no track to follow, so the
	// runner's own recorded distance says which lap or leg they are on: without
	// it a loop runner at the start reads as finished and an out-and-back runner
	// on the way home reads as outbound.
	const routeLine = $derived(RouteLine.of(routeWaypoints));
	// Off the line the place is held where the runner left it, so it is kept
	// from fix to fix rather than read off the newest one alone.
	let coursePlace = $state(NO_COURSE_PLACE);
	function placeRunner() {
		coursePlace = coursePlaceAfter(
			coursePlace,
			routeLine,
			latestPosition && {
				...latestPosition,
				ranM: distance,
				approximate: lastPingCoarse || lastPingWeak,
			},
		);
	}
	const distAlongRouteM = $derived(coursePlace.alongM);

	// Course progress (0..100) — how far along a linked route the runner is.
	// Only meaningful when the run follows a public route we could load
	// waypoints for; otherwise null and the bar hides.
	const courseProgressPct = $derived.by((): number | null => {
		if (distAlongRouteM == null || !routeLine) return null;
		return Math.max(0, Math.min(100, (distAlongRouteM / routeLine.totalM) * 100));
	});

	// The strip renders two different quantities that used to share one label.
	// `elapsed` is the runner's own recording timer as of the last fix: it
	// stops when they tap pause and it freezes the moment the pings do. The
	// race clock is wall time since the start — what a cut-off is measured
	// against — and needs no estimate, because `public_runs` serves
	// `started_at` to every spectator. A concluded run measures to its
	// conclusion instant, never to now, or its clock would tick forever.
	const raceClockAtMs = $derived(status === 'finished' ? concludedAtMs : nowMs);
	const raceClock = $derived(raceClockS(startedAtMs, raceClockAtMs));
	// A concluded run is frozen on its SAVED duration, so its timer is a final
	// figure rather than a reading whose currency is in doubt — the last-fix
	// qualifier would misdescribe it, and the ping backlog under a finished run
	// is always stale by the time it renders.
	const timerIsStale = $derived(status !== 'finished' && isStale);
	// Cut-off maths runs on the race clock where it is known. `liveElapsedS`
	// is the fallback for a run whose start instant we could not parse: it
	// reconstructs a lower bound on the same clock from the ping age.
	const raceElapsedS = $derived(raceClock ?? liveElapsedS(elapsed, freshness?.ageMs ?? null));

	// A runner still pinging from the same spot renders as a fresh LIVE dot
	// and, because the pace delta is zero, drops the pace readout entirely —
	// so "not moving" and "no data" looked the same. State it instead.
	const motion = $derived(
		status === 'live'
			? motionFor({
					samples: recentPings
						.filter((p) => p.at_ms != null)
						.map((p) => ({ distanceM: p.distance_m, atMs: p.at_ms as number })),
					stale: isStale,
				})
			: null,
	);

	// A concluded run has no "next" cut-off — the projection would be a live
	// claim about a runner who has already stopped.
	const eta = $derived(
		hasCutoffRoute && status === 'live'
			? nextCutoffEta({
					distAlongRouteM,
					elapsedS: raceElapsedS,
					recentPaceSecPerKm,
					legs: cutoffLegs,
					stale: isStale,
					offRoute: coursePlace.offRouteM != null,
				})
			: null,
	);
	// A stale fix says where the runner was, not that they are off the course now.
	const offRouteM = $derived(status === 'live' && !isStale ? coursePlace.offRouteM : null);
	let realtimeChannel: ReturnType<typeof supabase.channel> | null = null;
	// Go live-hub teardown handle. Held alongside `realtimeChannel`
	// because exactly one of the two transports is active per session
	// — `subscribeLive` picks based on `isLiveHubConfigured()`.
	let liveHubHandle: { close: () => void } | null = null;
	// Synchronously-readable mirror of the viewer's current Supabase
	// access token. Seeded from `getSession()` and refreshed by
	// `onAuthStateChange` (which fires on `TOKEN_REFRESHED`), so the
	// live-hub reconnect loop — which needs a token synchronously on
	// each attempt — always sees the live JWT rather than a stale one.
	// /audit/livehub May 2026 C1.
	let currentAccessToken: string | null = null;
	let authSub: { unsubscribe: () => void } | null = null;

	// Every ping received, in time order (`insertPing`), and the line drawn
	// from its precise fixes. Held as mutable module-scope state rather than
	// `$state` because MapLibre mutates the GeoJSON source directly and the
	// chrome doesn't need to re-render on every tick (only the stat strip
	// below does).
	const tracePings: TracePing[] = [];
	let traceCoords: [number, number][] = [];

	// Used to compute the initial map centre when the first ping arrives
	// so the view snaps to the runner regardless of geography.
	let centred = false;

	// Latched on a user drag (or the viewer showing their own location)
	// so the per-ping follow-cam stops yanking the view back while the
	// viewer explores the course. The re-center button clears it.
	let userPanned = $state(false);
	let sheetOpen = $state(false);
	let sheetCover = $state(0);
	// On a phone the sheet covers the map's foot, so the runner is centred in
	// the part of the map still showing; from 64rem, and on a phone on its side
	// too short for it (the queries below), it stands beside the map.
	function sheetOverMap(): number {
		const beside = '(min-width: 64rem), (max-width: 63.99rem) and (min-width: 480px) and (max-height: 23rem)';
		return window.matchMedia(beside).matches ? 0 : sheetCover;
	}
	function aboveSheet(): [number, number] {
		return [0, -sheetOverMap() / 2];
	}

	// Default centre before the first ping arrives so the map isn't
	// blank while `connecting`.
	const fallbackLat = -37.8136;
	const fallbackLng = 144.9631;

	function initials(name: string): string {
		const parts = name.trim().split(/\s+/).slice(0, 2);
		return parts.map((p) => p.charAt(0).toUpperCase()).join('') || '?';
	}

	function freshnessText(f: Freshness): string {
		switch (f.bucket) {
			case 'now':
				return m('live.updatedNow');
			case 'seconds':
				return m('live.updatedSeconds', { n: f.value });
			case 'minutes':
				return m('live.updatedMinutes', { n: f.value });
			case 'hours':
				return m('live.updatedHours', { n: f.value });
			case 'days':
				return m('live.updatedDays', { n: f.value });
			case 'unknown':
				return m('live.updatedUnknown');
		}
	}

	function ensureMarker(lat: number, lng: number) {
		if (!map) return;
		if (!runnerMarker) {
			const el = document.createElement('div');
			el.className = 'runner-dot';
			runnerMarker = new maplibregl.Marker({ element: el })
				.setLngLat([lng, lat])
				.addTo(map);
		} else {
			runnerMarker.setLngLat([lng, lat]);
		}
		// The coarse last-seen fix renders with a distinct hollow ring so
		// it reads as approximate next to the solid live dot.
		runnerMarker.getElement().classList.toggle('coarse', lastPingCoarse);
		runnerMarker.getElement().classList.toggle('weak', lastPingWeak && !lastPingCoarse);
	}

	function advanceCursor(at: string | null | undefined) {
		if (at == null) return;
		const t = Date.parse(at);
		if (!Number.isFinite(t)) return;
		if (pingCursorIso == null || t > Date.parse(pingCursorIso)) pingCursorIso = at;
	}

	// The recent-ping buffer behind the pace and motion readouts, rebuilt from
	// the ordered trace so a ping that arrives late lands in its place rather
	// than at the end. Held for an hour so a long stop can be stated as a
	// figure rather than a floor, and hard-capped so a dense backlog can't
	// grow it without bound — a cadence fast enough to hit the cap just
	// shortens the held span, which `motionFor` then reports as an "at least"
	// floor rather than a wrong figure.
	function rebuildRecentPings() {
		const next: Array<{ distance_m: number; elapsed_s: number; at_ms: number | null }> = [];
		for (let i = tracePings.length - 1; i >= 0 && next.length < MOTION_BUFFER_MAX; i--) {
			const p = tracePings[i];
			if (p.distanceM != null && p.elapsedS != null) {
				next.push({ distance_m: p.distanceM, elapsed_s: p.elapsedS, at_ms: p.atMs });
			}
		}
		next.reverse();
		const newestMs = tracePings[tracePings.length - 1]?.atMs ?? null;
		const oldestKeptMs = newestMs != null ? newestMs - MOTION_BUFFER_MS : null;
		const aged =
			oldestKeptMs == null
				? next
				: next.filter((p) => p.at_ms == null || p.at_ms >= oldestKeptMs);
		// A silence longer than the buffer would age out everything but the
		// newest ping and take the pace readout with it, so never trim below
		// the pace window.
		recentPings = aged.length >= PACE_WINDOW_PINGS ? aged : next.slice(-PACE_WINDOW_PINGS);
	}

	function pushPing(ping: {
		lat: number;
		lng: number;
		distance_m?: number | null;
		elapsed_s?: number | null;
		sent_at_ms?: number | null;
		at?: string | null;
		coarse?: boolean | null;
		weak_gps?: boolean | null;
		bpm?: number | null;
	}) {
		// Stamp from the ping's own clock — `sent_at_ms` on the Go-hub path,
		// the `at` column on the Supabase path.
		const result = insertPing(tracePings, {
			lat: ping.lat,
			lng: ping.lng,
			distanceM: ping.distance_m ?? null,
			elapsedS: ping.elapsed_s ?? null,
			bpm: typeof ping.bpm === 'number' && ping.bpm > 0 ? ping.bpm : null,
			atMs: pingTimeMs(ping.at, ping.sent_at_ms),
			coarse: ping.coarse === true,
			weakGps: ping.weak_gps === true,
		});
		if (result === 'duplicate') return;
		advanceCursor(ping.at);
		traceCoords = traceLineCoords(tracePings);
		rebuildRecentPings();

		// Stat-strip values follow the newest ping only, so a late arrival
		// redraws the line without rewinding the readout. They update
		// regardless of map readiness — a slow or failing map style fetch
		// (e.g. MapTiler down, missing key) must not stall the LIVE badge or
		// the distance / elapsed / pace readout. Map-touching calls below are
		// individually guarded.
		const newest = tracePings[tracePings.length - 1];
		if (result === 'newest') {
			if (newest.atMs != null) lastPingAtMs = newest.atMs;
			lastPingCoarse = newest.coarse;
			lastPingWeak = newest.weakGps;
			if (newest.distanceM != null) distance = newest.distanceM;
			if (newest.elapsedS != null) elapsed = newest.elapsedS;
			if (distance > 0 && elapsed > 0) currentPace = formatPace(elapsed, distance);
			currentBpm = newest.bpm;
			latestPosition = { lat: newest.lat, lng: newest.lng };
			placeRunner();
		}

		if (!map) return;
		const source = map.getSource('live-trace') as maplibregl.GeoJSONSource | undefined;
		source?.setData({
			type: 'Feature',
			properties: {},
			geometry: { type: 'LineString', coordinates: traceCoords },
		});
		if (result !== 'newest') return;
		ensureMarker(newest.lat, newest.lng);
		if (!centred) {
			map.easeTo({ center: [newest.lng, newest.lat], zoom: 15, duration: 0, offset: aboveSheet() });
			centred = true;
		} else if (!userPanned) {
			map.panTo([newest.lng, newest.lat], { animate: true, offset: aboveSheet() });
		}
	}

	type PingRow = {
		lat: number;
		lng: number;
		distance_m: number | null;
		elapsed_s: number | null;
		at: string | null;
		coarse: boolean | null;
		weak_gps: boolean | null;
		bpm: number | null;
	};

	// The table read behind the backlog, the poll fallback and the catch-up
	// after a (re)subscribe. Without a cursor: bounded, newest-first —
	// mirrors `fetchRecentRacePings` and the Go-hub's ring replay. A long
	// broadcast (48h retention @ ~5s cadence ≈ 34.5k rows) must not download
	// every row on an anon share-link load, and an ascending fetch would
	// surface the OLDEST 1000 under a PostgREST row cap, freezing the
	// spectator near the run start. With one: everything after it, oldest
	// first. Order no longer matters to the trace — `insertPing` sorts.
	async function fetchTablePings(since: string | null): Promise<PingRow[]> {
		feedAskedAtMs = Date.now();
		const base = supabase
			.from('live_run_pings')
			.select('lat, lng, distance_m, elapsed_s, at, coarse, weak_gps, bpm')
			.eq('run_id', data.id);
		const { data: rows, error } = await (since == null
			? base.order('at', { ascending: false }).limit(1000)
			: base.gt('at', since).order('at', { ascending: true }).limit(1000));
		if (error) throw dbError(error);
		return (rows ?? []) as PingRow[];
	}

	function feedAnswered() {
		feedCheckedAtMs = Date.now();
		if (tracePings.length > 0) status = statusOnPing(status);
		else if (status === 'connecting') status = 'waiting-gps';
	}

	async function pollTablePings() {
		if (transportsTornDown) return;
		try {
			const rows = await fetchTablePings(pingCursorIso);
			if (transportsTornDown) return;
			for (const row of rows) pushPing(row);
			feedAnswered();
		} catch (err) {
			console.warn('live ping poll failed', err);
		}
	}

	// Realtime is the fast path, but a channel that errors or times out
	// delivered nothing and said nothing: the spectator sat on the last
	// position for as long as the socket stayed down. Poll the table from the
	// cursor until the channel is back.
	function startFallbackPoll() {
		if (fallbackPoll || transportsTornDown) return;
		fallbackPoll = setInterval(() => void pollTablePings(), LIVE_POLL_FALLBACK_MS);
		void pollTablePings();
	}

	function stopFallbackPoll() {
		if (fallbackPoll) clearInterval(fallbackPoll);
		fallbackPoll = null;
	}

	// A socket can look open and deliver nothing, and a failed first read has
	// nobody to repeat it. Before a silence is put down to the runner, ask.
	function checkQuietFeed() {
		if (isLiveHubConfigured() && !safetyToken) {
			if (hubOpen) feedCheckedAtMs = Date.now();
			return;
		}
		if (safetyToken || fallbackPoll || transportsTornDown || !visibleRun) return;
		if (status === 'finished') return;
		if (!isStale && tracePings.length > 0) return;
		const every = feedCheckedAtMs == null ? LIVE_POLL_FALLBACK_MS : QUIET_CHECK_MS;
		if (Date.now() - feedAskedAtMs >= every) void pollTablePings();
	}

	// Null when the backlog could not be read, which is not "no pings".
	async function hydrateBacklog(): Promise<boolean | null> {
		if (safetyToken) {
			const rows = await fetchSafetyLivePings(data.id, safetyToken).catch(() => null);
			if (!rows) return null;
			for (const row of rows) pushPing(row);
			feedCheckedAtMs = Date.now();
			return rows.length > 0;
		}
		if (isLiveHubConfigured()) {
			// On the Go-hub path the full ping history is replayed over
			// the WS on connect (server.go `handleSubscribe` sends up to
			// HistoryRingSize buffered pings before streaming new ones),
			// so the trace is populated by `subscribeLive` — we must NOT
			// also seed a point from the snapshot or the first point
			// double-renders. The snapshot is fetched only to decide
			// whether the room has any data yet, which gates the demo
			// fallback. Persona round-5 runner-ultra: a crew opening the
			// page mid-run sees the whole traversed course, not one dot.
			// Forward the viewer's Supabase JWT so the Go authorizer
			// accepts the request on private runs (public runs work
			// either way). /audit/livehub May 2026 C1.
			const sess = (await readSession()).session;
			const snap = await fetchLiveSnapshot(data.id, sess?.access_token ?? null);
			return snap != null;
		}
		// Replayed oldest-first so the stat strip steps forward once per row
		// rather than landing on the newest and then sorting the rest behind it.
		const rows = await fetchTablePings(null).catch(() => null);
		if (!rows) return null;
		for (let i = rows.length - 1; i >= 0; i--) pushPing(rows[i]);
		feedCheckedAtMs = Date.now();
		return rows.length > 0;
	}

	async function pollSafetyPings() {
		if (!safetyToken) return;
		try {
			const rows = await fetchSafetyLivePings(data.id, safetyToken, pingCursorIso);
			if (transportsTornDown) return;
			for (const row of rows) pushPing(row);
			feedAnswered();
		} catch (err) {
			console.warn('safety link poll failed', err);
		}
	}

	function subscribeLive() {
		if (safetyToken) {
			safetyPoll = setInterval(() => void pollSafetyPings(), SAFETY_LINK_POLL_MS);
			return;
		}
		// Privacy-zone trust contract: pings are rendered verbatim. The
		// broadcaster's privacy zones are NOT fetched here (doing so
		// would defeat the purpose — anyone watching a public live run
		// could read off the broadcaster's home / work coordinates).
		// On the Supabase Realtime path, the single line of defence is
		// the `live_run_pings_drop_in_zone` BEFORE-INSERT trigger from
		// migration `20260618_001_clip_live_run_pings_to_privacy_zones.sql`,
		// which silently drops in-zone pings before they reach Realtime.
		// Pinned by `apps/backend/supabase/tests/rls_live_run_pings_trigger_test.sql`
		// so a future migration can't silently undo it. On the Go
		// live-hub path, the broadcaster (LiveBroadcaster) must apply
		// the same clip before it pushes to the hub — server-side
		// clipping is on the migration list (followups #13).
		if (isLiveHubConfigured()) {
			// JWT goes on the WS upgrade URL as `?token=…`; browsers can't
			// set Authorization headers on a WS upgrade. /audit/livehub C1.
			// `getToken` re-reads `currentAccessToken` on every (re)connect,
			// so a reconnect after the original token expires (~1 h)
			// authorizes with the refreshed JWT instead of looping on a
			// stale 403.
			liveHubHandle = openLiveWebSocket(data.id, {
				getToken: () => currentAccessToken,
				onPing: (p: LivePing) => {
					pushPing({
						lat: p.lat,
						lng: p.lng,
						distance_m: p.distance_m ?? null,
						elapsed_s: p.elapsed_s ?? null,
						sent_at_ms: p.sent_at_ms ?? null,
						coarse: p.coarse ?? null,
						weak_gps: p.weak_gps ?? null,
						bpm: p.bpm ?? null,
					});
					status = statusOnPing(status);
				},
				onStatus: (s) => {
					hubOpen = s === 'open';
				},
			});
			return;
		}
		realtimeChannel = supabase
			.channel(`live-run:${data.id}`)
			.on(
				'postgres_changes',
				{
					event: 'INSERT',
					schema: 'public',
					table: 'live_run_pings',
					filter: `run_id=eq.${data.id}`,
				},
				(payload) => {
					pushPing(payload.new as PingRow);
					status = statusOnPing(status);
				},
			)
			.subscribe((state) => {
				if (transportsTornDown) return;
				if (state === 'SUBSCRIBED') {
					// Anything written between the backlog read and the channel
					// going live (or while it was down) reached no one: catch up
					// from the cursor once the backlog has set it.
					stopFallbackPoll();
					void backlogDone.then(() => pollTablePings());
				} else {
					startFallbackPoll();
				}
			});
	}

	type VisibleRun = {
		user_id: string;
		started_at: string;
		duration_s: number;
		distance_m: number;
		route_id: string | null;
		// Positive terminal marker (migration 20270427_001). Non-null once
		// the recorder concluded the broadcast — the honest finish signal,
		// replacing the started_at + duration_s staleness inference.
		concluded_at: string | null;
	};
	let visibleRun: VisibleRun | null = null;

	async function ensureSafetyRunIsVisible(token: string): Promise<boolean> {
		let row: Awaited<ReturnType<typeof fetchSafetyLiveRun>> = null;
		try {
			row = await fetchSafetyLiveRun(data.id, token);
		} catch (e) {
			console.warn('[live] safety run read failed', e);
			status = 'error';
			return false;
		}
		if (!row) {
			status = 'link-closed';
			return false;
		}
		visibleRun = {
			user_id: '',
			started_at: row.started_at,
			duration_s: row.duration_s,
			distance_m: row.distance_m,
			route_id: row.route_id,
			concluded_at: null,
		};
		startedAtMs = Date.parse(row.started_at);
		concludedAtMs = null;
		safetyOwnerName = row.owner_name;
		runnerName = row.owner_name || m('live.runnerAnonymous');
		return true;
	}

	async function ensureRunIsVisible(): Promise<boolean> {
		// A mangled link is no run of ours; asked for, the server refuses it.
		if (!isEntityId(data.id)) {
			status = safetyToken ? 'link-closed' : 'not-found';
			return false;
		}
		if (safetyToken) return ensureSafetyRunIsVisible(safetyToken);
		// Visibility check: the spectator surface is a public-broadcast
		// page, so the visible-runs set is exactly what `public_runs`
		// exposes (decisions §33, migration 20260626_001).
		const { data: row, error } = await supabase
			.from('public_runs')
			.select('id, user_id, started_at, duration_s, distance_m, route_id, concluded_at')
			.eq('id', data.id)
			.maybeSingle();
		if (error) {
			console.warn('[live] run read failed', error);
			status = 'error';
			return false;
		}
		if (!row) {
			status = 'not-found';
			return false;
		}
		visibleRun = {
			user_id: row.user_id as string,
			started_at: row.started_at as string,
			duration_s: Number(row.duration_s ?? 0),
			distance_m: Number(row.distance_m ?? 0),
			route_id: (row.route_id as string | null) ?? null,
			concluded_at: (row.concluded_at as string | null) ?? null,
		};
		startedAtMs = Date.parse(visibleRun.started_at);
		concludedAtMs = visibleRun.concluded_at ? Date.parse(visibleRun.concluded_at) : null;
		if (row.user_id) {
			// `public_profile_by_id` SECURITY DEFINER RPC — replaces
			// the old anon SELECT on the public_profiles view, which
			// PostgREST exposed with bulk filter+pagination. Anon
			// callers can now only look up a profile they already know
			// the uuid for (which we do, from the public_runs row
			// above). See migration 20260530_002.
			const { data: profile } = await supabase
				.rpc('public_profile_by_id', { p_id: row.user_id }, { get: true })
				.maybeSingle();
			const dn =
				(profile as { display_name?: string | null } | null)?.display_name ??
				null;

			// Persona-hunt Round 3 finding Privacy #5. Only reveal the
			// display_name to friends (one-way follow in either
			// direction, or the runner themselves). Strangers + anon
			// see the anonymous `runnerHandle` instead so sharing a
			// live URL doesn't unmask the runner to anyone with the
			// link. Two follow-edge probes — both small index lookups
			// — gate the reveal.
			const viewerId = (await readSession()).session?.user
				?.id ?? null;
			let viewerFollowsRunner = false;
			let runnerFollowsViewer = false;
			if (viewerId && viewerId !== row.user_id) {
				const [vfr, rfv] = await Promise.all([
					supabase
						.from('user_follows')
						.select('follower_id')
						.eq('follower_id', viewerId)
						.eq('followee_id', row.user_id)
						.maybeSingle(),
					supabase
						.from('user_follows')
						.select('follower_id')
						.eq('follower_id', row.user_id)
						.eq('followee_id', viewerId)
						.maybeSingle(),
				]);
				viewerFollowsRunner = vfr.data != null;
				runnerFollowsViewer = rfv.data != null;
			}
			const reveal = shouldRevealDisplayName({
				viewerUserId: viewerId,
				runnerUserId: row.user_id as string,
				viewerFollowsRunner,
				runnerFollowsViewer,
			});
			runnerName =
				reveal && dn
					? dn
					: runnerHandle(row.user_id as string, {
							handle: (slug) => m('live.runnerHandle', { slug }),
							anonymous: m('live.runnerAnonymous')
						});

			isOwner = viewerId != null && viewerId === row.user_id;
			if (isOwner) await loadExpectedReturn();
		}
		return true;
	}

	// The owner can read their own run row (RLS), so seed the current
	// override — public_runs doesn't carry metadata.
	async function loadExpectedReturn() {
		const { data: mine, error } = await supabase
			.from(TABLES.runs)
			.select('metadata')
			.eq('id', data.id)
			.maybeSingle();
		expectedReturnUnread = error !== null;
		if (error) {
			console.warn('[live] return time read failed', error);
			return;
		}
		const stored = (mine?.metadata as Record<string, unknown> | null)?.['expected_return_at'];
		setExpectedReturnLocal(typeof stored === 'string' ? stored : null);
	}

	// datetime-local <-> ISO. The input is naive local time; convert to a
	// real instant on save and back to a local-slot string on load.
	function isoToLocalInput(iso: string): string {
		const d = new Date(iso);
		if (!Number.isFinite(d.getTime())) return '';
		const off = d.getTimezoneOffset() * 60_000;
		return new Date(d.getTime() - off).toISOString().slice(0, 16);
	}

	function setExpectedReturnLocal(iso: string | null) {
		expectedReturnUnread = false;
		expectedReturnIso = iso;
		expectedReturnInput = iso ? isoToLocalInput(iso) : '';
	}

	async function saveExpectedReturn() {
		if (savingReturn || !expectedReturnInput) return;
		const when = new Date(expectedReturnInput);
		if (!Number.isFinite(when.getTime())) return;
		if (when.getTime() <= Date.now()) {
			showToast(m('safety.expectedReturnPast'), 'error');
			return;
		}
		savingReturn = true;
		try {
			const iso = when.toISOString();
			const ok = await setRunExpectedReturn(data.id, iso);
			if (!ok) throw new Error('not updated');
			setExpectedReturnLocal(iso);
			showToast(m('safety.expectedReturnSavedToast'), 'success');
		} catch (_) {
			showToast(m('safety.expectedReturnFailed'), 'error');
		} finally {
			savingReturn = false;
		}
	}

	async function clearExpectedReturn() {
		if (savingReturn) return;
		savingReturn = true;
		try {
			const ok = await setRunExpectedReturn(data.id, null);
			if (!ok) throw new Error('not updated');
			setExpectedReturnLocal(null);
			showToast(m('safety.expectedReturnClearedToast'), 'info');
		} catch (_) {
			showToast(m('safety.expectedReturnFailed'), 'error');
		} finally {
			savingReturn = false;
		}
	}

	// Load the linked public route + its course markers and build the
	// roadbook legs ONCE, so the live ETA can re-project against a stable
	// cutoff timeline. The roadbook's cutoff `limitElapsedS` is independent
	// of `goalSeconds`, so any positive goal works — we use the run's saved
	// duration (the broadcaster's plan) and fall back to the elapsed-so-far
	// or one hour. Start clock is the run's local start time. Auxiliary —
	// wrapped so a failed route / marker fetch never disturbs the core
	// spectator surface (layered-resilience contract).
	async function loadRouteCutoffs(run: VisibleRun) {
		if (!run.route_id) return;
		try {
			const [route, markers] = await Promise.all([
				fetchRouteById(run.route_id),
				fetchRouteMarkers(run.route_id),
			]);
			const waypoints = (route?.waypoints ?? []) as RouteWaypoint[];
			if (waypoints.length < 2) return;
			const start = new Date(run.started_at);
			const startClockMin = Number.isFinite(start.getTime())
				? start.getHours() * 60 + start.getMinutes()
				: null;
			const roadbook = buildRoadbook(
				waypoints.map((w) => ({
					lat: w.lat,
					lng: w.lng,
					ele: w.elevation_m ?? null,
				})),
				markers.map((mk) => ({
					position_m: (mk as { position_m: number | null }).position_m ?? null,
					kind: mk.kind,
					label: mk.label,
					meta: mk.meta,
				})),
				{
					goalSeconds: run.duration_s || elapsed || 3600,
					startClockMin,
					model: 'even',
				},
			);
			routeWaypoints = waypoints;
			cutoffLegs = roadbook.legs;
			placeRunner();
		} catch (err) {
			console.warn('next cut-off card: route load failed', err);
		}
	}

	// Stopping the share stamps `concluded_at` too, on a row that still has no
	// result: the recording may well be going on, so that is never "finished".
	function applyEnding(run: VisibleRun) {
		const ending = liveEnding({
			concludedAtMs,
			durationS: run.duration_s,
			lastPingAtMs,
		});
		if (ending === 'finished') {
			freezeOnSavedTotals(run);
			teardownTransports();
			status = 'finished';
		} else if (ending === 'share-ended') {
			status = 'share-ended';
		} else if (status === 'share-ended') {
			status = tracePings.length > 0 ? 'live' : 'waiting-gps';
		}
	}

	// Finished/waiting boundaries live in the pure, unit-tested
	// #lib/runs/live_spectator_status helpers (issue #603).
	function freezeOnSavedTotals(run: VisibleRun) {
		distance = run.distance_m;
		elapsed = run.duration_s;
		if (distance > 0 && elapsed > 0) currentPace = formatPace(elapsed, distance);
	}

	function teardownTransports() {
		transportsTornDown = true;
		stopFallbackPoll();
		if (safetyPoll) {
			clearInterval(safetyPoll);
			safetyPoll = null;
		}
		if (realtimeChannel) {
			supabase.removeChannel(realtimeChannel);
			realtimeChannel = null;
		}
		liveHubHandle?.close();
		liveHubHandle = null;
	}

	// While live, poll the row for the positive concluded_at marker. The
	// recorder now LEAVES the pings on stop (they're bounded by the 48h
	// retention cron) so the feed no longer vanishes — it would just go
	// stale — which means "no pings" can't be the finish signal anymore.
	// concluded_at is the honest one: when it appears we freeze on the
	// saved totals and switch to the conclusion view for every transport.
	async function checkConcluded() {
		const watching = () =>
			status === 'live' ||
			status === 'waiting-gps' ||
			status === 'connecting' ||
			status === 'share-ended';
		if (!watching() || !visibleRun) return;
		if (safetyToken) {
			const still = await fetchSafetyLiveRun(data.id, safetyToken).catch(() => undefined);
			if (still === null && watching()) {
				teardownTransports();
				status = 'link-closed';
			}
			return;
		}
		const { data: row, error } = await supabase
			.from('public_runs')
			.select('started_at, concluded_at, distance_m, duration_s')
			.eq('id', data.id)
			.maybeSingle();
		if (error || !watching() || !visibleRun) return;
		if (!row) {
			// The run was public and no longer is, as when a finished run goes
			// back to the runner's private default. Its pings went with it, so
			// what follows is not a lost signal.
			status = 'share-ended';
			return;
		}
		visibleRun = {
			...visibleRun,
			started_at: (row.started_at as string | null) ?? visibleRun.started_at,
			distance_m: Number(row.distance_m ?? visibleRun.distance_m),
			duration_s: Number(row.duration_s ?? visibleRun.duration_s),
			concluded_at: (row.concluded_at as string | null) ?? null,
		};
		startedAtMs = Date.parse(visibleRun.started_at);
		concludedAtMs = visibleRun.concluded_at ? Date.parse(visibleRun.concluded_at) : null;
		applyEnding(visibleRun);
	}

	onMount(() => {
		// Honour the global banner choice. The "Load map" button below
		// is the per-page acceptance path when the banner hasn't been
		// answered yet.
		if (hasAcceptedConsent()) mapConsented = true;
		safetyToken = parseSafetyLinkToken(window.location.hash);
		safetyMode = safetyToken != null;
		// Drives the freshness readout / stale-badge transition while no
		// new ping arrives, and every ~15s re-checks the concluded_at marker
		// so a runner who stops mid-watch flips to the conclusion view
		// instead of just going stale.
		freshnessTicker = setInterval(() => {
			nowMs = Date.now();
			checkQuietFeed();
			if (++concludedCheckTick % 15 === 0) void checkConcluded();
		}, 1000);
		// Seed + keep the synchronous token mirror current. The auth
		// listener fires on TOKEN_REFRESHED, so the next reconnect picks
		// up the rotated JWT. /audit/livehub May 2026 C1.
		authSub = supabase.auth.onAuthStateChange((_event, session) => {
			currentAccessToken = session?.access_token ?? null;
		}).data.subscription;
		void openRun();
	});

	async function openRun() {
		currentAccessToken =
			(await readSession()).session?.access_token ?? null;
		if (!(await ensureRunIsVisible())) return;
		const run = visibleRun;
		if (!run) return;
		void loadRouteCutoffs(run);
		// A stamped concluded_at is the positive terminal signal and
		// wins over the pings — the recorder now keeps them, so
		// statusAfterHydrate would otherwise read a concluded run as
		// still live. isFinishedStale stays as the belt-and-braces
		// inference for older runs saved before the marker existed.
		const ending = liveEnding({ concludedAtMs, durationS: run.duration_s, lastPingAtMs });
		if (ending === 'finished' || isFinishedStale(run.started_at, run.duration_s, Date.now())) {
			freezeOnSavedTotals(run);
			// Best-effort backlog hydrate so the map still gets the
			// trace shape, but don't open realtime — the run is over.
			await hydrateBacklog();
			status = 'finished';
			return;
		}
		// Subscribe BEFORE reading the backlog: a ping written between the
		// two reached neither when the backlog came first.
		subscribeLive();
		backlogDone = hydrateBacklog();
		const read = await backlogDone;
		if (transportsTornDown) return;
		if (run.concluded_at) {
			applyEnding(run);
			if (status === 'share-ended') return;
		}
		// Not read yet: stay on "connecting" and let `checkQuietFeed` ask again.
		if (read === null && tracePings.length === 0) return;
		const hadBacklog = tracePings.length > 0 || read === true;
		const next = statusAfterHydrate({
			startedAtIso: run.started_at,
			durationS: run.duration_s,
			hadBacklog,
			nowMs: Date.now(),
		});
		if (next === 'finished') {
			// Belt-and-braces no-backlog path: no concluded_at marker
			// caught this above (an old run predating the marker, or one
			// whose pings the 48h retention cron already cleaned) and the
			// saved end has passed with no surviving pings. Freeze on the
			// saved totals — this used to fall through to the synthesised
			// demo loop (issue #603). The recorder no longer wipes pings
			// on stop, so the common just-finished case is now caught by
			// the concluded_at branch above with the trace intact.
			teardownTransports();
			freezeOnSavedTotals(run);
			status = 'finished';
			return;
		}
		if (next === 'live') status = statusOnPing(status);
		else if (status === 'connecting') status = 'waiting-gps';
	}

	async function retryOpen() {
		status = 'connecting';
		await openRun();
	}

	// Initialise once the container exists. The `{#if mapConsented}` div
	// only binds after the state flush, so a synchronous initMap() call
	// from onMount ran before `mapContainer` was set and silently left a
	// consented viewer with a blank map — the effect fires after the DOM
	// updates on both the pre-consented and "Load map" paths.
	$effect(() => {
		if (mapConsented && mapContainer) initMap();
	});

	// On a concluded run, frame the whole trace once instead of staying
	// zoomed on the last fix — the spectator's takeaway is the finished
	// route, not where the runner happened to stop. Depends on both status
	// and mapReady ($state) so it fires whichever lands last: the run may
	// be concluded before the viewer loads the map, or conclude mid-watch
	// with the map already up. Guarded so it fits once.
	let fittedTrace = false;
	// A viewer who has dragged away keeps their view when the run finishes:
	// the frame is theirs to take back from the re-centre control.
	$effect(() => {
		if (status !== 'finished' || !mapReady || fittedTrace || userPanned || !map || traceCoords.length < 2) {
			return;
		}
		fittedTrace = true;
		const bounds = traceCoords.reduce(
			(b, c) => b.extend(c),
			new maplibregl.LngLatBounds(traceCoords[0], traceCoords[0]),
		);
		try {
			map.fitBounds(bounds, {
				padding: { top: 48, left: 48, right: 48, bottom: 48 + sheetOverMap() },
				maxZoom: 16,
				duration: 600,
			});
		} catch {
			// A degenerate bounds (all points coincident) can throw; the
			// last-fix centre from map load is a fine fallback.
		}
	});

	// The sheet changes height on its grip and when a card lands, with no ping
	// to move the camera: keep the runner in the part of the map still showing.
	$effect(() => {
		void sheetCover;
		untrack(() => {
			if (!map || userPanned || !latestPosition) return;
			map.easeTo({ center: [latestPosition.lng, latestPosition.lat], offset: aboveSheet(), duration: 0 });
		});
	});

	function recentreOnRunner() {
		userPanned = false;
		if (map && latestPosition) {
			map.easeTo({ center: [latestPosition.lng, latestPosition.lat], offset: aboveSheet() });
		}
	}

	// The viewer's own place, marked; it must win over the runner follow-cam,
	// or the two camera drivers fight on every ping.
	let placeMarker: ReaderPlace | null = null;
	let locating = $state(false);
	let locateNote = $state<string | null>(null);
	let destroyed = false;
	async function showWhereIAm() {
		locateNote = null;
		locating = true;
		const found = await locateReader(navigator);
		if (destroyed) return;
		locating = false;
		if (!found.at) {
			locateNote = m(found.note);
			return;
		}
		if (!map) return;
		const at: [number, number] = [found.at.lng, found.at.lat];
		placeMarker ??= readerPlace(map, new maplibregl.Marker({ element: readerPlaceElement() }).setLngLat(at).addTo(map));
		placeMarker.show({ ...found.at, accuracyM: found.accuracyM });
		userPanned = true;
		map.easeTo({ center: at, zoom: Math.max(map.getZoom(), LOCATE_ZOOM), offset: aboveSheet() });
	}

	function loadMapNow() {
		mapConsented = true;
	}

	function prefersDarkOs(): boolean {
		return (
			typeof window !== 'undefined' &&
			window.matchMedia('(prefers-color-scheme: dark)').matches
		);
	}

	// Whether the basemap resolved for this page is dark. NOT the OS
	// preference: the map-style setting decouples the two (see
	// `basemap_contrast.ts`), and the trace's 3:1 is owed to the ground.
	function liveDarkBasemap(): boolean {
		return basemapIsDarkFromEnv(PUBLIC_MAPTILER_KEY, prefersDarkOs());
	}

	function initMap() {
		if (map || !mapContainer) return;
		map = new maplibregl.Map({
			container: mapContainer,
			// Honours PUBLIC_TILE_STYLE_URL override the same way every
			// other map surface does (decisions.md § 68).
			style: mapStyleUrlFromEnv(PUBLIC_MAPTILER_KEY, prefersDarkOs()),
			center: [fallbackLng, fallbackLat],
			zoom: 15,
		});
		// dragstart fires on user gestures only, never on panTo/jumpTo.
		map.on('dragstart', () => {
			userPanned = true;
		});
		stopResizeWatch = watchMapResize(mapContainer, map);
		lockNorthUp(map);

		map.on('load', () => {
			map.addSource('live-trace', {
				type: 'geojson',
				data: {
					type: 'Feature',
					properties: {},
					geometry: { type: 'LineString', coordinates: traceCoords },
				},
			});
			map.addLayer({
				id: 'live-trace-line',
				type: 'line',
				source: 'live-trace',
				paint: { 'line-color': mapLiveLine(liveDarkBasemap()), 'line-width': 3 },
				layout: { 'line-join': 'round', 'line-cap': 'round' },
			});
			const newest = tracePings[tracePings.length - 1];
			if (newest) {
				ensureMarker(newest.lat, newest.lng);
				map.easeTo({ center: [newest.lng, newest.lat], zoom: 15, duration: 0, offset: aboveSheet() });
				centred = true;
			}
			// Let the fit-to-trace effect run now that the map exists — it
			// frames the whole route on a concluded run.
			mapReady = true;
		});
	}

	onDestroy(() => {
		destroyed = true;
		placeMarker?.remove();
		if (freshnessTicker) clearInterval(freshnessTicker);
		teardownTransports();
		authSub?.unsubscribe();
		stopResizeWatch?.();
		map?.remove();
	});
</script>

<svelte:head>
	<title>{m('live.pageTitle')}</title>
	<meta name="description" content={m('live.pageDescription')} />
	<meta property="og:title" content={m('live.pageTitle')} />
	<meta property="og:description" content={m('live.pageDescription')} />
	<meta property="og:type" content="website" />
</svelte:head>

<!-- Public page — no sidebar, no auth required -->
<div class="live-page">
	<header class="live-header">
		<a href="/" class="live-logo">
			<img src={BRAND_URLS.logoMark} alt="" class="live-logo-mark" />
			Threkir
		</a>
		<div
			class={[
				'live-badge',
				{
					active: status === 'live' && !isStale,
					stale: (status === 'live' && isStale) || noPosition || status === 'share-ended',
					finished: status === 'finished',
					'not-found': status === 'not-found' || status === 'link-closed',
				},
			]}
		>
			{#if status === 'connecting'}
				<span class="badge-spinner" aria-hidden="true"></span>
				{m('live.badgeConnecting')}
			{:else if status === 'share-ended'}
				{m('live.badgeSharingEnded')}
			{:else if noPosition}
				{m('live.badgeNoPosition')}
			{:else if status === 'waiting-gps'}
				<span class="badge-spinner" aria-hidden="true"></span>
				{m('live.badgeWaitingGps')}
			{:else if status === 'live'}
				{#if signalLost}
					{m('live.badgeSignalLost')}
				{:else if isStale}
					{m('live.badgeStale')}
				{:else}
					<span class="pulse-dot"></span> {m('live.badgeLive')}
				{/if}
			{:else if status === 'finished'}
				{m('live.badgeFinished')}
			{:else if status === 'not-found' || status === 'link-closed'}
				{m('live.badgeNotBroadcasting')}
			{:else}
				{m('live.badgeConnectionLost')}
			{/if}
		</div>
		{#if status === 'live' && lastPingCoarse}
			<span class="approx-badge" data-testid="coarse-badge">
				<span class="material-symbols" aria-hidden="true">location_searching</span>
				{m('live.approximateBadge')}
			</span>
		{/if}
	</header>

	<!-- Shell-less routes get no <main> from +layout.svelte, so each one owns
	     its landmark — every page under /share already does. Without it this
	     page shipped no main region at all (WCAG 1.3.1). -->
	<main id="main-content">
	{#if status === 'link-closed'}
		<div class="live-empty" data-testid="safety-link-closed">
			<div class="live-empty-icon" aria-hidden="true">
				<span class="material-symbols">health_and_safety</span>
			</div>
			<h1>{m('live.safetyClosedTitle')}</h1>
			<p>{m('live.safetyClosedBody')}</p>
			<a href="/" class="btn btn-primary">{m('live.backToThrekir')}</a>
		</div>
	{:else if status === 'error'}
		<div class="live-empty" role="alert" data-testid="live-run-error">
			<div class="live-empty-icon" aria-hidden="true">
				<span class="material-symbols">satellite_alt</span>
			</div>
			<h1>{m('runDetail.loadErrorTitle')}</h1>
			<button type="button" class="btn btn-primary" onclick={handsFocus(retryOpen, '.live-empty h1')}>{m('liveEvent.retry')}</button>
			<a href="/" class="btn btn-outline">{m('live.backToThrekir')}</a>
		</div>
	{:else if status === 'not-found'}
		<div class="live-empty">
			<div class="live-empty-icon" aria-hidden="true">
				<span class="material-symbols">satellite_alt</span>
			</div>
			<h1>{m('live.notFoundTitle')}</h1>
			<p>
				{m('live.notFoundBody')}
			</p>
			<a href="/" class="btn btn-primary">{m('live.backToThrekir')}</a>
		</div>
	{:else}
		{#if safetyMode}
			<p class="safety-notice" data-testid="safety-notice">
				<span class="material-symbols" aria-hidden="true">health_and_safety</span>
				<span>
					<strong>{m('live.safetyBadge')}</strong>
					{safetyOwnerName
						? m('live.safetyNotice', { name: safetyOwnerName })
						: m('live.safetyNoticeAnonymous')}
				</span>
			</p>
		{/if}
		<div class="live-body" style:--sheet-cover="{sheetCover}px">
		<div class="live-map-wrap">
			{#if mapConsented}
				<div class="live-map" bind:this={mapContainer} role="region" aria-label={m('runMap.regionLabel')}></div>
				{#if status === 'connecting' || status === 'waiting-gps'}
					<div class="map-veil" aria-hidden="true">
						<div class="map-veil-card">
							{#if !noPosition}<span class="badge-spinner" aria-hidden="true"></span>{/if}
							<p>
								{#if noPosition}
									{m('live.noPositionTitle')}
								{:else if status === 'waiting-gps'}
									{m('live.subWaitingGps')}
								{:else}
									{m('live.waitingToStartBroadcasting')}
								{/if}
							</p>
						</div>
					</div>
				{/if}
				<MapControlStack
					idPrefix="live"
					onzoom={(d, press) => map && zoomStep(map, d, press)}
					onlocate={() => void showWhereIAm()}
					{locating}
					onwhole={recentreOnRunner}
					wholeLabel={m('live.recentre')}
					wholeIcon="location_searching"
					wholeShown={userPanned && !!latestPosition}
				/>
			{:else}
				<!--
					audit/cookie-consent (2026-05-25): MapTiler logs the
					requester IP per tile fetch. Anonymous visitors on a
					shared-link page must opt in explicitly before the
					map mounts (ePrivacy / GDPR). A "Load map" tap is the
					affirmative act that satisfies the disclosure.
				-->
				<div class="map-consent-veil">
					<div class="map-consent-card">
						<h2>{m('live.consentTitle')}</h2>
						<p>
							{m('live.consentBodyPrefix')}<strong>MapTiler</strong>{m('live.consentBodyMid')}<strong
								>{m('live.loadMap')}</strong
							>{m('live.consentBodyBeforeLink')}<a href="/cookie-notice">{m('live.consentCookieNoticeLink')}</a>{m('live.consentBodySuffix')}
						</p>
						<button type="button" class="btn btn-primary" onclick={handsFocusToMap(loadMapNow, () => mapContainer)}>
							{m('live.loadMap')}
						</button>
					</div>
				</div>
			{/if}
		</div>
		<MapSheet
			idPrefix="live"
			label={m('live.liveStatusAria')}
			state={status}
			expanded={sheetOpen}
			gripLabel={sheetOpen ? m('live.hideStats') : m('live.showStats')}
			ongrip={() => (sheetOpen = !sheetOpen)}
			bind:cover={sheetCover}
			peekMax="45%"
			turns
		>
		<div class="live-region" role="status">
			{#if locateNote}
				<p class="locate-note" data-testid="live-locate-note">{locateNote}</p>
			{/if}
		</div>
		<div class="live-region" role="status">
			{#if signalLost || noPosition || status === 'share-ended'}
				<section class="quiet-card" data-testid="quiet-card">
					<span class="material-symbols" aria-hidden="true">warning</span>
					<div>
						{#if signalLost && lastPingAtMs != null}
							<h2>{m('live.signalLostTitle')}</h2>
							<p>{m('live.lastPositionAt', { time: formatMomentWithZone(lastPingAtMs) })}</p>
							<p>{m('live.signalLostBody')}</p>
						{:else if noPosition && startedAtMs != null}
							<h2>{m('live.noPositionTitle')}</h2>
							<p>{m('live.sharingSince', { time: formatMomentWithZone(startedAtMs) })}</p>
							<p>{m('live.noPositionBody')}</p>
						{:else}
							<h2>{m('live.sharingEndedTitle')}</h2>
							{#if lastPingAtMs != null}
								<p>{m('live.lastPositionAt', { time: formatMomentWithZone(lastPingAtMs) })}</p>
							{/if}
							<p>{m('live.sharingEndedBody')}</p>
						{/if}
						{#if feedUnchecked && status !== 'share-ended'}
							<p data-testid="quiet-unchecked">{m('live.quietUnchecked')}</p>
						{/if}
					</div>
				</section>
			{/if}
		</div>
		<div class="live-strip">
			<div class="live-runner">
				<span class="avatar" aria-hidden="true">{initials(runnerName ?? 'R')}</span>
				<div class="live-runner-text">
					<span class="live-runner-name">{runnerName ?? m('live.anonymousRunner')}</span>
					<span class="live-runner-sub">
						{#if status === 'connecting'}
							{m('live.subWaitingFirstPing')}
						{:else if status === 'share-ended'}
							{m('live.sharingEndedTitle')}
						{:else if noPosition}
							{m('live.noPositionTitle')}
						{:else if status === 'waiting-gps'}
							<span data-testid="waiting-gps">{m('live.subWaitingGps')}</span>
						{:else if status === 'live'}
							{#if lastPingCoarse}
								{m('live.approximateSub')}
							{:else if lastPingWeak}
								<span data-testid="weak-gps">{freshness
										? m('live.weakGpsSubUpdated', { updated: freshnessText(freshness) })
										: m('live.weakGpsSub')}</span>
							{:else if freshness}
								{freshnessText(freshness)}
							{:else}
								{m('live.subLiveFromDevice')}
							{/if}
						{:else if status === 'finished'}
							{m('live.subRunFinished')}
						{:else}
							{m('live.subReconnecting')}
						{/if}
					</span>
				</div>
			</div>
			<div class="live-stats" role="group" aria-label={m('live.liveStatsAria')}>
				<div class="live-stat" data-testid="live-distance">
					<span class="live-stat-value">{formatDistance(distance)}</span>
					<span class="live-stat-label">{m('live.statDistance')}</span>
				</div>
				{#if status !== 'share-ended'}
					{#if raceClock != null}
						<div class="live-stat" data-testid="race-clock">
							<span class="live-stat-value">{formatDuration(raceClock)}</span>
							<span class="live-stat-label">{m('live.statRaceTime')}</span>
						</div>
					{/if}
				{/if}
				<div class={['live-stat', { frozen: timerIsStale }]} data-testid="runner-timer">
					<span class="live-stat-value">{formatDuration(elapsed)}</span>
					<span class="live-stat-label"
						>{timerIsStale ? m('live.statTimerStale') : m('live.statTimer')}</span
					>
				</div>
				<div class="live-stat" data-testid="avg-pace">
					<span class="live-stat-value">{currentPace}</span>
					<span class="live-stat-label">{m('live.statPace')}</span>
				</div>
				{#if currentBpm != null}
					<div class="live-stat" data-testid="live-heart-rate">
						<span class="live-stat-value">{m('live.bpmValue', { bpm: currentBpm })}</span>
						<span class="live-stat-label">{m('live.statHeartRate')}</span>
					</div>
				{/if}
				{#if status === 'live' && recentPaceSecPerKm != null}
					<div class="live-stat" data-testid="recent-pace">
						<span class="live-stat-value">{formatPace(recentPaceSecPerKm, 1000)}</span>
						<span class="live-stat-label"
							>{isStale ? m('live.statRecentPaceStale') : m('live.statRecentPace')}</span
						>
					</div>
				{/if}
			</div>
			{#if motion?.state === 'stopped' && motion.stoppedForMs != null}
				<p class="motion-chip" data-testid="motion-stopped">
					<span class="material-symbols" aria-hidden="true">pause_circle</span>
					{motion.atLeast
						? m('live.motionStoppedAtLeast', {
								n: Math.floor(motion.stoppedForMs / 60000),
							})
						: m('live.motionStopped', { n: Math.floor(motion.stoppedForMs / 60000) })}
				</p>
			{/if}
			{#if status === 'live' && courseProgressPct != null}
				<div
					class="course-progress"
					data-testid="course-progress"
					aria-label={m('live.courseProgress', { p: Math.round(courseProgressPct) })}
				>
					<div class="course-progress-track">
						<div class="course-progress-fill" style="width: {courseProgressPct}%"></div>
					</div>
					<span class="course-progress-label"
						>{m('live.courseProgress', { p: Math.round(courseProgressPct) })}</span
					>
				</div>
			{/if}
			<div class="live-region" role="status">
				{#if offRouteM != null}
					<p class="motion-chip off-route" data-testid="off-route">
						<span class="material-symbols" aria-hidden="true">warning</span>
						{m('live.offRoute', { d: formatDistance(offRouteM) })}
					</p>
				{/if}
			</div>
		</div>

			{#if status === 'finished'}
				<section class="conclusion-card" data-testid="conclusion-card">
					<span class="material-symbols conclusion-icon" aria-hidden="true">flag_circle</span>
					<div class="conclusion-text">
						<h2>{m('live.concludedTitle')}</h2>
						<p>{m('live.concludedBody')}</p>
					</div>
					<a href={`/share/run/${data.id}`} class="btn btn-primary conclusion-cta">
						{m('live.viewFullRun')}
					</a>
				</section>
			{/if}

			{#if hasCutoffRoute && eta?.checkpoint}
				<section
					class={[
						'cutoff-card',
						{
							on: eta.status === 'on',
							tight: eta.status === 'tight',
							behind: eta.status === 'behind',
							stale: eta.status === 'unknown' && isStale,
							expired: eta.limitPassed,
						},
					]}
					aria-label={m('live.cutoffTitle')}
				>
					<div class="cutoff-head">
						<span class="cutoff-title">{m('live.cutoffTitle')}</span>
						<span class="cutoff-checkpoint">{eta.checkpoint.label}</span>
					</div>
					<div class="cutoff-body">
						<div class="cutoff-metrics">
							{#if !eta.offRoute}
								<span class="cutoff-togo"
									>{m('live.cutoffToGo', { d: formatDistance(eta.distanceToM) })}</span
								>
							{/if}
							{#if eta.status !== 'unknown' && eta.projectedArrivalElapsedS != null}
								<span class="cutoff-eta"
									>{m('live.cutoffEta', {
										t: formatDuration(eta.projectedArrivalElapsedS),
									})}</span
								>
							{/if}
						</div>
						{#if eta.limitPassed}
							<span class="cutoff-expired" data-testid="cutoff-expired">
								{m('live.cutoffExpired')}
							</span>
						{:else if eta.requiredPaceSecPerKm != null && eta.status !== 'on'}
							<span class="cutoff-required" data-testid="cutoff-required">
								{isStale
									? m('live.cutoffRequiredPaceStale', {
											p: formatPace(eta.requiredPaceSecPerKm, 1000),
										})
									: m('live.cutoffRequiredPace', {
											p: formatPace(eta.requiredPaceSecPerKm, 1000),
										})}
							</span>
						{/if}
						{#if eta.status === 'unknown'}
							<span class="cutoff-waiting" data-testid="cutoff-waiting"
								>{isStale
									? m('live.cutoffSignalLost')
									: eta.offRoute
										? m('live.cutoffOffRoute')
										: m('live.cutoffWaitingSignal')}</span
							>
						{:else if eta.marginS != null}
							<span class="cutoff-chip">
								{#if eta.status === 'behind'}
									{m('live.cutoffBehind', { n: formatDuration(Math.abs(eta.marginS)) })}
								{:else}
									{m('live.cutoffAhead', { n: formatDuration(Math.abs(eta.marginS)) })}
								{/if}
							</span>
						{/if}
					</div>
				</section>
			{/if}

			{#if isOwner && status !== 'finished'}
				<section class="return-card" data-testid="expected-return-card">
					<div class="return-head">
						<span class="material-symbols" aria-hidden="true">notifications_active</span>
						<div>
							<h2>{m('safety.expectedReturnTitle')}</h2>
							<p class="return-intro">{m('safety.expectedReturnIntro')}</p>
						</div>
					</div>
					{#if expectedReturnUnread}
						<p class="return-unread" role="alert" data-testid="expected-return-unread">
							<span>{m('safety.expectedReturnUnread')}</span>
							<button
								type="button"
								class="btn btn-outline btn-sm"
								onclick={handsFocus(loadExpectedReturn, '[data-testid="expected-return-input"]')}
							>{m('safety.retry')}</button>
						</p>
					{/if}
					<div class="return-controls">
						<input
							type="datetime-local"
							class="return-input"
							bind:value={expectedReturnInput}
							aria-label={m('safety.expectedReturnLabel')}
							data-testid="expected-return-input"
						/>
						<button
							class="btn btn-primary"
							onclick={saveExpectedReturn}
							disabled={!expectedReturnInput}
							aria-disabled={savingReturn}
							data-testid="expected-return-set"
						>
							{m('safety.expectedReturnSave')}
						</button>
						{#if expectedReturnIso}
							<button
								class="btn btn-outline"
								onclick={handsFocus(clearExpectedReturn, '[data-testid="expected-return-input"]')}
								aria-disabled={savingReturn}
								data-testid="expected-return-clear"
							>
								{m('safety.expectedReturnClear')}
							</button>
						{/if}
					</div>
					{#if expectedReturnIso}
						<p class="return-active" data-testid="expected-return-active">
							{m('safety.expectedReturnActive', { time: expectedReturnDisplay })}
						</p>
					{/if}
				</section>
			{/if}
		</MapSheet>
		</div>
	{/if}
	</main>
</div>

<style>
	.live-page {
		display: flex;
		flex-direction: column;
		height: 100vh;
		background: var(--color-bg);
	}

	/* The landmark sits between .live-page's column and the rows that depend on
	 * it — .live-map-wrap is `flex: 1` against the page height — so it has to
	 * carry the column itself, or the map resolves against nothing and its
	 * controls land off-screen. `min-width: 0` for the § 535 reason: a flex
	 * item defaults to `min-width: auto` and floors at its content's
	 * min-content width, which is the page ceasing to be a function of the
	 * viewport. */
	.live-page > main {
		display: flex;
		flex-direction: column;
		flex: 1;
		min-height: 0;
		min-width: 0;
	}

	.live-header {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-xs) var(--space-sm);
		justify-content: space-between;
		align-items: center;
		padding: var(--space-md) var(--space-xl);
		border-bottom: 1px solid var(--color-border);
		background: var(--color-surface);
	}
	@media (max-width: 19.99rem) {
		.live-header {
			padding-inline: var(--space-md);
		}
	}

	.live-logo {
		font-weight: 700;
		font-size: 1.25rem;
		color: var(--color-primary-text);
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		text-decoration: none;
	}
	.live-logo-mark {
		width: 2rem;
		height: 2rem;
		border-radius: var(--radius-md);
		display: block;
		object-fit: cover;
	}

	.live-badge {
		display: inline-flex;
		align-items: center;
		gap: var(--space-xs);
		padding: var(--space-xs) var(--space-md);
		border-radius: 9999px;
		font-size: 0.75rem;
		font-weight: 700;
		text-transform: uppercase;
		letter-spacing: 0.05em;
		background: var(--color-bg-secondary);
		color: var(--color-text-secondary);
		border: 1px solid var(--color-border);
	}

	.live-badge.active {
		background: var(--color-success-light);
		color: var(--color-success-text);
		border-color: color-mix(in srgb, var(--color-success) 35%, transparent);
	}

	.live-badge.stale {
		background: color-mix(in srgb, var(--color-warning) 18%, transparent);
		color: var(--color-warning-text);
		border-color: color-mix(in srgb, var(--color-warning) 35%, transparent);
	}

	.live-badge.not-found {
		background: var(--color-danger-light);
		color: var(--color-danger-text);
		border-color: color-mix(in srgb, var(--color-danger) 35%, transparent);
	}

	.live-badge.finished {
		background: var(--color-bg-secondary);
		color: var(--color-text-secondary);
		border-color: var(--color-border);
	}

	.pulse-dot {
		width: 8px;
		height: 8px;
		border-radius: 50%;
		background: var(--color-success);
		animation: pulse 1.5s ease-in-out infinite;
	}
	.badge-spinner {
		width: 10px;
		height: 10px;
		border-radius: 50%;
		border: 2px solid currentColor;
		border-top-color: transparent;
		animation: spin 0.9s linear infinite;
		display: inline-block;
	}
	@keyframes pulse {
		0%, 100% { opacity: 1; }
		50% { opacity: 0.3; }
	}
	@keyframes spin {
		to { transform: rotate(360deg); }
	}

	.live-empty {
		flex: 1;
		display: flex;
		flex-direction: column;
		align-items: center;
		justify-content: center;
		text-align: center;
		padding: var(--space-2xl) var(--space-xl);
		gap: var(--space-md);
		color: var(--color-text-secondary);
	}

	.live-empty-icon {
		width: 4rem;
		height: 4rem;
		border-radius: 50%;
		background: var(--color-bg-secondary);
		border: 1px solid var(--color-border);
		display: flex;
		align-items: center;
		justify-content: center;
		margin-bottom: var(--space-xs);
	}
	.live-empty-icon .material-symbols {
		font-size: 2rem;
		color: var(--color-text-tertiary);
	}

	.live-empty h1 {
		font-size: 1.6rem;
		color: var(--color-text);
		margin: 0;
		font-weight: 800;
	}

	.return-unread {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin: var(--space-sm) 0;
		color: var(--color-text-secondary);
	}

	.live-empty p {
		max-width: 32rem;
		margin: 0;
		line-height: 1.5;
	}

	.live-strip {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-lg);
		padding: var(--space-sm) 0 var(--space-md);
		background: var(--color-surface);
		border-bottom: 1px solid var(--color-border);
		flex-wrap: wrap;
		/* Container query target — lets the inner stats row adapt
		 * to the strip's actual width regardless of viewport
		 * (forward-compat if the page ever gains a side panel). */
		container-type: inline-size;
		container-name: live-strip;
	}

	.live-runner {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		min-width: 0;
	}
	.avatar {
		width: 2.75rem;
		height: 2.75rem;
		border-radius: 50%;
		background: var(--color-primary-light);
		color: var(--color-primary-text);
		display: inline-flex;
		align-items: center;
		justify-content: center;
		font-weight: 800;
		font-size: 0.95rem;
		letter-spacing: 0.02em;
		flex-shrink: 0;
	}
	.live-runner-text {
		display: flex;
		flex-direction: column;
		min-width: 0;
	}
	.live-runner-name {
		font-weight: 700;
		font-size: 1rem;
		color: var(--color-text);
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.live-runner-sub {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}

	.live-stats {
		display: flex;
		gap: var(--space-2xl);
		align-items: center;
		/* Independent values, so a row that no longer fits should reflow rather
		 * than push the strip's padding box open: without these the row sits at
		 * its min-content width and overflows the strip it lives in. */
		flex-wrap: wrap;
		justify-content: flex-end;
		min-width: 0;
	}

	.live-stat {
		display: flex;
		flex-direction: column;
		align-items: flex-end;
		min-width: 4.5rem;
	}

	.live-stat-value {
		font-size: 1.5rem;
		font-weight: 800;
		font-variant-numeric: tabular-nums;
		letter-spacing: -0.01em;
		line-height: 1.05;
	}

	.live-stat-label {
		font-size: var(--font-size-section-label);
		color: var(--color-text-tertiary);
		text-transform: uppercase;
		letter-spacing: 0.08em;
		font-weight: 600;
		margin-top: var(--space-2xs);
	}
	/* The runner's timer stopped at the last fix. Recede it so the ticking
	 * race clock beside it is unmistakably the live one — the two figures
	 * diverge by the whole length of a dead zone, and a spectator must be
	 * able to see at a glance which of them is still moving. */
	.live-stat.frozen .live-stat-value {
		color: var(--color-text-secondary);
	}

	@media (max-width: 48rem) {
		.live-strip {
			flex-flow: column nowrap;
			align-items: stretch;
			gap: var(--space-md);
		}
		.live-stats {
			justify-content: space-around;
			gap: var(--space-md);
		}
		.live-stat {
			align-items: center;
		}
	}

	/* Container-query mirror of the viewport rule above. Triggers
	 * when the strip itself goes narrow (i.e. parent gives it less
	 * room) even if the viewport is wide. Matches the panel-
	 * polish pattern from /runs/[id] + /routes/[id]. */
	@container live-strip (max-width: 36rem) {
		.live-stat-value {
			font-size: 1.25rem;
		}
		.live-stats {
			gap: var(--space-md);
		}
	}
	@container live-strip (max-width: 28rem) {
		.live-stat {
			min-width: 3rem;
		}
		.live-stat-value {
			font-size: 1.1rem;
		}
		.live-runner-name {
			font-size: 0.9rem;
		}
	}

	/* Neutral, not alarming: a stopped runner is at an aid station far more
	   often than they are in trouble, and the surface states the fact
	   without grading it. */
	.motion-chip {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		margin: 0;
		padding: 0 0 var(--space-md);
		font-size: 0.8125rem;
		font-weight: 600;
		color: var(--color-text-secondary);
		font-variant-numeric: tabular-nums;
	}
	.motion-chip .material-symbols {
		font-size: 1.125rem;
	}
	.motion-chip.off-route {
		color: var(--color-warning-text);
	}

	.course-progress {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: 0 0 var(--space-md);
		flex-wrap: wrap;
		min-width: 0;
	}
	.course-progress-track {
		flex: 1;
		height: 6px;
		border-radius: 999px;
		background: var(--color-fill-subtle);
		overflow: hidden;
	}
	.course-progress-fill {
		height: 100%;
		border-radius: 999px;
		background: var(--color-primary);
		transition: width 0.4s ease;
	}
	.course-progress-label {
		font-size: 0.75rem;
		font-weight: 700;
		color: var(--color-text-tertiary);
		font-variant-numeric: tabular-nums;
		white-space: nowrap;
	}

	.quiet-card {
		display: flex;
		align-items: flex-start;
		gap: var(--space-sm);
		padding: var(--space-md);
		border-bottom: 1px solid var(--color-border);
		border-inline-start: 4px solid var(--color-warning);
	}
	.quiet-card .material-symbols {
		color: var(--color-warning-text);
		flex-shrink: 0;
	}
	.quiet-card h2 {
		margin: 0;
		font-size: 1.05rem;
		font-weight: 800;
	}
	.quiet-card p {
		margin: var(--space-2xs) 0 0;
		font-size: 0.85rem;
		line-height: 1.5;
		color: var(--color-text-secondary);
	}

	.conclusion-card {
		display: flex;
		align-items: center;
		gap: var(--space-lg);
		padding: var(--space-md);
		background: var(--color-surface);
		border-bottom: 1px solid var(--color-border);
		border-inline-start: 4px solid var(--color-success);
	}
	.conclusion-icon {
		font-size: 2rem;
		color: var(--color-success-text);
		flex-shrink: 0;
	}
	.conclusion-text {
		flex: 1;
		min-width: 0;
	}
	.conclusion-text h2 {
		margin: 0;
		font-size: 1.05rem;
		font-weight: 800;
	}
	.conclusion-text p {
		margin: var(--space-2xs) 0 0;
		font-size: 0.85rem;
		color: var(--color-text-tertiary);
	}
	.conclusion-cta {
		flex-shrink: 0;
	}
	@media (max-width: 48rem) {
		.conclusion-card {
			flex-wrap: wrap;
		}
		.conclusion-cta {
			width: 100%;
			text-align: center;
		}
	}

	.cutoff-card {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
		padding: var(--space-md);
		background: var(--color-surface);
		border-bottom: 1px solid var(--color-border);
		border-inline-start: 4px solid var(--color-border);
	}
	.cutoff-card.on {
		border-inline-start-color: var(--color-success);
	}
	.cutoff-card.tight {
		border-inline-start-color: var(--color-warning);
	}
	.cutoff-card.behind {
		border-inline-start-color: var(--color-danger);
	}
	/* Signal-lost state: the projection is suppressed because the last fix
	 * is stale, so the card reads amber-delayed — matching the header
	 * DELAYED badge — rather than a neutral "still computing" grey. */
	.cutoff-card.stale {
		border-inline-start-color: var(--color-warning);
	}
	.cutoff-card.stale .cutoff-waiting {
		color: var(--color-warning-text);
		font-style: normal;
		font-weight: 600;
	}
	/* An expired limit outranks every other edge state, including the amber
	 * stale one: the deadline is gone whether or not the fix is current, and
	 * that is the fact the crew at the checkpoint is deciding on. Declared
	 * after `.stale` so it wins at equal specificity. */
	.cutoff-card.expired {
		border-inline-start-color: var(--color-danger);
	}
	.cutoff-head {
		display: flex;
		align-items: baseline;
		gap: var(--space-sm);
		flex-wrap: wrap;
	}
	.cutoff-title {
		font-size: var(--font-size-section-label);
		text-transform: uppercase;
		letter-spacing: 0.08em;
		font-weight: 700;
		color: var(--color-text-tertiary);
	}
	.cutoff-checkpoint {
		font-size: 1rem;
		font-weight: 700;
		color: var(--color-text);
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.cutoff-body {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-md);
		flex-wrap: wrap;
	}
	.cutoff-metrics {
		display: flex;
		align-items: baseline;
		gap: var(--space-md);
		font-variant-numeric: tabular-nums;
		color: var(--color-text-secondary);
		font-size: 0.92rem;
	}
	.cutoff-togo {
		font-weight: 700;
		color: var(--color-text);
	}
	.cutoff-chip {
		display: inline-flex;
		align-items: center;
		padding: var(--space-2xs) var(--space-md);
		border-radius: 9999px;
		font-size: 0.78rem;
		font-weight: 700;
		font-variant-numeric: tabular-nums;
		background: var(--color-bg-secondary);
		color: var(--color-text-secondary);
		border: 1px solid var(--color-border);
	}
	.cutoff-card.on .cutoff-chip {
		background: var(--color-success-light);
		color: var(--color-success-text);
		border-color: color-mix(in srgb, var(--color-success) 35%, transparent);
	}
	.cutoff-card.tight .cutoff-chip {
		background: color-mix(in srgb, var(--color-warning) 18%, transparent);
		color: var(--color-warning-text);
		border-color: color-mix(in srgb, var(--color-warning) 35%, transparent);
	}
	.cutoff-card.behind .cutoff-chip {
		background: var(--color-danger-light);
		color: var(--color-danger-text);
		border-color: color-mix(in srgb, var(--color-danger) 35%, transparent);
	}
	.cutoff-waiting {
		font-size: 0.8rem;
		color: var(--color-text-tertiary);
		font-style: italic;
	}
	.cutoff-expired {
		display: inline-flex;
		align-items: center;
		padding: var(--space-2xs) var(--space-md);
		border-radius: 9999px;
		font-size: 0.78rem;
		font-weight: 700;
		background: var(--color-danger-light);
		color: var(--color-danger-text);
		border: 1px solid color-mix(in srgb, var(--color-danger) 35%, transparent);
	}
	.cutoff-required {
		font-size: 0.8rem;
		font-weight: 700;
		font-variant-numeric: tabular-nums;
		color: var(--color-text-secondary);
	}

	.return-card {
		margin: 0 0 var(--space-md);
		padding: var(--space-md) var(--space-lg);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg, 12px);
		background: var(--color-surface);
	}
	.return-head {
		display: flex;
		align-items: flex-start;
		gap: var(--space-sm);
	}
	.return-head .material-symbols {
		color: var(--color-primary);
		flex-shrink: 0;
	}
	.return-head h2 {
		margin: 0;
		font-size: 1rem;
	}
	.return-intro {
		margin: var(--space-2xs) 0 0;
		font-size: 0.84rem;
		line-height: 1.5;
		color: var(--color-text-secondary);
	}
	.return-controls {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-top: var(--space-md);
	}
	.return-input {
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md, 8px);
		font-size: 0.9rem;
		background: var(--color-bg);
		color: var(--color-text);
	}
	.return-active {
		margin: var(--space-md) 0 0;
		font-size: 0.84rem;
		font-weight: 600;
		color: var(--color-primary-text);
	}

	.live-body {
		flex: 1;
		position: relative;
		display: grid;
		grid-template-columns: minmax(0, 1fr);
		grid-template-rows: minmax(0, 1fr);
		min-height: 0;
	}
	.live-map-wrap {
		position: relative;
		min-height: 0;
	}
	.live-map-wrap :global(.maplibregl-ctrl-bottom-left),
	.live-map-wrap :global(.maplibregl-ctrl-bottom-right) {
		bottom: var(--sheet-cover, 0px);
	}
	@media (min-width: 64rem) {
		.live-body {
			grid-template-columns: minmax(20rem, 26rem) minmax(0, 1fr);
			gap: var(--space-md);
			padding: var(--space-md);
		}
		.live-map-wrap {
			grid-column: 2;
			grid-row: 1;
			--sheet-cover: 0px;
		}
	}
	/* A phone on its side whose screen is short for its text: the stats take
	   the start half and the map the other, as on the park page. The sheet's
	   own query (MapSheet's `turns`) is the same. */
	@media (max-width: 63.99rem) and (min-width: 480px) and (max-height: 23rem) {
		.live-body {
			grid-template-columns: repeat(2, minmax(0, 1fr));
		}
		.live-map-wrap {
			grid-column: 2;
			grid-row: 1;
			--sheet-cover: 0px;
		}
	}
	.live-map {
		position: absolute;
		inset: 0;
	}
	.map-veil {
		position: absolute;
		inset: 0;
		display: flex;
		align-items: center;
		justify-content: center;
		pointer-events: none;
		background: color-mix(in srgb, var(--color-bg) 35%, transparent);
	}
	.map-veil-card {
		display: inline-flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		box-shadow: var(--shadow-md);
		color: var(--color-text-secondary);
		font-size: 0.88rem;
	}
	.map-veil-card p {
		margin: 0;
	}
	.map-consent-veil {
		position: absolute;
		inset: 0;
		display: flex;
		align-items: center;
		justify-content: center;
		background: var(--color-bg);
		padding: var(--space-md);
		padding-block-end: calc(var(--sheet-cover, 0px) + var(--space-md));
	}
	.map-consent-card {
		max-width: 30rem;
		padding: var(--space-lg);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		box-shadow: var(--shadow-md);
		text-align: start;
	}
	.map-consent-card h2 { margin: 0 0 var(--space-sm); font-size: 1.1rem; }
	.map-consent-card p { margin: 0 0 var(--space-md); line-height: 1.5; color: var(--color-text-secondary); font-size: 0.92rem; }

	:global(.runner-dot) {
		width: 16px;
		height: 16px;
		border-radius: 50%;
		background: var(--color-primary);
		border: 3px solid var(--color-surface);
		box-shadow: 0 0 0 4px color-mix(in srgb, var(--color-primary) 30%, transparent),
			0 2px 6px rgba(0, 0, 0, 0.3);
	}

	/* Coarse last-seen marker: a hollow amber ring with a wide soft halo,
	 * deliberately distinct from the solid live dot so a SAR watcher reads
	 * it as an approximate ~1 km cell, not a precise current position. */
	:global(.runner-dot.coarse) {
		width: 22px;
		height: 22px;
		background: transparent;
		border-color: var(--color-warning);
		box-shadow: 0 0 0 8px color-mix(in srgb, var(--color-warning) 22%, transparent),
			0 2px 6px rgba(0, 0, 0, 0.3);
	}

	/* Weak-GPS fix: the live dot inside a wide translucent halo, so the
	 * position reads as "somewhere around here" without borrowing the amber
	 * of the privacy-zone last-seen. */
	:global(.runner-dot.weak) {
		box-shadow: 0 0 0 14px color-mix(in srgb, var(--color-primary) 18%, transparent),
			0 2px 6px rgba(0, 0, 0, 0.3);
	}

	.approx-badge {
		display: inline-flex;
		align-items: center;
		gap: var(--space-2xs);
		margin-inline-start: var(--space-sm);
		padding: var(--space-xs) var(--space-md);
		border-radius: 9999px;
		font-size: 0.72rem;
		font-weight: 700;
		text-transform: uppercase;
		letter-spacing: 0.04em;
		background: color-mix(in srgb, var(--color-warning) 18%, transparent);
		color: var(--color-warning-text);
		border: 1px solid color-mix(in srgb, var(--color-warning) 35%, transparent);
	}
	.approx-badge .material-symbols {
		font-size: 1rem;
	}
	.locate-note {
		margin: 0 0 var(--space-sm);
		color: var(--color-text-secondary);
	}

	.safety-notice {
		display: flex;
		align-items: flex-start;
		gap: var(--space-sm);
		margin: 0;
		padding: var(--space-sm) var(--space-xl);
		background: var(--color-surface);
		border-bottom: 1px solid var(--color-border);
		font-size: 0.85rem;
	}
	.safety-notice .material-symbols {
		font-size: 1.1rem;
		flex: none;
	}
</style>
