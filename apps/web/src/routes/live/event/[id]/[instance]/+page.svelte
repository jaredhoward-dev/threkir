<script lang="ts">
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import LongList, { type RowTools } from '#lib/components/LongList.svelte';
	import { steppedClock } from '#lib/util/long_list.ts';
	import { selfTimedBoard } from '#lib/races/race_start_modes.ts';
	import type * as GeoJSON from 'geojson';
	import HelpLink from '#lib/components/help/HelpLink.svelte';
	import { onMount, onDestroy } from 'svelte';
	import { componentLifetime } from '#lib/core/component_lifetime.ts';
	import { activeFormatLocale, formatDuration as baseDuration } from '#lib/format/time.ts';
	import { page } from '$app/state';
	import maplibregl from '#lib/routes/maplibre.ts';
	import MapControlStack from '#lib/components/MapControlStack.svelte';
	import 'maplibre-gl/dist/maplibre-gl.css';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	const PUBLIC_MAPTILER_KEY = PUBLIC_MAPTILER_KEY_ENV ?? '';
	import {
		basemapIsDarkFromEnv,
		getMapStyle,
		mapStyleUrlFromEnv as mapStyleUrl,
	} from '#lib/routes/map-style.svelte.ts';
	import {
		mapAccentColour,
		mapLabelHalo,
		mapLabelInk,
		mapOverlayOutline,
	} from '#lib/routes/basemap_contrast.ts';
	import { watchMapResize } from '#lib/routes/map_resize.ts';
	import { lockNorthUp } from '#lib/geo/map_north_up.ts';
	import { FramedView, zoomStep } from '#lib/routes/map_whole_view.ts';
	import { readSession } from '#lib/core/session.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { queryChunked } from '#lib/social/feed_merge.ts';
	import { readGroup } from '#lib/core/read_group.ts';
	import {
		fetchRecentRacePings,
		fetchLatestRacePings,
		fetchRaceBoardChanges,
		fetchRaceSession,
		fetchEventById,
		fetchEventResults,
		fetchEventCourses,
		fetchAttendeeCourses,
		fetchCourseLinesForOccurrence,
		type CourseLinesRow,
		type RacePingRow,
		type RaceTrailPoint,
		type RaceSessionRow,
		type EventResultWithUser
	} from '#lib/core/data.ts';
	import type { EventWithMeta } from '#lib/types.ts';
	import type { RealtimeChannel } from '@supabase/supabase-js';
	import { formatDistance, fmtPace } from '#lib/format/units.svelte.ts';
	import { hasAcceptedConsent } from '#lib/settings/consent.svelte.ts';
	import { runnerHandle, shouldRevealDisplayName } from '#lib/social/runner_handle.ts';
	import { freshnessFor, type Freshness } from '#lib/runs/live_freshness.ts';
	import { CoalescingRefetcher } from '#lib/runs/live_refetch.ts';
	import { RaceNames, type RaceNamesRead } from '#lib/runs/race_names.ts';
	import { NO_BOARD_MARK, readBoard, type BoardMark } from '#lib/runs/race_board.ts';
	import { RACE_TRAIL_ROWS } from '#lib/runs/race_leaderboard.ts';
	import {
		BoardPace,
		LIVE_BOARD_POLL_CAP_MS,
		LIVE_BOARD_POLL_MS,
		RACE_REARM_POLL_CAP_MS,
		RACE_REARM_POLL_MS,
		RACE_RESULTS_LAST_TRIES,
		RACE_RESULTS_POLL_CAP_MS,
		RACE_RESULTS_POLL_FOR_MS,
		RACE_RESULTS_POLL_MS,
		raceRearmMs,
		startRacePoll
	} from '#lib/runs/race_poll.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { withoutFinalStop } from '#lib/i18n/sentence_join.ts';
	import { handsFocus, handsFocusToMap } from '#lib/util/focus_handoff.ts';
	import {
		finishMethodBadge,
		groupResultsByCourse,
		groupRunnersByCourse,
		type EventCourse
	} from '#lib/social/event_courses.ts';
	import { isAthleticCategory } from '#lib/social/event_category.ts';
	import { courseGate } from '#lib/races/course_gates.ts';
	import { addCourseGateLayers, type DrawnGate } from '#lib/races/course_gate_layers.ts';

	let eventId = $derived(page.params.id as string);
	let instance = $derived(decodeURIComponent(page.params.instance as string));

	let event = $state<EventWithMeta | null>(null);
	let race = $state<RaceSessionRow | null>(null);
	// A race changed to a class or social event keeps its race rows, which its
	// own page does not show either.
	let noRace = $derived(event !== null && !isAthleticCategory(event.category));
	// The status the race is in on the server clock (race_sessions_redacted):
	// a scheduled race whose GO has passed is live before the job moves it.
	let raceStatus = $derived(race?.effective_status ?? race?.status ?? null);
	let recentPings = $state<RaceTrailPoint[]>([]);
	let leaderPings = $state<RacePingRow[]>([]);
	let results = $state<EventResultWithUser[]>([]);
	// Courses of a multi-course race: one finisher board per course.
	let courses = $state<EventCourse[]>([]);
	// Every course's start and finish lines (#1305), from the race's frozen
	// copy once it has one: the lines the runners are crossing.
	let courseLines = $state<CourseLinesRow[]>([]);
	let liveGates = $derived.by<DrawnGate[]>(() => {
		const out: DrawnGate[] = [];
		for (const row of courseLines) {
			const s = courseGate(row, 'start');
			const f = courseGate(row, 'finish');
			if (s) out.push({ which: 'start', gate: s, courseId: row.course_id });
			if (f) out.push({ which: 'finish', gate: f, courseId: row.course_id });
		}
		return out;
	});
	// Each runner's RSVP'd course, which splits the on-course board the way
	// the finisher boards are split. Read only for a multi-course race.
	let courseByUser = $state<Map<string, string>>(new Map());
	let profiles = $state<Map<string, { display_name: string | null }>>(new Map());
	// Rows drawn wherever they stand on a long board: the viewer's own and those
	// of runners they follow.
	let viewer = $state<string | null>(null);
	let followed = $state.raw<ReadonlySet<string>>(new Set());
	let nowTick = $state(Date.now());
	let offScreenTick = $derived(steppedClock(nowTick));
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let resultsFailed = $state(false);
	let eventFailed = $state(false);
	let raceFailed = $state(false);
	let pingsFailed = $state(false);
	// The poll behind the results of a finished race has run its time.
	let resultsPollEnded = $state(false);

	let channel: RealtimeChannel | null = null;
	let listening = $state(false);
	// The channel says it has joined, which it also says of a subscription the
	// server refused, so results are read behind it all the same.
	let joined = false;
	let retries = $state(0);
	let boardReadAt = 0;
	let boardMark = NO_BOARD_MARK;
	let trailsReadAt = 0;
	let resultsReadAt = 0;
	let splitReadAt = 0;
	let splitAskedFor = new Set<string>();
	let raceReadAt = 0;
	// The channel joined or dropped: rows written around it never arrive, so
	// the next beat asks whatever the age of what is on screen.
	let missedRows = false;
	let boardPace = new BoardPace(Date.now());
	let raceTurn = 0;

	// The poll, Retry and the last read of a finished race can overlap; the
	// newest one asked wins, so the board cannot step backward. Built in
	// subscribe(), disposed on destroy.
	let pingRefetcher: CoalescingRefetcher<{
		recent: RaceTrailPoint[];
		leaders: RacePingRow[];
		mark: BoardMark;
		byUser: Map<string, string>;
		profiles: Map<string, { display_name: string | null }>;
	}> | null = null;

	// Coalesces the results refetch. Postgres replication emits one change
	// event per ROW, so the organiser's one-statement results import (a mass-participation field is
	// thousands of rows) arrives here as thousands of separate triggers — each
	// of which re-read the whole unbounded results set and rebuilt every
	// profile. Built in subscribe(), disposed on destroy.
	let resultsRefetcher: CoalescingRefetcher<{
		rows: EventResultWithUser[];
		profiles: Map<string, { display_name: string | null }>;
	}> | null = null;

	const prefersDark =typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;

	// The ground the runner dots land on, not the OS theme — see
	// `basemap_contrast.ts`.
	const darkBasemap = $derived(basemapIsDarkFromEnv(PUBLIC_MAPTILER_KEY, prefersDark));

	// Latest ping per user (the leaderboard view). Fetched via the
	// `latest_race_pings` RPC (one row per runner) rather than folded from
	// the capped `recentPings` window, so a back-of-pack runner whose newest
	// ping aged past that window is never dropped from the board. Already
	// ordered furthest-first with a deterministic tie-break by the data layer.
	let pings = $derived(leaderPings);

	// Per-user trail (chronological, oldest -> newest). Capped to keep
	// long races bounded; 30 samples ≈ 5 minutes at 10 s cadence.
	const TRAIL_CAP = 30;
	let trailsByUser = $derived.by(() => {
		const byUser = new Map<string, RaceTrailPoint[]>();
		for (let i = recentPings.length - 1; i >= 0; i--) {
			const p = recentPings[i];
			const arr = byUser.get(p.user_id) ?? [];
			arr.push(p);
			byUser.set(p.user_id, arr);
		}
		for (const [u, arr] of byUser) {
			if (arr.length > TRAIL_CAP) byUser.set(u, arr.slice(arr.length - TRAIL_CAP));
		}
		return byUser;
	});
	// The trails window is full and somebody on the board is not in it.
	let trailsCut = $derived(
		recentPings.length >= RACE_TRAIL_ROWS &&
			pings.some((p) => (trailsByUser.get(p.user_id)?.length ?? 0) < 2)
	);

	// Stable hue per user_id so each runner keeps the same colour across
	// re-renders. Uses the golden-angle trick to spread hues nicely.
	function hueFor(userId: string): number {
		let h = 0;
		for (let i = 0; i < userId.length; i++) h = (h * 31 + userId.charCodeAt(i)) | 0;
		return ((h % 360) + 360) % 360;
	}

	// Stable key per leaderboard row: account rows key on user_id, bib-only
	// imported rows (persona #43) key on bib. The identity CHECK guarantees
	// one is set. `profiles` is seeded under this key in load() so the
	// name/avatar helpers resolve bib-only finishers too.
	function keyOf(r: EventResultWithUser): string {
		return r.user_id ?? r.bib ?? '';
	}

	function colorFor(key: string): string {
		return `hsl(${hueFor(key)}, 70%, 50%)`;
	}

	function tintFor(key: string): string {
		return `hsla(${hueFor(key)}, 70%, 50%, 0.18)`;
	}

	function initialsFor(key: string): string {
		const name = profiles.get(key)?.display_name;
		if (name) {
			const parts = name.trim().split(/\s+/).slice(0, 2);
			return parts.map((p) => p.charAt(0).toUpperCase()).join('') || '?';
		}
		return key.slice(0, 2).toUpperCase();
	}

	async function load() {
		loading = true;
		loadError = null;
		const reads = readGroup();
		try {
			const [board, trails, rr] = await Promise.all([
				reads.read(fetchLatestRacePings(eventId, instance)),
				readTrails(),
				reads.read(fetchEventResults(eventId, instance)),
				readEvent(),
				readRace()
			]);
			recentPings = trails;
			pingsFailed = board === null;
			if (board) leaderPings = board.value;
			// A read that ended during this one may have gone further than its answer.
			boardMark = NO_BOARD_MARK;
			if (board) boardReadAt = Date.now();
			resultsFailed = rr === null;
			if (rr) results = rr.value;
			if (rr) resultsReadAt = Date.now();
			// Each failure is told beside what did load; only when nothing did is
			// the page an error (decisions § 3441).
			const held = leaderPings.length > 0;
			if (!held && pingsFailed && resultsFailed && eventFailed && raceFailed) throw reads.failure;
			profiles = await buildProfiles(leaderPings, results);
			// A failed course read degrades to the single combined board
			// rather than failing the tracker.
			try {
				courses = await fetchEventCourses(eventId);
			} catch (ce) {
				console.warn('live/event: courses read failed', ce);
				courses = [];
			}
			courseByUser = await courseSplitFor(leaderPings);
			await readCourseLines();
		} catch (e) {
			// Public spectator page — a rejected fetch would otherwise hang on
			// "Loading…" forever with no recourse. Surface it with a retry.
			loadError = errorCopy(e, m, 'live/event/[id]/[instance]: loadError');
		}
		loading = false;
	}

	async function readEvent() {
		try {
			event = await fetchEventById(eventId);
			eventFailed = false;
		} catch (e) {
			console.warn('live/event: event read failed', e);
			eventFailed = true;
		}
	}

	async function readRace() {
		const turn = ++raceTurn;
		const missed = raceFailed;
		try {
			const row = await fetchRaceSession(eventId, instance);
			const frozenAt = race?.courses_frozen_at ?? null;
			if (turn !== raceTurn) return;
			const wasOver = raceOver;
			race = row;
			// The board's poll ends with the race: read the last positions once.
			if (!wasOver && raceOver) void pingRefetcher?.runNow();
			raceFailed = false;
			raceReadAt = Date.now();
			// Arming freezes the lines, and arming again freezes them anew.
			if (missed || (row?.courses_frozen_at ?? null) !== frozenAt) await readCourseLines();
		} catch (e) {
			if (turn !== raceTurn) return;
			console.warn('live/event: race session read failed', e);
			raceFailed = true;
		}
	}

	// Trails are drawn behind the runners' positions, which are read apart from
	// them: a failed read keeps the lines already there and is not announced.
	async function readTrails(): Promise<RaceTrailPoint[]> {
		try {
			const rows = await fetchRecentRacePings(eventId, instance);
			trailsReadAt = Date.now();
			return rows;
		} catch (e) {
			console.warn('live/event: trails read failed', e);
			return recentPings;
		}
	}

	async function readCourseLines() {
		// The race says whether its lines are frozen, so without it they wait.
		if (raceFailed) return;
		try {
			courseLines =
				courses.length > 0
					? await fetchCourseLinesForOccurrence(eventId, instance, !!race?.courses_frozen_at)
					: [];
		} catch (le) {
			console.warn('live/event: course lines read failed', le);
		}
	}

	// In place: the page, and the map on it, stay up. The board goes through
	// its refetcher, so an older answer cannot land over a newer one.
	async function retryFailed() {
		retries++;
		await Promise.all([
			eventFailed ? readEvent() : null,
			raceFailed ? readRace() : null,
			pingsFailed ? pingRefetcher?.runNow() : null
		]);
	}

	// A failed read keeps the split already on screen: collapsing every
	// runner into "no course" would read as a fact about them.
	async function readCourseByUser(): Promise<Map<string, string>> {
		if (courses.length <= 1) return new Map();
		try {
			const split = await fetchAttendeeCourses(eventId, instance);
			splitReadAt = Date.now();
			return split;
		} catch (err) {
			console.warn('live/event: attendee courses read failed', err);
			return courseByUser;
		}
	}

	// Every runner's choice of course, read with a refresh only for a runner new
	// to the board or once it has stood as long as the trails.
	async function courseSplitFor(board: RacePingRow[]): Promise<Map<string, string>> {
		if (courses.length <= 1) return courseByUser;
		const fresh = age(splitReadAt) < LIVE_BOARD_POLL_MS;
		if (fresh && board.every((p) => splitAskedFor.has(p.user_id))) return courseByUser;
		const before = splitReadAt;
		const split = await readCourseByUser();
		if (splitReadAt !== before) splitAskedFor = new Set(board.map((p) => p.user_id));
		return split;
	}

	// Privacy gate (mirrors the /live/[id] solo-page contract): a public
	// race leaderboard is anon-accessible and the URL is shareable, so a
	// runner's real `display_name` must only surface to a friend (a
	// one-way follow edge in either direction, or the runner viewing their
	// own broadcast). Everyone else — anon worldwide viewers and signed-in
	// non-followers — sees the anonymous `Runner #XXXX` handle. Fails
	// closed: if the viewer is anon or the follow state can't be read, the
	// handle is shown, never the name.
	async function buildProfiles(
		ps: RacePingRow[],
		rr: EventResultWithUser[]
	): Promise<Map<string, { display_name: string | null }>> {
		const map = new Map<string, { display_name: string | null }>();

		// Account-bound runner ids (a bib-only imported finisher has no
		// user_id and no profile — it keys on its bib and is handled below).
		const runnerIds = new Set<string>();
		for (const p of ps) runnerIds.add(p.user_id);
		for (const r of rr) if (r.user_id) runnerIds.add(r.user_id);

		const viewerId = (await readSession()).session?.user?.id ?? null;
		viewer = viewerId;

		const realNames = await runnerNames.revealed(viewerId, runnerIds);
		for (const id of runnerIds) {
			map.set(id, {
				display_name: realNames.has(id)
					? realNames.get(id)!
					: runnerHandle(id, {
							handle: (slug) => m('live.runnerHandle', { slug }),
							anonymous: m('live.runnerAnonymous')
						})
			});
		}

		// Bib-only imported finishers (persona #43) have no account, so the
		// follow gate doesn't apply — they carry the name printed on the
		// results sheet (already on `display_name` from fetchEventResults).
		// Their leaderboard row keys on bib, not user_id, so seeding here
		// doesn't override an account runner's gated entry above.
		for (const r of rr) {
			if (!r.user_id) map.set(keyOf(r), { display_name: r.display_name });
		}
		return map;
	}

	async function readNames(viewerId: string | null, ids: string[]): Promise<RaceNamesRead> {
		let complete = true;
		// One bulk probe per direction over the viewer's follow edges
		// against this race's runners, so the reveal decision is a set
		// membership check rather than two queries per runner.
		const viewerFollows = new Set<string>();
		const followsViewer = new Set<string>();
		if (viewerId) {
			// A race field is hundreds of runners, past what one `in` filter
			// carries (decisions § 653), so each probe reads in bounded chunks.
			const [vfr, rfv] = await Promise.all([
				queryChunked(ids, (part) =>
					supabase
						.from('user_follows')
						.select('followee_id')
						.eq('follower_id', viewerId)
						.in('followee_id', part)
				),
				queryChunked(ids, (part) =>
					supabase
						.from('user_follows')
						.select('follower_id')
						.eq('followee_id', viewerId)
						.in('follower_id', part)
				)
			]);
			if (vfr.error || rfv.error) complete = false;
			for (const row of vfr.data ?? []) viewerFollows.add(row.followee_id);
			for (const row of rfv.data ?? []) followsViewer.add(row.follower_id);
			if (!vfr.error) noteFollowed(ids, viewerFollows);
		} else noteFollowed(ids, viewerFollows);

		// Pull display_names only for runners the gate will actually reveal,
		// so a name we won't show never even leaves the server.
		const revealIds = ids.filter((id) =>
			shouldRevealDisplayName({
				viewerUserId: viewerId,
				runnerUserId: id,
				viewerFollowsRunner: viewerFollows.has(id),
				runnerFollowsViewer: followsViewer.has(id)
			})
		);
		const names = new Map<string, string | null>();
		if (revealIds.length > 0) {
			const { data, error } = await queryChunked(revealIds, (part) =>
				supabase.from('user_profiles').select('id, display_name').in('id', part)
			);
			if (error) complete = false;
			for (const p of data ?? []) names.set(p.id, p.display_name);
		}
		return { names, complete };
	}

	function noteFollowed(asked: string[], follows: ReadonlySet<string>) {
		const next = new Set(followed);
		for (const id of asked) {
			if (follows.has(id)) next.add(id);
			else next.delete(id);
		}
		followed = next;
	}

	const isPinned = (userId: string | null) =>
		userId !== null && (userId === viewer || followed.has(userId));

	const runnerNames = new RaceNames(readNames);

	const age = (readAt: number) => Date.now() - readAt;

	function subscribe() {
		pingRefetcher = new CoalescingRefetcher({
			fetch: async () => {
				// A runner who RSVPs after the page loaded joins their course
				// board on their first ping, not on a reload.
				const [ps, { board: lp, mark }] = await Promise.all([
					// Up to a thousand rows behind the runners' own positions.
					age(trailsReadAt) < LIVE_BOARD_POLL_MS ? recentPings : readTrails(),
					readBoard({
						held: () => leaderPings,
						mark: boardMark,
						running: boardRuns,
						whole: () => fetchLatestRacePings(eventId, instance),
						changes: (since) => fetchRaceBoardChanges(eventId, instance, since)
					})
				]);
				const [byUser, named] = await Promise.all([courseSplitFor(lp), buildProfiles(lp, results)]);
				return { recent: ps, leaders: lp, mark, byUser, profiles: named };
			},
			apply: (v) => {
				recentPings = v.recent;
				leaderPings = v.leaders;
				boardMark = v.mark;
				courseByUser = v.byUser;
				// Board and results are read apart, and each may land with names the
				// other did not ask for.
				profiles = new Map([...profiles, ...v.profiles]);
				pingsFailed = false;
				boardReadAt = Date.now();
				boardPace.saw(v.leaders, boardReadAt);
				// The first load brought nothing and the board now answers.
				if (loadError !== null && !loading) void load();
			},
			onError: (err) => {
				// Layered resilience: a failed background refetch must not blank
				// the leaderboard or tear down the map. Keep the last good
				// snapshot, say it is old, and log; the next poll or Retry
				// recovers. Mirrors the /live/[id] next-cut-off card's guard.
				console.warn('live/event: board read failed', err);
				pingsFailed = true;
			}
		});

		resultsRefetcher = new CoalescingRefetcher({
			debounceMs: 1000 + Math.random() * 3000,
			fetch: async () => {
				const rows = await fetchEventResults(eventId, instance);
				return { rows, profiles: await buildProfiles(leaderPings, rows) };
			},
			apply: (v) => {
				results = v.rows;
				resultsFailed = false;
				resultsReadAt = Date.now();
				profiles = new Map([...profiles, ...v.profiles]);
			},
			onError: (err) => {
				console.warn('live/event: results refetch failed', err);
				resultsFailed = true;
			}
		});

		// Privacy-zone trust contract: pings are rendered verbatim. The
		// broadcaster's privacy zones are NOT fetched here. The single
		// line of defence is the `race_pings_drop_in_zone` BEFORE-INSERT
		// trigger (migration 20260704_001, carve-out 20270309_001) — an
		// in-zone ping never carries a precise point, only a coarsened
		// `coarse = true` last-seen cell. Mirrors the trust contract in
		// /live/[id].
		//
		// Realtime does not split a filter on `&`: it reads the rest as part of
		// the id and refuses the subscription, so these match on the event
		// alone and the reads narrow to the occurrence.
		//
		// `race_pings` is not here: a message per ping per viewer costs more than
		// reading the board on a poll and says no more (decisions § 3526).
		channel = supabase
			.channel(`live-event-${eventId}-${instance}`)
			.on(
				'postgres_changes',
				{
					event: '*',
					schema: 'public',
					table: 'race_sessions',
					filter: `event_id=eq.${eventId}`
				},
				() => void readRace()
			)
			.on(
				'postgres_changes',
				{
					event: '*',
					schema: 'public',
					table: 'event_results',
					filter: `event_id=eq.${eventId}`
				},
				() => resultsRefetcher?.trigger()
			)
			.subscribe((status) => {
				joined = status === 'SUBSCRIBED';
				missedRows = true;
			});
		listening = true;
	}

	let raceOver = $derived(raceStatus === 'finished' || raceStatus === 'cancelled');
	// When a race nobody has to start becomes live by the clock, a change that
	// writes no row to hear of.
	let clockStart = $derived(
		raceStatus !== 'armed'
			? null
			: race?.start_mode === 'scheduled'
				? race.scheduled_start_at
				: race?.start_mode === 'self_timed'
					? race.window_opens_at
					: null
	);
	// The server takes pings only while the race is live. A race that could not
	// be read may be.
	let boardRuns = $derived(
		raceStatus === 'running' ||
			(raceFailed && !raceOver) ||
			(!!clockStart && nowTick >= new Date(clockStart).getTime())
	);

	$effect(() => {
		void retries;
		if (!listening || !boardRuns) return;
		boardPace = new BoardPace(Date.now());
		return startRacePoll({
			baseMs: () => boardPace.baseMs(Date.now()),
			capMs: LIVE_BOARD_POLL_MS,
			freshAt: () => boardReadAt,
			ask: async () => {
				if (loading) return;
				await pingRefetcher?.runNow();
				if (pingsFailed) throw new Error('the board read failed');
			},
			apply: () => {},
			onFail: (_, err) => {
				console.warn('live/event: running board poll failed', err);
				if (age(boardReadAt) >= LIVE_BOARD_POLL_MS) pingsFailed = true;
			}
		});
	});

	// Behind the channel: the race, the results less often while the channel
	// says it is joined, and the board of a race that is not running. Results
	// after the board: each builds the names from the other's rows.
	async function askAll() {
		if (loading) return;
		const missed = missedRows;
		missedRows = false;
		const boardDue = !boardRuns && (missed || pingsFailed || age(boardReadAt) >= LIVE_BOARD_POLL_MS);
		const resultsDue =
			missed || resultsFailed || age(resultsReadAt) >= (joined ? RACE_RESULTS_POLL_MS : LIVE_BOARD_POLL_MS);
		const resultsAfter = async () => {
			if (boardDue) await pingRefetcher?.runNow();
			if (resultsDue) await resultsRefetcher?.runNow();
		};
		await Promise.all([eventFailed ? readEvent() : null, readRace(), resultsAfter()]);
		if (eventFailed || raceFailed || resultsFailed || (boardDue && pingsFailed)) {
			throw new Error('a read failed');
		}
	}

	$effect(() => {
		void retries;
		if (!listening || raceOver) return;
		return startRacePoll({
			baseMs: LIVE_BOARD_POLL_MS,
			capMs: LIVE_BOARD_POLL_CAP_MS,
			freshAt: () => (missedRows ? 0 : boardRuns ? raceReadAt : Math.min(boardReadAt, raceReadAt)),
			ask: askAll,
			apply: () => {},
			onFail: (_, err) => {
				console.warn('live/event: race poll failed', err);
				missedRows = true;
				if (age(boardReadAt) >= LIVE_BOARD_POLL_MS) pingsFailed = true;
			}
		});
	});

	// A race cancelled before it started can be armed again (decisions § 3482).
	let rearmFrom = $derived(
		raceStatus === 'cancelled' ? (race?.scheduled_start_at ?? race?.window_opens_at ?? instance) : null
	);
	$effect(() => {
		const rearmMs = rearmFrom === null ? 0 : raceRearmMs(rearmFrom, Date.now());
		if (!listening || rearmMs === 0) return;
		return startRacePoll({
			baseMs: RACE_REARM_POLL_MS,
			capMs: RACE_REARM_POLL_CAP_MS,
			lastMs: rearmMs,
			freshAt: () => raceReadAt,
			ask: async () => {
				await readRace();
				if (raceFailed) throw new Error('the race read failed');
			},
			apply: () => {},
			onFail: (_, err) => console.warn('live/event: cancelled race poll failed', err)
		});
	});

	async function askFinished() {
		if (loading) return;
		missedRows = false;
		await Promise.all([
			eventFailed ? readEvent() : null,
			readRace(),
			(pingsFailed ? pingRefetcher?.runNow() : Promise.resolve())?.then(() => resultsRefetcher?.runNow())
		]);
		if (eventFailed || raceFailed || pingsFailed || resultsFailed) throw new Error('a read failed');
	}

	// Times are filed after the finish too: a phone that syncs late, a host's
	// import. A cancelled race has none to wait for.
	$effect(() => {
		void retries;
		resultsPollEnded = false;
		if (!listening || raceStatus !== 'finished') return;
		return startRacePoll({
			baseMs: RACE_RESULTS_POLL_MS,
			capMs: RACE_RESULTS_POLL_CAP_MS,
			lastMs: RACE_RESULTS_POLL_FOR_MS,
			lastTries: RACE_RESULTS_LAST_TRIES,
			freshAt: () => (missedRows ? 0 : resultsReadAt),
			ask: askFinished,
			apply: () => {},
			onFail: (_, err) => {
				console.warn('live/event: results poll failed', err);
				missedRows = true;
				if (Date.now() - resultsReadAt >= RACE_RESULTS_POLL_MS) resultsFailed = true;
			},
			onEnd: () => (resultsPollEnded = true)
		});
	});

	async function checkResultsAgain() {
		retries++;
		await resultsRefetcher?.runNow();
	}

	const lifetime = componentLifetime();
	onMount(() => {
		// A follow made in another tab shows on the way back to this one.
		const back = () => {
			if (!document.hidden) runnerNames.forget();
		};
		document.addEventListener('visibilitychange', back);
		return () => document.removeEventListener('visibilitychange', back);
	});
	onMount(async () => {
		// Honour the global banner choice; the "Load map" button is the
		// per-page acceptance path when the banner hasn't been answered.
		if (hasAcceptedConsent()) mapConsented = true;
		await load();
		// Left before the load finished: onDestroy has already run, so a
		// channel opened now would outlive the page.
		if (lifetime.aborted || noRace) return;
		subscribe();
	});

	function loadMapNow() {
		mapConsented = true;
		// The map container only mounts once `mapConsented` flips, so the
		// init $effect re-runs on the next tick with a live container.
	}

	onDestroy(() => {
		if (channel) supabase.removeChannel(channel);
		pingRefetcher?.dispose();
		resultsRefetcher?.dispose();
		stopResizeWatch?.();
		map?.remove();
	});

	let tickTimer: ReturnType<typeof setInterval> | null = null;
	$effect(() => {
		// Tick while the race is running OR while any runner is still on
		// course, so each row's freshness ("updated N ago" / stale badge)
		// keeps recomputing — a runner who lost signal must transition to
		// stale even if the organiser hasn't formally flipped the race state.
		if (raceStatus === 'running' || raceStatus === 'armed' || pings.length > 0) {
			tickTimer = setInterval(() => (nowTick = Date.now()), 1000);
			return () => {
				if (tickTimer) clearInterval(tickTimer);
				tickTimer = null;
			};
		}
	});

	let raceElapsedS = $derived(
		raceStatus === 'running' && race?.started_at
			? Math.max(0, Math.floor((nowTick - new Date(race.started_at).getTime()) / 1000))
			: race?.status === 'finished' && race.started_at && race.finished_at
			? Math.max(
					0,
					Math.floor(
						(new Date(race.finished_at).getTime() -
							new Date(race.started_at).getTime()) /
							1000
					)
			  )
			: 0
	);

	function formatDuration(s: number): string {
		return s <= 0 ? '—' : baseDuration(s);
	}

	function paceSecPerKm(p: RacePingRow): number | null {
		if (!p.distance_m || p.distance_m < 50 || !p.elapsed_s || p.elapsed_s < 10) return null;
		return p.elapsed_s / (p.distance_m / 1000);
	}

	function freshnessFor_(p: RacePingRow, onScreen: boolean): Freshness {
		return freshnessFor(new Date(p.at).getTime(), onScreen ? nowTick : offScreenTick);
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

	function statusLabel(status: string): string {
		switch (status) {
			case 'dnf':
				return m('liveEvent.statusDnf');
			case 'dns':
				return m('liveEvent.statusDns');
			default:
				return status.toUpperCase();
		}
	}


	function nameFor(key: string): string {
		return profiles.get(key)?.display_name ?? m('liveEvent.runnerFallback');
	}

	let finishedResults = $derived(results.filter((r) => r.finisher_status === 'finished'));
	let dnfResults = $derived(results.filter((r) => r.finisher_status !== 'finished'));
	let finishedBoards = $derived(
		groupResultsByCourse(finishedResults, courses).filter((b) => b.results.length > 0)
	);
	let onCourseBoards = $derived(groupRunnersByCourse(pings, courses, courseByUser));
	// A Self-timed race has no common gun: each course board orders by time
	// since the runner's own start-line crossing, and runners without one (an
	// Apple Watch relay, an older app) follow in their own block (M13).
	let selfTimed = $derived(race?.start_mode === 'self_timed');
	let onCourseBlocks = $derived(
		onCourseBoards.map((b) => {
			if (!selfTimed) return { course: b.course, timed: b.results, untimed: [] as RacePingRow[] };
			const split = selfTimedBoard(b.results.map((p) => ({ ...p, userId: p.user_id, sinceStartLineS: p.since_start_line_s ?? null })));
			return { course: b.course, timed: split.timed, untimed: split.untimed };
		})
	);
	interface OnCourseGroup {
		key: string;
		under?: string;
		course: EventCourse | null;
		items: RacePingRow[];
		/// Runners ahead of this group on the same course.
		ahead: number;
		untimed: boolean;
	}
	let onCourseGroups = $derived(
		onCourseBlocks.flatMap((b): OnCourseGroup[] => {
			const key = b.course?.id ?? 'none';
			const timed = { key, course: b.course, items: b.timed, ahead: 0, untimed: false };
			if (b.untimed.length === 0) return [timed];
			return [
				timed,
				{ key: `${key}-untimed`, under: key, course: b.course, items: b.untimed, ahead: b.timed.length, untimed: true }
			];
		})
	);
	let finishedGroups = $derived(
		finishedBoards.map((b) => ({ key: b.course?.id ?? 'none', course: b.course, items: b.results }))
	);
	function clockTime(iso: string | null | undefined): string {
		if (!iso) return '';
		return new Date(iso).toLocaleString(undefined, { weekday: 'short', hour: '2-digit', minute: '2-digit' });
	}

	function fmtDate(iso: string): string {
		return new Date(iso).toLocaleString(activeFormatLocale(), {
			weekday: 'long',
			month: 'long',
			day: 'numeric',
			hour: 'numeric',
			minute: '2-digit'
		});
	}

	function courseTitle(c: EventCourse | null): string {
		if (!c) return m('liveEvent.noCourse');
		return c.distance_m != null ? `${c.name} · ${formatDistance(c.distance_m)}` : c.name;
	}

	// Gun time is the ranked time on a gun-started race; the chip time is
	// shown beside it when it differs.
	function chipNote(r: EventResultWithUser): string | null {
		if (r.chip_time_s == null || r.chip_time_s === r.duration_s) return null;
		return m('liveEvent.chipTime', { time: formatDuration(r.chip_time_s) });
	}

	let statusCopy = $derived.by(() => {
		if (!race) return { label: m('liveEvent.statusPreRaceLabel'), sub: m('liveEvent.statusPreRaceSub') };
		if (race.start_mode === 'scheduled' && raceStatus === 'armed') {
			return { label: m('liveEvent.statusArmedLabel'), sub: m('liveEvent.statusScheduledSub', { time: clockTime(race.scheduled_start_at) }) };
		}
		if (race.start_mode === 'self_timed' && (raceStatus === 'armed' || raceStatus === 'running')) {
			return raceStatus === 'armed'
				? { label: m('liveEvent.statusSelfTimedSoonLabel'), sub: m('liveEvent.statusSelfTimedSoonSub', { time: clockTime(race.window_opens_at) }) }
				: { label: m('liveEvent.statusSelfTimedLabel'), sub: m('liveEvent.statusSelfTimedSub', { time: clockTime(race.window_closes_at) }) };
		}
		switch (raceStatus) {
			case 'armed':
				return { label: m('liveEvent.statusArmedLabel'), sub: m('liveEvent.statusArmedSub') };
			case 'running':
				return { label: m('liveEvent.statusRunningLabel'), sub: m('liveEvent.statusRunningSub', { time: formatDuration(raceElapsedS) }) };
			case 'finished':
				return { label: m('liveEvent.statusFinishedLabel'), sub: m('liveEvent.statusFinishedSub', { time: formatDuration(raceElapsedS) }) };
			case 'cancelled':
				return { label: m('liveEvent.statusCancelledLabel'), sub: m('liveEvent.statusCancelledSub') };
			default:
				return { label: raceStatus ?? '', sub: '' };
		}
	});

	// --- Map ---

	let mapContainer: HTMLDivElement | undefined = $state();
	let stopResizeWatch: (() => void) | null = null;
	let map: maplibregl.Map | null = null;
	let mapReady = $state(false);
	// audit/cookie-consent: this event spectator page is anon-accessible,
	// and MapTiler logs the requester IP per tile fetch — so MapLibre must
	// not init before consent is recorded (matches the /live/[id] sibling).
	// Gated on the global banner choice OR an explicit per-page "Load map".
	let mapConsented = $state(false);
	let didFitBounds = false;
	// Everyone in view again, in one tap, once the reader has moved the map:
	// the stack's round button (issue #1631 rule 3).
	let away = $state(false);
	function showEveryone() {
		view.wentBack();
		fitEveryone(!window.matchMedia('(prefers-reduced-motion: reduce)').matches);
	}
	const view = new FramedView((moved) => (away = moved));

	function fitEveryone(animate: boolean) {
		if (!map || pings.length === 0) return;
		const lngs = pings.map((p) => p.lng);
		const lats = pings.map((p) => p.lat);
		const bounds: maplibregl.LngLatBoundsLike = [
			[Math.min(...lngs), Math.min(...lats)],
			[Math.max(...lngs), Math.max(...lats)]
		];
		map.fitBounds(bounds, { padding: 60, maxZoom: 16, duration: animate ? 600 : 0 });
	}

	function zoomBy(delta: 1 | -1, press: MouseEvent) {
		if (map) zoomStep(map, delta, press);
	}

	function buildPositionsGeoJSON(): GeoJSON.FeatureCollection<GeoJSON.Point, { user_id: string; color: string; label: string; coarse: boolean }> {
		const features: GeoJSON.Feature<GeoJSON.Point, { user_id: string; color: string; label: string; coarse: boolean }>[] = [];
		pings.forEach((p, i) => {
			features.push({
				type: 'Feature',
				geometry: { type: 'Point', coordinates: [p.lng, p.lat] },
				properties: {
					user_id: p.user_id,
					color: colorFor(p.user_id),
					label: String(i + 1),
					// Privacy-zone last-seen carve-out (migration 20270309_001): a
					// coarsened ~1 km in-zone fix. Rendered as a hollow amber ring so
					// a watcher reads it as approximate, never a precise position.
					coarse: p.coarse === true
				}
			});
		});
		return { type: 'FeatureCollection', features };
	}

	function buildTrailsGeoJSON(): GeoJSON.FeatureCollection<GeoJSON.LineString, { user_id: string; color: string }> {
		const features: GeoJSON.Feature<GeoJSON.LineString, { user_id: string; color: string }>[] = [];
		for (const [userId, trail] of trailsByUser) {
			if (trail.length < 2) continue;
			features.push({
				type: 'Feature',
				geometry: {
					type: 'LineString',
					coordinates: trail.map((p) => [p.lng, p.lat])
				},
				properties: { user_id: userId, color: colorFor(userId) }
			});
		}
		return { type: 'FeatureCollection', features };
	}

	function addOverlays() {
		if (!map) return;
		// Under the runners, so a runner on the line stays visible.
		addCourseGateLayers(map, 'course-gates', liveGates, darkBasemap);
		map.addSource('runner-trails', { type: 'geojson', data: buildTrailsGeoJSON() });
		map.addSource('runner-positions', { type: 'geojson', data: buildPositionsGeoJSON() });

		map.addLayer({
			id: 'runner-trails-line',
			type: 'line',
			source: 'runner-trails',
			paint: {
				'line-color': ['get', 'color'],
				'line-width': 3,
				'line-opacity': 0.7
			},
			layout: { 'line-join': 'round', 'line-cap': 'round' }
		});

		map.addLayer({
			id: 'runner-position-halo',
			type: 'circle',
			source: 'runner-positions',
			paint: {
				// A coarse last-seen fix gets a wider amber halo so it reads as an
				// approximate ~1 km cell, deliberately distinct from the tight
				// per-runner-coloured halo of a precise live position.
				'circle-radius': ['case', ['get', 'coarse'], 20, 13],
				'circle-color': ['case', ['get', 'coarse'], mapAccentColour(darkBasemap), ['get', 'color']],
				'circle-opacity': ['case', ['get', 'coarse'], 0.22, 0.25]
			}
		});

		map.addLayer({
			id: 'runner-position-dot',
			type: 'circle',
			source: 'runner-positions',
			paint: {
				// Coarse: a hollow amber ring (transparent fill, amber stroke);
				// precise: a solid runner-coloured dot.
				'circle-radius': ['case', ['get', 'coarse'], 9, 7],
				'circle-color': ['case', ['get', 'coarse'], 'rgba(0,0,0,0)', ['get', 'color']],
				'circle-stroke-color': [
					'case',
					['get', 'coarse'],
					mapAccentColour(darkBasemap),
					mapOverlayOutline(darkBasemap),
				],
				'circle-stroke-width': ['case', ['get', 'coarse'], 3, 2]
			}
		});

		map.addLayer({
			id: 'runner-position-label',
			type: 'symbol',
			source: 'runner-positions',
			layout: {
				'text-field': ['get', 'label'],
				'text-size': 11,
				'text-font': ['Open Sans Bold', 'Arial Unicode MS Bold'],
				'text-allow-overlap': true,
				'text-offset': [0, -1.2]
			},
			paint: {
				'text-color': mapLabelInk(darkBasemap),
				'text-halo-color': mapLabelHalo(darkBasemap),
				'text-halo-width': 1.5
			}
		});
	}

	function refreshMapData() {
		if (!map || !mapReady) return;
		const trails = map.getSource('runner-trails') as maplibregl.GeoJSONSource | undefined;
		const positions = map.getSource('runner-positions') as maplibregl.GeoJSONSource | undefined;
		trails?.setData(buildTrailsGeoJSON());
		positions?.setData(buildPositionsGeoJSON());

		if (!didFitBounds && !view.claimed && pings.length > 0) {
			fitEveryone(false);
			didFitBounds = true;
		}
	}

	$effect(() => {
		if (!mapConsented || !mapContainer || map || pings.length === 0) return;
		const first = pings[0];
		map = new maplibregl.Map({
			container: mapContainer,
			style: mapStyleUrl(PUBLIC_MAPTILER_KEY, prefersDark),
			center: [first.lng, first.lat],
			zoom: 13
		});
		if (mapContainer) stopResizeWatch = watchMapResize(mapContainer, map);
		lockNorthUp(map);
		for (const kind of ['dragstart', 'zoomstart'] as const) {
			map.on(kind, (e: { originalEvent?: Event }) => {
				if (e.originalEvent) view.readerMoved();
			});
		}
		map.on('load', () => {
			mapReady = true;
			addOverlays();
			refreshMapData();
		});
	});

	$effect(() => {
		void pings;
		void trailsByUser;
		refreshMapData();
	});

	$effect(() => {
		const gates = liveGates;
		if (!map || !mapReady) return;
		addCourseGateLayers(map, 'course-gates', gates, darkBasemap);
	});

	let currentStyle: ReturnType<typeof getMapStyle> = getMapStyle();
	$effect(() => {
		const next = getMapStyle();
		if (!map || next === currentStyle) return;
		currentStyle = next;
		mapReady = false;
		map.setStyle(mapStyleUrl(PUBLIC_MAPTILER_KEY, prefersDark));
		map.once('style.load', () => {
			mapReady = true;
			addOverlays();
			refreshMapData();
		});
	});
</script>

	{#snippet runnerRow(p: RacePingRow, place: number, size: number, held: boolean, sinceStart: boolean, tools: RowTools)}
							{const fresh = $derived(freshnessFor_(p, tools.onScreen(p.user_id)))}
							<li
								class={['runner', { stale: fresh.stale, coarse: p.coarse, held }]}
								{@attach tools.track(p.user_id)}
								aria-posinset={place}
								aria-setsize={size}
							>
								<span class="pos">{place}</span>
								<span class="avatar" style="background: {tintFor(p.user_id)}; color: {colorFor(p.user_id)};">
									{initialsFor(p.user_id)}
								</span>
								<span class="name">
									{nameFor(p.user_id)}
									{#if p.coarse}
										<span class="approx-tag" data-testid="coarse-badge">
											<span class="material-symbols" aria-hidden="true">location_searching</span>
											{m('live.approximateBadge')}
										</span>
									{/if}
									<span class={[
										'freshness',
										{ stale: fresh.stale, coarse: p.coarse },
									]}>
										{#if p.coarse}
											{m('live.approximateSub')}
										{:else}
											{#if fresh.stale}<span class="stale-badge">{m('live.badgeStale')}</span>{/if}
											{freshnessText(fresh)}
										{/if}
									</span>
								</span>
								<span class="stats">
									<span class="dist">{formatDistance(p.distance_m ?? 0)}</span>
									<span class="pace">{fmtPace(paceSecPerKm(p))}</span>
									<span class="elapsed">{formatDuration(sinceStart ? (p.since_start_line_s ?? 0) : (p.elapsed_s ?? 0))}</span>
								</span>
							</li>
	{/snippet}

<svelte:head>
	<title>{noRace && event ? event.title : m('liveEvent.pageTitle', { title: event?.title ?? m('liveEvent.eventFallback') })}</title>
</svelte:head>

<div class="page">
	<header class="hero">
		{#if !noRace}<p class="kicker">{m('liveEvent.kicker')}</p>{/if}
		<h1 id="live-event-title">{event?.title ?? m('liveEvent.heroFallback')}</h1>
		{#if !noRace}
			<HelpLink route="/live/event/[id]/[instance]" />
			{#if race || !raceFailed}
				<div class="status-row">
					<span class="status-dot status-{race?.status ?? 'idle'}"></span>
					<strong class="status-label">{statusCopy.label}</strong>
					<span class="status-sub">{statusCopy.sub}</span>
				</div>
			{/if}
		{/if}
	</header>

	<!-- Shell-less routes get no <main> from +layout.svelte, so each one owns
	     its landmark — every page under /share already does. Without it this
	     page shipped no main region at all (WCAG 1.3.1). -->
	<main id="main-content">
	{#if loading}
		<p class="muted">{m('shell.loading')}</p>
	{:else if loadError !== null}
		<div class="error-banner" role="alert" data-testid="live-event-load-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<div>
				<strong>{m('liveEvent.loadError')}</strong>
				{#if loadError}<span class="error-detail">{loadError}</span>{/if}
			</div>
			<button class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="live-event-load-error"] button', '#live-event-title'])}>{m('liveEvent.retry')}</button>
		</div>
	{:else if noRace && event}
		<div class="event-facts" data-testid="live-event-no-race">
			{#if event.discipline}
				<p><span class="muted">{m('clubEvent.disciplineLabel')}</span> {event.discipline}</p>
			{/if}
			<p>{fmtDate(instance)}</p>
			{#if event.meet_label}<p>{event.meet_label}</p>{/if}
			{#if event.description}<p class="desc">{event.description}</p>{/if}
		</div>
	{:else}
		{#if eventFailed || raceFailed || pingsFailed}
			<div class="error-banner" role="alert" data-testid="live-event-stale">
				<span class="material-symbols" aria-hidden="true">error</span>
				<div>{pingsFailed && pings.length > 0 ? m('checkpoint.refreshFailed') : m('liveEvent.loadError')}</div>
				<button class="btn btn-outline" onclick={handsFocus(retryFailed, ['[data-testid="live-event-stale"] button', '#live-event-title'])}>{m('liveEvent.retry')}</button>
			</div>
		{/if}
		<div class="layout">
			<section class="leaderboard">
				<SectionHeader label={m('liveEvent.onCourse')} class="live-section-head">
					{#snippet badge()}
						{#if !pingsFailed || pings.length > 0}<span class="count">{pings.length}</span>{/if}
					{/snippet}
				</SectionHeader>
				{#if pings.length === 0}
					{#if !pingsFailed}
						<div class="empty-inline">
							<span class="material-symbols">satellite_alt</span>
							<p>{m('liveEvent.noLiveData')}</p>
						</div>
					{/if}
				{:else}
					<LongList
						groups={onCourseGroups}
						label={m('liveEvent.onCourse')}
						searchLabel={m('socialPeople.searchAriaLabel')}
						keyOf={(p) => p.user_id}
						textOf={(p) => nameFor(p.user_id)}
						isPinned={(p) => isPinned(p.user_id)}
						testid="live-oncourse"
					>
						{#snippet group(board, rows, tools)}
							{#if board.untimed}
								<h4 class="course-title" data-testid="live-untimed-title">{m('liveEvent.noStartLineTime')}</h4>
							{:else if courses.length > 1}
								<h3 class="course-title" data-testid="live-oncourse-title">{courseTitle(board.course)}</h3>
							{/if}
							<ol class="runners" data-testid={board.untimed ? 'live-untimed-board' : 'live-oncourse-board'}>
								{#each rows as { item: p, index, held } (p.user_id)}
									{@render runnerRow(p, board.ahead + index + 1, board.ahead + board.items.length, held, selfTimed && !board.untimed, tools)}
								{/each}
							</ol>
						{/snippet}
					</LongList>
				{/if}
			</section>

			<aside class="map-side">
				{#if pings.length > 0}
					{#if mapConsented}
						<div class="map-card">
							<div bind:this={mapContainer} class="race-map" role="region" aria-label={m('runMap.regionLabel')}></div>
							<MapControlStack
								idPrefix="live-event"
								onzoom={zoomBy}
								onwhole={showEveryone}
								wholeLabel={m('liveEvent.showEveryone')}
								wholeShown={away && pings.length > 0}
							/>
						</div>
					{:else}
						<!--
							audit/cookie-consent: MapTiler logs the requester IP per
							tile fetch. Anonymous spectators must opt in before the
							map mounts (ePrivacy / GDPR) — a "Load map" tap is the
							affirmative act. Mirrors /live/[id].
						-->
						<div class="map-card map-consent-veil">
							<div class="map-consent-card">
								<h2>{m('liveEvent.mapConsentTitle')}</h2>
								<p>
									{m('liveEvent.mapConsentPrefix')}<strong>MapTiler</strong>{m('liveEvent.mapConsentMiddle')}<strong>{m('liveEvent.loadMap')}</strong>{m('liveEvent.mapConsentSuffix')}<a href="/cookie-notice">{m('liveEvent.cookieNoticeLink')}</a>.
								</p>
								<button type="button" class="btn btn-primary" onclick={handsFocusToMap(loadMapNow, () => mapContainer)}>
									{m('liveEvent.loadMap')}
								</button>
							</div>
						</div>
					{/if}
				{:else}
					<div class="map-card map-card-empty">
						<span class="material-symbols">map</span>
						<p>{m('liveEvent.mapPlaceholder')}</p>
					</div>
				{/if}
			</aside>
			{#if mapConsented && trailsCut}
				<p class="muted trails-cut" data-testid="live-trails-cut">{m('liveEvent.trailsCut')}</p>
			{/if}
		</div>

		<div class="live-region" role="status">
			{#if resultsPollEnded && !resultsFailed}
				<div class="results-ended" data-testid="live-event-results-ended">
					<span>{m('clubEvent.resultsCheckEnded')}</span>
					<button class="btn btn-outline btn-sm" onclick={handsFocus(checkResultsAgain, ['[data-testid="live-event-results-error"] button', '#live-event-title'])}>{m('liveEvent.retry')}</button>
				</div>
			{/if}
		</div>
		{#if resultsFailed}
			<div class="error-banner" role="alert" data-testid="live-event-results-error">
				<span class="material-symbols" aria-hidden="true">error</span>
				<div>
					{resultsPollEnded
						? m('common.sentencePair', {
								first: withoutFinalStop(m('clubEvent.resultsLoadFailed')),
								second: m('clubEvent.resultsCheckEnded')
							})
						: m('clubEvent.resultsLoadFailed')}
				</div>
				<button class="btn btn-outline" onclick={handsFocus(() => (resultsPollEnded ? checkResultsAgain() : resultsRefetcher?.runNow()), ['[data-testid="live-event-results-error"] button', '#live-event-title'])}>{m('liveEvent.retry')}</button>
			</div>
		{/if}
		{#if finishedResults.length > 0 || dnfResults.length > 0}
			<section class="results">
				{#if finishedResults.length > 0}
					<SectionHeader label={m('liveEvent.finished')} class="live-section-head">
						{#snippet badge()}
							<span class="count">{finishedResults.length}</span>
						{/snippet}
					</SectionHeader>
					<LongList
						groups={finishedGroups}
						label={m('liveEvent.finished')}
						searchLabel={m('socialPeople.searchAriaLabel')}
						{keyOf}
						textOf={(r) => nameFor(keyOf(r))}
						isPinned={(r) => isPinned(r.user_id)}
						testid="live-finished"
					>
					{#snippet group(board, rows, tools)}
						{#if finishedBoards.length > 1 || courses.length > 1}
							<h3 class="course-title" data-testid="live-course-title">{courseTitle(board.course)}</h3>
						{/if}
						<ol class="runners" data-testid="live-course-board">
							{#each rows as { item: r, index, held } (keyOf(r))}
								<li
									class={['runner', { pending: !r.organiser_approved, held }]}
									{@attach tools.track(keyOf(r))}
									aria-posinset={index + 1}
									aria-setsize={board.items.length}
								>
									<span class="pos">{r.organiser_approved ? (r.rank ?? '—') : '…'}</span>
									<span class="avatar" style="background: {tintFor(keyOf(r))}; color: {colorFor(keyOf(r))};">
										{initialsFor(keyOf(r))}
									</span>
									<span class="name">
										{nameFor(keyOf(r))}
										{#if finishMethodBadge(r.finish_method) === 'manual'}
											<span class="method-chip" data-testid="live-finish-method">{m('liveEvent.finishManual')}</span>
										{:else if finishMethodBadge(r.finish_method) === 'host'}
											<span class="method-chip" data-testid="live-finish-method">{m('liveEvent.finishHostEdited')}</span>
										{/if}
										{#if chipNote(r)}<span class="freshness">{chipNote(r)}</span>{/if}
									</span>
									<span class="stats">
										<span class="dist">{formatDistance(r.distance_m)}</span>
										<span class="elapsed">{formatDuration(r.duration_s)}</span>
										{#if !r.organiser_approved}
											<span class="pending-tag">{m('liveEvent.pending')}</span>
										{/if}
									</span>
								</li>
							{/each}
						</ol>
					{/snippet}
					</LongList>
				{/if}

				{#if dnfResults.length > 0}
					<SectionHeader label={m('liveEvent.didNotFinish')} class="live-section-head live-section-head-spaced">
						{#snippet badge()}
							<span class="count">{dnfResults.length}</span>
						{/snippet}
					</SectionHeader>
					<LongList
						groups={[{ key: 'dnf', items: dnfResults }]}
						label={m('liveEvent.didNotFinish')}
						searchLabel={m('socialPeople.searchAriaLabel')}
						{keyOf}
						textOf={(r) => nameFor(keyOf(r))}
						isPinned={(r) => isPinned(r.user_id)}
						testid="live-dnf"
					>
					{#snippet group(board, rows, tools)}
					<ol class="runners">
						{#each rows as { item: r, index, held } (keyOf(r))}
							<li
								class={['runner dnf-row', { held }]}
								{@attach tools.track(keyOf(r))}
								aria-posinset={index + 1}
								aria-setsize={board.items.length}
							>
								<span class="pos">—</span>
								<span class="avatar" style="background: {tintFor(keyOf(r))}; color: {colorFor(keyOf(r))};">
									{initialsFor(keyOf(r))}
								</span>
								<span class="name">{nameFor(keyOf(r))}</span>
								<span class="stats"><span class="dnf">{statusLabel(r.finisher_status)}</span></span>
							</li>
						{/each}
					</ol>
					{/snippet}
					</LongList>
				{/if}
			</section>
		{/if}
	{/if}
	</main>
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		max-width: 88rem;
		margin: 0 auto;
	}
	.muted {
		color: var(--color-text-tertiary);
	}

	.hero {
		margin-bottom: var(--space-xl);
	}
	.kicker {
		text-transform: uppercase;
		letter-spacing: 0.1em;
		font-size: 0.75rem;
		font-weight: 700;
		color: var(--color-text-tertiary);
		margin: 0 0 var(--space-xs);
	}
	h1 {
		font-size: 2rem;
		font-weight: 800;
		margin: 0 0 var(--space-sm);
		line-height: 1.2;
		/* The title is user-supplied, so one unbreakable token — a URL, a German
		 * compound, a long id — is wider at 2rem than a narrow viewport's text
		 * column, and an unbreakable word pushes the whole document open (the
		 * § 535 failure, from content rather than from a rule). A length CHECK
		 * cannot prevent this: it bounds the string, not the longest word. */
		overflow-wrap: break-word;
	}
	.event-facts p {
		margin: 0 0 var(--space-xs);
		overflow-wrap: anywhere;
	}
	.event-facts .desc {
		white-space: pre-wrap;
	}
	.status-row {
		display: inline-flex;
		align-items: center;
		gap: var(--space-sm);
		flex-wrap: wrap;
		max-width: 100%;
		padding: var(--space-xs) var(--space-md);
		background: var(--color-bg-secondary);
		border: 1px solid var(--color-border);
		border-radius: 1.5rem;
	}
	.status-dot {
		display: inline-block;
		width: 0.65rem;
		height: 0.65rem;
		border-radius: 50%;
		background: var(--color-text-tertiary);
	}
	.status-idle { background: var(--color-text-tertiary); }
	.status-armed { background: var(--color-warning); }
	.status-running {
		background: var(--color-success);
		animation: pulse 1.2s ease-in-out infinite;
	}
	.status-finished { background: var(--color-text-secondary); }
	.status-cancelled { background: var(--color-danger); }
	.status-label {
		font-weight: 700;
		font-size: 0.85rem;
		text-transform: uppercase;
		letter-spacing: 0.06em;
	}
	.status-sub {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}

	@keyframes pulse {
		0%, 100% { opacity: 1; }
		50% { opacity: 0.4; }
	}

	.layout {
		display: grid;
		grid-template-columns: minmax(0, 1fr) minmax(0, 1.3fr);
		gap: var(--space-lg);
		margin-bottom: var(--space-xl);
	}
	@media (max-width: 64rem) {
		.layout {
			grid-template-columns: minmax(0, 1fr);
		}
	}

	.leaderboard,
	.results {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-lg);
		/* Container queries so the dense runner-row layout
		 * (rank + avatar + name + distance + elapsed + tag)
		 * adapts to the leaderboard's actual column width — the
		 * grid layout above can shrink the column on the
		 * 64rem-viewport boundary, and the runner row would
		 * otherwise overflow with long names. Mirrors the panel-
		 * polish pattern from /runs/[id] + /routes/[id]. */
		container-type: inline-size;
		container-name: leaderboard;
	}
	.results {
		margin-bottom: var(--space-xl);
	}

	:global(.live-section-head) {
		margin-bottom: var(--space-md);
	}
	:global(.live-section-head.live-section-head-spaced) {
		margin-top: var(--space-lg);
	}
	.count {
		font-size: 0.85rem;
		color: var(--color-text-tertiary);
		font-variant-numeric: tabular-nums;
		background: var(--color-bg-secondary);
		padding: 0.1rem 0.5rem;
		border-radius: 999px;
		font-weight: 600;
	}

	.empty-inline {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-lg);
		background: var(--color-bg-secondary);
		border-radius: var(--radius-md);
		color: var(--color-text-secondary);
	}
	.empty-inline .material-symbols {
		font-size: 1.6rem;
		color: var(--color-text-tertiary);
		flex-shrink: 0;
	}
	.empty-inline p {
		margin: 0;
		font-size: 0.9rem;
		line-height: 1.5;
	}

	.map-side {
		display: flex;
	}
	/* The last column is the map's, beside the board or under it. */
	.trails-cut {
		grid-column: -2 / -1;
		margin: calc(-1 * var(--space-sm)) 0 0;
		font-size: 0.85rem;
	}
	.map-card {
		position: relative;
		flex: 1;
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		overflow: hidden;
		min-height: 24rem;
	}
	.map-card-empty {
		display: flex;
		flex-direction: column;
		align-items: center;
		justify-content: center;
		gap: var(--space-sm);
		text-align: center;
		padding: var(--space-xl);
		color: var(--color-text-tertiary);
	}
	.map-card-empty .material-symbols {
		font-size: 2.5rem;
	}
	.map-card-empty p {
		margin: 0;
		max-width: 22rem;
		font-size: 0.9rem;
		line-height: 1.5;
	}
	.race-map {
		width: 100%;
		height: 100%;
		min-height: 24rem;
	}
	.map-consent-veil {
		display: flex;
		align-items: center;
		justify-content: center;
		padding: var(--space-lg);
	}
	.map-consent-card {
		max-width: 30rem;
		text-align: start;
	}
	.map-consent-card h2 {
		margin: 0 0 var(--space-sm);
		font-size: 1.1rem;
	}
	.map-consent-card p {
		margin: 0 0 var(--space-md);
		line-height: 1.5;
		color: var(--color-text-secondary);
		font-size: 0.92rem;
	}

	.runners {
		list-style: none;
		padding: 0;
		margin: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.runner {
		display: grid;
		grid-template-columns: 2.2rem 2rem 1fr auto auto auto auto;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md);
		background: var(--color-bg-secondary);
		border: 1px solid transparent;
		border-radius: var(--radius-md);
		font-size: 0.9rem;
		transition: border-color 0.12s ease, transform 0.12s ease;
	}
	.runner:hover {
		border-color: var(--color-border);
		transform: translateX(calc(2px * var(--dir-sign)));
	}
	.runner.held {
		border-style: dashed;
		border-color: var(--color-border);
	}
	.runner.pending .pos {
		color: var(--color-text-tertiary);
	}
	.dnf-row {
		grid-template-columns: 2.2rem 2rem 1fr auto;
	}

	.pos {
		font-weight: 800;
		color: var(--color-primary-text);
		font-variant-numeric: tabular-nums;
		font-size: 0.95rem;
	}
	.avatar {
		width: 2rem;
		height: 2rem;
		border-radius: 50%;
		display: inline-flex;
		align-items: center;
		justify-content: center;
		font-weight: 700;
		font-size: 0.72rem;
		letter-spacing: 0.02em;
	}
	.name {
		font-weight: 600;
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.freshness {
		display: block;
		font-weight: 500;
		font-size: 0.72rem;
		color: var(--color-text-tertiary);
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.freshness.stale {
		color: var(--color-warning-text);
	}
	.stale-badge {
		font-weight: 800;
		letter-spacing: 0.05em;
		margin-inline-end: 0.3rem;
	}
	.runner.stale {
		border-color: color-mix(in srgb, var(--color-warning) 45%, transparent);
		background: color-mix(in srgb, var(--color-warning) 8%, var(--color-bg-secondary));
	}
	.runner.coarse {
		border-color: color-mix(in srgb, var(--color-warning) 45%, transparent);
		background: color-mix(in srgb, var(--color-warning) 8%, var(--color-bg-secondary));
	}
	.freshness.coarse {
		color: var(--color-warning-text);
	}
	/* Coarse last-seen badge: an amber chip on the leaderboard row so a
	 * spectator reads the runner's position as an approximate ~1 km cell,
	 * not a precise live fix. Matches the /live/[id] solo approx-badge. */
	.approx-tag {
		display: inline-flex;
		align-items: center;
		gap: 0.2rem;
		margin-inline-start: 0.35rem;
		padding: 0.05rem 0.4rem;
		border-radius: 9999px;
		font-size: var(--font-size-section-label);
		font-weight: 700;
		text-transform: uppercase;
		letter-spacing: 0.03em;
		vertical-align: middle;
		background: color-mix(in srgb, var(--color-warning) 18%, transparent);
		color: var(--color-warning-text);
		border: 1px solid color-mix(in srgb, var(--color-warning) 35%, transparent);
	}
	.approx-tag .material-symbols {
		font-size: 0.85rem;
	}
	/* Cells of the row's own grid until the row stacks. */
	.stats {
		display: contents;
	}
	.dist,
	.pace,
	.elapsed {
		font-variant-numeric: tabular-nums;
		color: var(--color-text-secondary);
		font-size: 0.88rem;
	}
	.elapsed {
		font-weight: 700;
		color: var(--color-text);
	}
	.dnf {
		color: var(--color-danger-text);
		font-weight: 700;
		font-size: 0.75rem;
		letter-spacing: 0.05em;
	}
	.course-title {
		margin: var(--space-md) 0 var(--space-xs);
		font-size: 0.95rem;
	}
	.method-chip {
		margin-inline-start: 0.35rem;
		padding: 0.05rem 0.4rem;
		border-radius: 9999px;
		font-size: var(--font-size-section-label);
		font-weight: 700;
		text-transform: uppercase;
		letter-spacing: 0.03em;
		vertical-align: middle;
		background: var(--color-bg-tertiary);
		color: var(--color-text-secondary);
	}
	.pending-tag {
		background: color-mix(in srgb, var(--color-warning) 18%, transparent);
		color: var(--color-warning-text);
		font-size: var(--font-size-section-label);
		font-weight: 700;
		padding: 0.15rem 0.5rem;
		border-radius: 999px;
		letter-spacing: 0.05em;
		text-transform: uppercase;
	}

	@media (max-width: 48rem) {
		.runner {
			grid-template-columns: 1.8rem 1.8rem minmax(0, 1fr);
			grid-template-areas:
				'pos avatar name'
				'. . stats';
			row-gap: 0.25rem;
		}
		.runner .pos { grid-area: pos; }
		.runner .avatar { grid-area: avatar; }
		.runner .name { grid-area: name; }
		.runner .stats {
			grid-area: stats;
			display: flex;
			flex-wrap: wrap;
			align-items: center;
			gap: 0 var(--space-md);
			min-width: 0;
		}
	}

	/* Container-query mirror — fires when the leaderboard COLUMN
	 * is narrow even on a wide viewport (the 1fr|1.3fr grid puts
	 * the leaderboard around 420 px at 1024 px viewports, and the
	 * runner row's 5-cell layout breaks below ~380 px). Same
	 * stacked grid as the mobile rule. */
	@container leaderboard (max-width: 380px) {
		.runner {
			grid-template-columns: 1.8rem 1.8rem minmax(0, 1fr);
			grid-template-areas:
				'pos avatar name'
				'. . stats';
			row-gap: 0.25rem;
		}
		.runner .pos { grid-area: pos; }
		.runner .avatar { grid-area: avatar; }
		.runner .name { grid-area: name; }
		.runner .stats {
			grid-area: stats;
			display: flex;
			flex-wrap: wrap;
			align-items: center;
			gap: 0 var(--space-md);
			min-width: 0;
		}
	}
	/* Large text on a phone: the room left beside the avatar is narrower than
	 * one pace, so the numbers take the row's whole width. */
	@container leaderboard (max-width: 14rem) {
		.runner {
			grid-template-areas:
				'pos avatar name'
				'stats stats stats';
		}
	}
	.error-banner {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-md) var(--space-lg);
		background: rgba(239, 68, 68, 0.08);
		border: 1px solid rgba(239, 68, 68, 0.3);
		border-radius: var(--radius-md);
		color: var(--color-text);
	}
	.error-banner > div {
		flex: 1;
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
	}
	.results-ended {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-md);
		color: var(--color-text-secondary);
	}
	.error-detail {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.error-banner .material-symbols {
		color: var(--color-danger-text);
		font-size: 1.4rem;
	}
</style>
