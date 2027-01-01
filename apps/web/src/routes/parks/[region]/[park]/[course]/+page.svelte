<script lang="ts">
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import AdminEffortLink from '#lib/components/AdminEffortLink.svelte';
	import VerifiedTimeBadge from '#lib/components/VerifiedTimeBadge.svelte';
	import { tick, untrack } from 'svelte';
	import { MediaQuery } from 'svelte/reactivity';
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { formatList } from '#lib/i18n/list_format.ts';
	import { routeSurfaceLabel } from '#lib/i18n/enum_labels.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { isSignInUnread } from '#lib/core/supabase_error.ts';
	import { activeFormatLocale, formatDuration } from '#lib/format/time.ts';
	import { seasonReopensLabel } from '#lib/parks/season_reopens.ts';
	import { formatElevation, getUnit } from '#lib/format/units.svelte.ts';
	import {
		fetchGlobalSegmentBoardStanding,
		fetchGlobalSegmentCompletions,
		fetchGlobalSegmentLeaderboard,
		fetchPark,
		fetchParkCourses,
		SEGMENT_AGE_BANDS,
		type BoardStanding,
		type CompletionsEntry,
		type GlobalSegmentLeaderboardEntry,
		type Park,
		type ParkCourse,
		type SegmentAgeBand,
		type SegmentGenderFilter,
	} from '#lib/core/data.ts';
	import { boardScrollStep } from '#lib/parks/course_board_scroll.ts';
	import {
		boardPeriodArgs,
		boardPeriodParam,
		COURSE_BOARD_HASH,
		checkpointMarks,
		courseAttribution,
		courseEnds,
		courseOffersWayfinding,
		parkCourseGpx,
		parseBoardPeriod,
		parkKindOf,
		parseSharedUse,
		regionCodeFromSlug,
		regionName,
		regionSlug,
		stepBoardMonth,
		type BoardPeriod,
		type ParkNow,
	} from '#lib/parks/park_courses.ts';
	import { monthYearLabel } from '#lib/format/calendar.ts';
	import { safeFileStem } from '#lib/routes/file_name.ts';
	import { downloadFile } from '#lib/routes/gpx.ts';
	import { PUBLIC_SITE_URL } from '$app/env/public';
	import { siteOrigin } from '#lib/core/site_url.ts';
	import { buildCourseShareCanonical } from '#lib/share/share_course_meta.ts';
	import {
		DIFFICULTY_LABEL,
		SHAPE_LABEL,
		STATUS_LABEL,
		courseCredit,
		courseStatusLine,
		labelKey,
	} from '#lib/parks/park_labels.ts';
	import { courseLapsChip, courseShapeShown } from '#lib/parks/park_course_distance.ts';
	import { fmtCourseDistance } from '#lib/parks/course_distance_format.ts';
	import {
		badgeAtOverview,
		checkpointPinColour,
		courseBoxGates,
		courseBoxInstruction,
		courseKeyKinds,
		type CourseKeyKind,
	} from '#lib/parks/course_map.ts';
	import { COURSE_JUMP_MAX_ZOOM, courseJumps, type CourseJumpTarget } from '#lib/parks/course_jump.ts';
	import { PUBLIC_MAPTILER_KEY } from '$app/env/public';
	import { basemapIsDarkFromEnv } from '#lib/routes/map-style.svelte.ts';
	import Avatar from '#lib/components/Avatar.svelte';
	import OldMatchNote from '#lib/components/OldMatchNote.svelte';
	import ParkPartOf from '#lib/components/parks/ParkPartOf.svelte';
	import ParkCourseGroupRuns from '#lib/components/parks/ParkCourseGroupRuns.svelte';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import type { ActionMenuItem } from '#lib/util/action_menu.ts';
	import HelpLink from '#lib/components/help/HelpLink.svelte';
	import RunMap from '#lib/components/RunMap.svelte';
	import type { MapMarkerPin } from '#lib/components/RunMap.svelte';
	import ElevationProfile from '#lib/components/ElevationProfile.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import SignInUnread from '#lib/components/SignInUnread.svelte';
	import ClosureSourceLink from '#lib/components/ClosureSourceLink.svelte';
	import { readClosureNote } from '#lib/parks/closure_note.ts';
	import ParkCourseNotices from '#lib/components/parks/ParkCourseNotices.svelte';
	import CourseEndsBlock from '#lib/components/parks/CourseEndsBlock.svelte';
	import RecordInAppNote from '#lib/components/RecordInAppNote.svelte';
	import ParkCourseRouteGuide from '#lib/components/parks/ParkCourseRouteGuide.svelte';
	import { parseRouteGuide } from '#lib/parks/route_guide.ts';
	import { boundsWithWalk, parseWalkIn } from '#lib/parks/walk_in.ts';
	import ParkCourseReportDialog from '#lib/components/parks/ParkCourseReportDialog.svelte';
	import BoardFlagDialog from '#lib/components/parks/BoardFlagDialog.svelte';
	import { canFlagEntry } from '#lib/parks/flag_time.ts';
	import ParkMapLegend, { type ParkMapLegendItem } from '#lib/components/parks/ParkMapLegend.svelte';
	import HeadToHeadDialog from '#lib/components/HeadToHeadDialog.svelte';
	import type { TrackPoint } from '#lib/types.ts';
	import { signInUrl } from '#lib/core/post_auth_route.ts';
	import { smartBack } from '#lib/util/smart_back.ts';

	let { data } = $props();

	// Back is always the course's park, showing this course; arriving from
	// that park pops history so its list and preview come back as they were.
	const back = smartBack((from) => from === `/parks/${data.region}/${data.park}`);

	// The indexable home of a course is its share page, keyed by the same
	// three slugs as this URL, so the canonical needs no data load. The
	// region is lower-cased: this page reads `US-VA` as `us-va`, the share
	// page does not.
	let canonicalUrl = $derived(
		buildCourseShareCanonical(
			siteOrigin(PUBLIC_SITE_URL),
			`${regionSlug(data.region)}/${data.park}/${data.course}`,
		),
	);

	let park = $state<Park | null>(null);
	let course = $state<ParkCourse | null>(null);
	let loading = $state(true);
	let loadFailed = $state(false);

	type BoardKind = 'fastest' | 'completions';
	let boardKind = $state<BoardKind>('fastest');
	// Read from `?period=` once the park says what month it is there; null
	// until then. This year is the default and keeps the URL bare.
	let period = $state<BoardPeriod | null>(null);
	let genderFilter = $state<SegmentGenderFilter | null>(null);
	let ageFilter = $state<SegmentAgeBand | null>(null);
	let fastest = $state<GlobalSegmentLeaderboardEntry[] | null>(null);
	let completions = $state<CompletionsEntry[] | null>(null);
	let boardFailed = $state(false);
	// A board read failed on a sign-in that could not be refreshed. The page
	// loads again when that sign-in comes back.
	let boardUnread = $state(false);
	// The leaderboard card's reading of this year's fastest board. Null while
	// it loads and when the read failed: the card then only says where it
	// goes, since the board has its own failed state and retry.
	let standing = $state<BoardStanding | null>(null);
	// The runner's own place when the listed rows stop short of it.
	let myPlace = $state<BoardStanding['mine']>(null);
	let boardSection = $state<HTMLElement>();
	let showHeadToHead = $state(false);
	let showReport = $state(false);
	const pageActions = $derived<ActionMenuItem[]>([
		{
			id: 'report',
			label: m('parks.report.action'),
			icon: 'flag',
			onSelect: () => (showReport = true),
			testid: 'park-course-report',
		},
	]);
	// The board entry being flagged ("Flag this time", decisions § 2634).
	let flagEntry = $state<GlobalSegmentLeaderboardEntry | null>(null);
	// Whether the course has any time at all, on any board: until it has, the
	// board kinds, seasons and filters have nothing to switch between, so the
	// section is an invitation instead. Read from the all-time completions
	// board, which throws on a failed read rather than reading as empty.
	let anyTimes = $state<boolean | null>(null);
	let probeFailed = $state(false);
	let chartHoverIdx = $state<number | null>(null);

	const parkNow = $derived<ParkNow | null>(park ? { season: park.park_season, month: park.park_month } : null);
	const periodArgs = $derived(period ? boardPeriodArgs(period) : null);
	const prevMonth = $derived(period && parkNow ? stepBoardMonth(period, -1, parkNow) : null);
	const nextMonth = $derived(period && parkNow ? stepBoardMonth(period, 1, parkNow) : null);

	// The choice is a shallow navigation, as `?show=` on Races & courses is:
	// the board reloads, the map and the scroll stay. `page.shallow.url` is
	// what it wrote; a `?period=` link followed while the page is open lands
	// in `page.url`.
	const shownUrl = () => page.shallow?.url ?? page.url;
	$effect(() => {
		const raw = shownUrl().searchParams.get('period');
		if (!parkNow) return;
		const next: BoardPeriod = parseBoardPeriod(raw, parkNow) ?? { kind: 'year', season: parkNow.season };
		// The card's jump to the board changes the address but not the period:
		// the same period set again would empty the board and read it afresh.
		untrack(() => {
			if (!period || boardPeriodParam(period) !== boardPeriodParam(next)) period = next;
		});
	});

	const boardSignInHref = $derived(signInUrl(`${shownUrl().pathname}${shownUrl().search}#${COURSE_BOARD_HASH}`));

	function setPeriod(next: BoardPeriod) {
		period = next;
		const url = shownUrl();
		const params = new URLSearchParams(url.search);
		const value = boardPeriodParam(next);
		if (value) params.set('period', value);
		else params.delete('period');
		const rest = params.toString();
		void goto(`${url.pathname}${rest ? `?${rest}` : ''}${url.hash}`, { replace: true, shallow: true });
	}

	function thisMonth(): BoardPeriod | null {
		return parkNow ? { kind: 'month', season: parkNow.season, month: parkNow.month } : null;
	}

	// Curated catalogue geometry (a world-readable table), never a runner's
	// trace, so it renders directly.
	const mapTrack = $derived<TrackPoint[]>(
		(course?.segment.waypoints ?? []).map((w) => ({
			lat: Number(w.lat),
			lng: Number(w.lng),
			ele: w.ele,
		})),
	);

	// The stored start and finish lines, drawn as a green start box and a red
	// finish box (one start box when they share a spot) with one plain sentence; null when the segment lacks either,
	// and the page shows its pins as before.
	const boxGates = $derived(course ? courseBoxGates(course.segment) : null);
	// Where the course starts and finishes, as the matcher times it: its line
	// centres, else the ends of the drawn line; one place where the map draws
	// one box or one pin for both. A closed course invites nobody to it.
	const ends = $derived(
		course && courseOffersWayfinding(course.status) ? courseEnds({ line: mapTrack, gates: boxGates }) : null,
	);
	// The walk from the car park or the trail's beginning to the start line,
	// for a lap race whose start sits up its lead-in (issue #1584).
	const walkIn = $derived(ends ? parseWalkIn(course?.walk_in) : null);
	const walkInLine = $derived(walkIn?.line ?? null);
	// What the map marks for the checkpoints: an out-and-back's last one is the
	// turn, and checkpoints close enough to hide each other share a marker.
	const marks = $derived(
		course
			? checkpointMarks({ checkpoints: course.checkpoints ?? [], line: mapTrack, shape: course.course_shape })
			: [],
	);
	const turn = $derived(marks.find((k) => k.kind === 'turn') ?? null);
	const boxInstruction = $derived.by(() => {
		if (!boxGates) return null;
		const said = courseBoxInstruction(boxGates, turn !== null, course?.laps);
		return m(said.key, said.params);
	});
	// Where the map's jump-to controls take it: the start and finish tags on
	// the map and their entries in the key (one Start and finish where they
	// share a box), and the Whole course button among the zoom controls.
	const jumps = $derived(courseJumps({ gates: boxGates, line: mapTrack }));
	// The one reading of the breakpoint: the markup arranges the blocks by it
	// and the styles follow the class it sets, so the two cannot disagree.
	const wide = new MediaQuery('min-width: 72rem');
	const twoColumns = $derived(wide.current && mapTrack.length >= 2);
	let runMap = $state<ReturnType<typeof RunMap>>();
	let locateNote = $state<string | null>(null);
	let mapLoaded = $state(false);
	function jumpMap(target: CourseJumpTarget) {
		const jump = jumps.find((j) => j.target === target);
		if (!jump) return;
		if (target === 'course') runMap?.jumpTo(target, walkIn ? boundsWithWalk(jump.bounds, walkIn.line) : jump.bounds);
		else runMap?.jumpTo(target, jump.bounds, COURSE_JUMP_MAX_ZOOM);
	}
	const courseJump = $derived(
		jumps.length > 0
			? {
					names: {
						start: m('parks.mapJumpStart'),
						finish: m('parks.mapJumpFinish'),
						startFinish: m('parks.mapJumpStartFinish'),
						course: m('parks.mapJumpWholeCourse'),
					},
					onJump: jumpMap,
				}
			: null,
	);
	// The key's start and finish entries, by the target they jump to.
	const KEY_JUMP: Partial<Record<CourseKeyKind, CourseJumpTarget>> = {
		start: 'start',
		startBox: 'start',
		finish: 'finish',
		finishBox: 'finish',
		startFinish: 'startFinish',
		startFinishBox: 'startFinish',
	};
	const gateBoxes = $derived(
		boxGates
			? {
					...boxGates,
					labels: {
						start: m('parks.legendStart'),
						finish: m('parks.legendFinish'),
						both: m('parks.legendStartFinish'),
					},
				}
			: null,
	);

	// Each read counts itself, and only the latest one's answer is shown: an
	// earlier read (the course before an in-place navigation, the filter
	// before the last change) can answer after a later one.
	let loadSeq = 0;
	let boardSeq = 0;
	let standingSeq = 0;
	const BOARD_ROWS = 50;
	// Board reads still out, the dropped ones included, so a test can tell
	// when a late answer has been handled rather than sleeping on it. Counted
	// untracked: the effects that start a read must not re-run when it ends.
	let boardReadsOut = $state(0);
	// What a screen reader hears once a board the runner changed has loaded
	// (WCAG 4.1.3): the kind, the period and the filters each clear the list
	// to "Loading…" and refill it in place. Cleared as each read starts, so
	// the same count twice is still a change; the first board a course shows
	// is part of the page and says nothing.
	let boardStatus = $state('');
	let boardShown = false;

	async function load() {
		const seq = ++loadSeq;
		const { region, park: parkSlug, course: courseSlug } = data;
		loading = true;
		loadFailed = false;
		boardUnread = false;
		try {
			const regionCode = regionCodeFromSlug(region);
			const nextPark = regionCode ? await fetchPark(regionCode, parkSlug) : null;
			const courses = nextPark ? await fetchParkCourses(nextPark.id) : [];
			if (seq !== loadSeq) return;
			park = nextPark;
			course = courses.find((c) => c.slug === courseSlug) ?? null;
		} catch (e) {
			if (seq !== loadSeq) return;
			console.error('park course load failed', e);
			loadFailed = true;
		} finally {
			if (seq === loadSeq) loading = false;
		}
	}

	async function refreshBoard(segmentId: string) {
		const seq = ++boardSeq;
		untrack(() => boardReadsOut++);
		boardFailed = false;
		fastest = null;
		completions = null;
		myPlace = null;
		boardStatus = '';
		const args = periodArgs ?? { season: null, month: null };
		try {
			if (boardKind === 'fastest') {
				const rows = await fetchGlobalSegmentLeaderboard(segmentId, {
					gender: genderFilter,
					ageBand: ageFilter,
					season: args.season,
					month: args.month,
				}, BOARD_ROWS);
				if (seq === boardSeq) fastest = rows;
				if (seq === boardSeq) settleBoard(rows.length);
				if (rows.length >= BOARD_ROWS && !rows.some((r) => r.effort.user_id === auth.user?.id)) {
					try {
						const mine = (
							await fetchGlobalSegmentBoardStanding(segmentId, {
								gender: genderFilter,
								ageBand: ageFilter,
								season: args.season,
								month: args.month,
							})
						).mine;
						if (seq === boardSeq) myPlace = mine;
					} catch (e) {
						// The board stands without it.
						console.warn('park course own place read failed', e);
					}
				}
			} else {
				const rows = await fetchGlobalSegmentCompletions(segmentId, args.season, BOARD_ROWS, args.month);
				if (seq === boardSeq) completions = rows;
				if (seq === boardSeq) settleBoard(rows.length);
			}
		} catch (e) {
			if (seq !== boardSeq) return;
			console.error('park course board failed', e);
			boardFailed = true;
			boardUnread = isSignInUnread(e);
		} finally {
			untrack(() => boardReadsOut--);
		}
	}

	function settleBoard(n: number) {
		if (boardShown) boardStatus = m('parks.boardStatus', { n });
		boardShown = true;
	}

	// The probe starts a course's board afresh, so it also retires any board
	// read still out for the course before.
	async function probeBoard(segmentId: string) {
		const seq = ++boardSeq;
		untrack(() => boardReadsOut++);
		boardShown = false;
		boardStatus = '';
		probeFailed = false;
		anyTimes = null;
		try {
			const found = (await fetchGlobalSegmentCompletions(segmentId, null, 1)).length > 0;
			if (seq === boardSeq) anyTimes = found;
		} catch (e) {
			if (seq !== boardSeq) return;
			console.error('park course board probe failed', e);
			probeFailed = true;
			boardUnread = isSignInUnread(e);
		} finally {
			untrack(() => boardReadsOut--);
		}
	}

	$effect(() => {
		if (course && auth.loggedIn) void probeBoard(course.segment.id);
	});

	async function readStanding(segmentId: string, season: number) {
		const seq = ++standingSeq;
		standing = null;
		try {
			const next = await fetchGlobalSegmentBoardStanding(segmentId, { season });
			if (seq === standingSeq) standing = next;
		} catch (e) {
			console.warn('park course board standing read failed', e);
		}
	}

	const standingSegment = $derived(course?.segment.id ?? null);
	const standingSeason = $derived(parkNow?.season ?? null);
	$effect(() => {
		if (standingSegment && standingSeason && auth.loggedIn) void readStanding(standingSegment, standingSeason);
	});

	// A link to the board (a month-close notice, a run's course chip) lands
	// before the course has loaded, when there is nothing to scroll to yet.
	// The board also remounts when the layout changes width, which must not
	// scroll a second time.
	let boardScrolledFor: string | null = null;
	$effect(() => {
		const section = boardSection;
		const step = boardScrollStep(boardScrolledFor, page.url, !!section);
		boardScrolledFor = step.scrolledFor;
		if (!step.scroll || !section) return;
		void tick().then(() => section.scrollIntoView());
	});

	$effect(() => {
		const deps = [boardKind, periodArgs?.season, periodArgs?.month, genderFilter, ageFilter];
		void deps;
		if (course && auth.loggedIn && anyTimes && period) void refreshBoard(course.segment.id);
	});

	// Keyed on the address, not run once on mount: a link from one course to
	// another (the notification bell's, in the layout) reuses this component.
	$effect(() => {
		void [data.region, data.park, data.course];
		void auth.ready().then(load);
	});

	function downloadGpx() {
		if (!park || !course) return;
		const gpx = parkCourseGpx({
			name: course.segment.name,
			waypoints: mapTrack,
			checkpoints: course.checkpoints,
			attribution: courseAttribution(course.geometry_source, {
				name: park.name,
				websiteUrl: park.website_url,
			}),
			guide: routeGuide ? { guide: routeGuide, checkedAt: course.route_guide_checked_at } : null,
		});
		downloadFile(gpx, `${safeFileStem(course.segment.name, 'course')}.gpx`, 'application/gpx+xml');
	}

	// A stored `road` surface is a paved course: on a park or a shared-use
	// trail it reads "Paved", never as a run on a road (decisions § 2582).
	const courseSurfaceLabel = (surface: string) =>
		surface === 'road' ? m('parks.surfacePaved') : routeSurfaceLabel(surface);
	const shapeKey = $derived(courseShapeShown(course?.course_shape) ? labelKey(SHAPE_LABEL, course?.course_shape) : null);
	const laps = $derived(courseLapsChip(course?.laps));
	const routeGuide = $derived(parseRouteGuide(course?.route_guide));
	const difficultyKey = $derived(labelKey(DIFFICULTY_LABEL, course?.difficulty));
	const statusKey = $derived(labelKey(STATUS_LABEL, course?.status));
	const closureNote = $derived(readClosureNote(course?.status_note));
	const credit = $derived(courseCredit(course?.attribution, course?.geometry_source));

	const prefersDark = typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;
	const darkBasemap = $derived(basemapIsDarkFromEnv(PUBLIC_MAPTILER_KEY ?? '', prefersDark));
	const checkpointPins = $derived<MapMarkerPin[]>(
		marks
			.filter((k) => k.kind === 'numbered')
			.map((k) => ({
				id: `checkpoint-${k.numbers[0]}`,
				label: m('parks.checkpointShort', { n: formatList(k.numbers.map(String), 'plain') }),
				color: checkpointPinColour(darkBasemap),
				lat: k.lat,
				lng: k.lng,
			})),
	);
	// The whole-course view: the km / mile badges of one pass over the ground
	// (one lap, or an out-and-back's way out), every 5th on a long one until
	// zoomed in, and the checkpoint names only once zoomed in.
	const courseOverview = $derived.by(() => {
		if (!course) return null;
		const passes =
			course.course_shape === 'out_and_back' ? 2 : course.laps != null && course.laps > 1 ? course.laps : 1;
		const passM = Number(course.segment.distance_m) / passes;
		const passUnits = passM / (getUnit() === 'mi' ? 1609.344 : 1000);
		return {
			lapM: passes > 1 ? passM : null,
			badgeAtOverview: (label: number) => badgeAtOverview(label, passUnits),
		};
	});
	const turnaround = $derived(turn ? { lat: turn.lat, lng: turn.lng, label: m('parks.turnAround') } : null);
	// Whether the map draws any km / mile badge right now: they thin with the
	// zoom and give way to checkpoint dots, so the key asks the map.
	let badgesShown = $state(false);
	const KEY_LABEL: Record<CourseKeyKind, () => string> = {
		start: () => m('parks.legendStart'),
		finish: () => m('parks.legendFinish'),
		startFinish: () => m('parks.legendStartFinish'),
		startBox: () => m('parks.legendStart'),
		finishBox: () => m('parks.legendFinish'),
		startFinishBox: () => m('parks.legendStartFinish'),
		walkIn: () => m('parks.legendWalkIn'),
		checkpoint: () => m('parks.legendCheckpoint'),
		turnaround: () => m('parks.legendTurnAround'),
		distance: () => (getUnit() === 'mi' ? m('parks.legendMileMarker') : m('parks.legendKmMarker')),
		direction: () => m('parks.legendDirection'),
	};
	const legendItems = $derived<ParkMapLegendItem[]>(
		courseKeyKinds({
			gates: boxGates,
			line: mapTrack,
			walkIn: walkIn !== null,
			checkpointMarkers: checkpointPins.length,
			turnaround: turnaround !== null,
			badgesShown,
		}).map((kind) => {
			const target = KEY_JUMP[kind];
			// A jump only once the map is there to move.
			const action =
				target && mapLoaded && courseJump && jumps.some((j) => j.target === target)
					? { label: courseJump.names[target], run: () => jumpMap(target) }
					: undefined;
			return { kind, label: KEY_LABEL[kind](), action };
		}),
	);
	// The profile and the map share an index, so the profile needs a height
	// on every point of the line or none at all.
	const elevations = $derived.by<number[] | null>(() => {
		if (mapTrack.length < 2) return null;
		const out: number[] = [];
		for (const p of mapTrack) {
			const e = Number(p.ele);
			if (p.ele == null || !Number.isFinite(e)) return null;
			out.push(e);
		}
		let lo = Infinity;
		let hi = -Infinity;
		for (const e of out) {
			if (e < lo) lo = e;
			if (e > hi) hi = e;
		}
		return hi > lo ? out : null;
	});
	const seasonReopens = $derived(seasonReopensLabel(course, activeFormatLocale()));
	const statusCheckedLabel = $derived(
		course?.status_checked_at
			? new Date(course.status_checked_at).toLocaleDateString(activeFormatLocale(), { dateStyle: 'medium' })
			: null,
	);
</script>

<svelte:head>
	<title>{course?.segment.name ?? m('parks.title')}</title>
	<link rel="canonical" href={canonicalUrl} />
</svelte:head>

<div class="page">
	<a href="/parks/{data.region}/{data.park}?course={encodeURIComponent(data.course)}" class="back-link" onclick={back.handle} data-testid="park-course-back">
		<span class="material-symbols" aria-hidden="true">arrow_back</span>
		{park?.name ?? m('common.back')}
	</a>

	{#if loading}
		<p class="loading">&nbsp;</p>
	{:else if loadFailed}
		<EmptyState icon="error" tone="danger" title={m('parks.courseLoadFailed')} role="alert" data-testid="park-course-load-error">
			{#snippet actions()}
				<button
					type="button"
					class="btn btn-outline"
					onclick={handsFocus(load, ['[data-testid="park-course-load-error"] button', '#main-content h1', '#main-content .empty-state-title'])}
				>{m('parks.retry')}</button>
			{/snippet}
		</EmptyState>
	{:else if !park || !course}
		<EmptyState
			icon="route"
			title={m('parks.courseNotFoundTitle')}
			text={m('parks.courseNotFoundBody')}
			data-testid="park-course-not-found"
		/>
	{:else}
		<!-- A snippet so the blocks inside it, snippets themselves, see a park
		     and a course that are there: a closure does not keep the check above. -->
		{#snippet detail(park: Park, course: ParkCourse)}
			{const wayfinding = $derived(courseOffersWayfinding(course.status))}
			{const canSeeRoute = $derived(!!course.route_id && wayfinding)}
			{const canDownload = $derived(mapTrack.length >= 2 && wayfinding)}
			<!-- One heading row, then the map: only a closed course's warning
			     comes between them (issue #1631 rule 2). -->
			<header class="detail-header">
				<div class="title-row">
					<h1>{course.segment.name}</h1>
					<HelpLink route="/parks/[region]/[park]/[course]" />
					<div class="page-menu">
						<ActionMenu items={pageActions} label={m('session.menu')} icon="more_horiz" menuOnly testid="park-course-actions" />
					</div>
				</div>
				{#if course.status === 'closed'}
					<p class="closed-banner" data-testid="park-course-closed">
						<span class="material-symbols" aria-hidden="true">block</span>
						{m('parks.closedBanner')}
					</p>
				{/if}
			</header>

			<div class={['course-layout', { 'two-columns': twoColumns }]}>
				<!-- Each block is written once, in the order a phone shows them, and laid
				     out twice below: one column in that order, or from 72rem two
				     independent columns. The document order is the order on screen at
				     either width, which is the order a keyboard and a screen reader
				     follow (WCAG 1.3.2, 2.4.3). -->
				{#snippet summaryBlock()}
					<div class="summary">
						<p class="meta" data-testid="park-course-meta">
							<span class="material-symbols" aria-hidden="true">park</span>
							{park.name}&nbsp;·&nbsp;{regionName(park.region_code)}
						</p>
						<ParkPartOf parkId={park.id} />
						<div class="key-stats" data-testid="park-course-stats">
							<div class="key-stat">
								<span class="key-stat-value">
									<span data-testid="park-course-distance">{fmtCourseDistance(course.segment.distance_m)}</span>
									{#if laps}<span class="chip" data-testid="park-course-laps">{m('parks.lapsChip', { n: laps })}</span>{/if}
								</span>
								<span class="key-stat-label">{m('parks.statDistance')}</span>
							</div>
							{#if course.segment.elevation_m != null && Number(course.segment.elevation_m) > 0}
								<div class="key-stat">
									<span class="key-stat-value">{formatElevation(Number(course.segment.elevation_m))}</span>
									<span class="key-stat-label">{m('parks.statElevation')}</span>
								</div>
							{/if}
							{#if shapeKey}
								<div class="key-stat">
									<span class="key-stat-value">{m(shapeKey)}</span>
									<span class="key-stat-label">{m('parks.statShape')}</span>
								</div>
							{/if}
							{#if course.segment.surface}
								<div class="key-stat">
									<span class="key-stat-value">{courseSurfaceLabel(course.segment.surface)}</span>
									<span class="key-stat-label">{m('parks.statSurface')}</span>
								</div>
							{/if}
							{#if difficultyKey}
								<div class="key-stat">
									<span class="key-stat-value">{m(difficultyKey)}</span>
									<span class="key-stat-label">{m('parks.statDifficulty')}</span>
								</div>
							{/if}
						</div>
						{#if course.status !== 'open' && statusKey}
							{#if seasonReopens}
								<!-- The reopening sentence ends in its own full stop, so the note
								     goes on its own line, as on the phone. -->
								<p class="status-line">
									<span data-testid="park-course-season-reopens">{m('parks.seasonReopens', { date: seasonReopens })}</span>
									{#if statusCheckedLabel}
										<span class="muted">({m('parks.statusChecked', { date: statusCheckedLabel })})</span>
									{/if}
								</p>
								{#if course.status_note}
									<p class="status-line" data-testid="park-course-status-note">
										{closureNote.text}
										{#if closureNote.source}<ClosureSourceLink source={closureNote.source} />{/if}
									</p>
								{/if}
							{:else}
								<p class="status-line">
									{courseStatusLine(statusKey, closureNote.text, m)}
									{#if closureNote.source}<ClosureSourceLink source={closureNote.source} />{/if}
									{#if statusCheckedLabel}
										<span class="muted">({m('parks.statusChecked', { date: statusCheckedLabel })})</span>
									{/if}
								</p>
							{/if}
						{/if}
						{#if course.segment.description}
							<p class="description" data-testid="park-course-description">{course.segment.description}</p>
						{/if}
					</div>
				{/snippet}
				<!-- replaceState: Back leaves the page rather than undoing the jump. -->
				{#snippet boardCard()}
					<a class="board-card" href="#{COURSE_BOARD_HASH}" data-sveltekit-replacestate data-testid="park-course-board-card">
						<span class="material-symbols" aria-hidden="true">emoji_events</span>
						<span class="board-card-text">
							<span class="board-card-title">{m('parks.boardTitle')}</span>
							{#if !auth.loggedIn && !auth.signInUnread}
								<span>{m('parks.signInForBoards')}</span>
							{:else if !standing || (standing.leaderSeconds == null && !wayfinding)}
								<!-- A closed course invites nobody to run it. -->
								<span>{m('parks.boardCardOpen')}</span>
							{:else if standing.leaderSeconds == null}
								<span>{m('parks.boardCardNone')}</span>
							{:else}
								{#if standing.mine}
									<span>{m('parks.boardCardMine', { rank: standing.mine.rank, time: formatDuration(standing.mine.seconds) })}</span>
								{/if}
								{#if !standing.mine || standing.mine.rank > 1}
									<span>{m('parks.boardCardFastest', { time: formatDuration(standing.leaderSeconds) })}</span>
								{/if}
							{/if}
						</span>
						<span class="material-symbols" aria-hidden="true">chevron_right</span>
					</a>
				{/snippet}
				{#snippet mapBlock()}
					{#if mapTrack.length >= 2}
						<section class="map-block" aria-label={m('parks.courseMapLabel')}>
							<div class="map-wrap">
								<RunMap bind:this={runMap} bind:loaded={mapLoaded} track={mapTrack} markers={checkpointPins} hoverIdx={chartHoverIdx} {gateBoxes} {turnaround} walkIn={walkInLine} {courseOverview} {courseJump} whereIAm bind:locateNote bind:distanceBadgesShown={badgesShown} />
							</div>
							<div class="live-region" role="status">
								{#if locateNote}
									<p class="locate-note" data-testid="park-course-locate-note">{locateNote}</p>
								{/if}
							</div>
							<ParkMapLegend items={legendItems} testid="park-course-legend" />
							{#if boxInstruction}
								<p class="box-instruction" data-testid="park-course-ends-instruction">{boxInstruction}</p>
								<RecordInAppNote testid="park-course-record-in-app" />
							{/if}
							{#if credit}
								<p class="attribution" data-testid="park-course-attribution">
									{'text' in credit ? credit.text : m(credit.key)}
								</p>
							{/if}
						</section>
					{/if}
				{/snippet}
				{#snippet endsBlock()}
					{#if ends}
						<div class="ends-slot">
							<CourseEndsBlock
								{ends}
								gettingThere={routeGuide?.gettingThere ? { text: routeGuide.gettingThere, lang: routeGuide.lang } : null}
								primary
								{walkIn}
								testidPrefix="park-course"
							/>
						</div>
					{/if}
				{/snippet}
				{#snippet actionsBlock()}
					{#if canSeeRoute || canDownload}
						<div class="course-actions">
							{#if canSeeRoute}
								<!-- The web records no runs, so this opens the course's route
								     page rather than a recorder; the phone's button is Run
								     this course. Under Getting there, the way to the start
								     is the one filled action. -->
								<a
									class={[
										'btn action',
										{ 'btn-primary': !ends, 'btn-outline': !!ends },
									]}
									href="/routes/{course.route_id}"
									data-testid="park-course-route"
								>
									<span class="material-symbols" aria-hidden="true">route</span>
									{m('parks.seeRoute')}
								</a>
							{/if}
							{#if canDownload}
								<button
									type="button"
									class={[
										'btn action',
										{
											'btn-primary': !canSeeRoute && !ends,
											'btn-outline': canSeeRoute || !!ends,
										},
									]}
									onclick={downloadGpx}
									data-testid="park-course-gpx"
								>
									<span class="material-symbols" aria-hidden="true">download</span>
									{m('parks.downloadGpx')}
								</button>
							{/if}
						</div>
					{/if}
				{/snippet}
				{#snippet groupRunsBlock()}
					<ParkCourseGroupRuns
						scope="course"
						courses={[{ id: course.id, name: course.segment.name }]}
					/>
				{/snippet}
				{#snippet noticesBlock()}
					<div class="notices-slot">
						<ParkCourseNotices
							distanceM={Number(course.segment.distance_m)}
							sharedUse={parseSharedUse(course.shared_use)}
							surface={course.segment.surface}
							parkKind={parkKindOf(park)}
							guide={routeGuide}
							testidPrefix="park-course"
						/>
						{#if credit && mapTrack.length < 2}
							<p class="attribution" data-testid="park-course-attribution">
								{'text' in credit ? credit.text : m(credit.key)}
							</p>
						{/if}
					</div>
				{/snippet}
				{#snippet elevationBlock()}
					{#if elevations}
						<div class="elevation elevation-slot" data-testid="park-course-elevation">
							<SectionHeader title label={m('parks.elevationTitle')} />
							<ElevationProfile
								{elevations}
								totalGain={course.segment.elevation_m == null ? null : Number(course.segment.elevation_m)}
								totalDistance={Number(course.segment.distance_m)}
								onhover={(idx) => (chartHoverIdx = idx)}
							/>
						</div>
					{/if}
				{/snippet}
				{#snippet guideBlock()}
					{#if routeGuide && wayfinding}
						<div class="guide-slot">
							<ParkCourseRouteGuide
								guide={routeGuide}
								checkedAt={course.route_guide_checked_at}
								gettingThereAbove={!!ends}
								testidPrefix="park-course"
							/>
						</div>
					{/if}
				{/snippet}
				{#snippet boardBlock()}
					<section
						class="board"
						id={COURSE_BOARD_HASH}
						bind:this={boardSection}
						aria-labelledby="park-board-title"
						data-testid="park-board-section"
						data-reads-out={boardReadsOut}
					>
						<SectionHeader title label={m('parks.boardTitle')} id="park-board-title" />
						<p class="visually-hidden" role="status" data-testid="park-board-status">{boardStatus}</p>
						{#if auth.signInUnread || boardUnread}
							<SignInUnread missing={m('parks.boardFailed')} signInHref={boardSignInHref} />
						{:else if !auth.loggedIn}
							<p class="muted" data-testid="park-course-sign-in">
								{m('parks.signInForBoards')}
								<a href={boardSignInHref}>{m('parks.signIn')}</a>
							</p>
						{:else if probeFailed}
							<p class="muted board-error" role="alert" data-testid="park-board-error">
								{m('parks.boardFailed')}
								<button
									type="button"
									class="btn btn-outline btn-sm"
									onclick={handsFocus(() => course && probeBoard(course.segment.id), ['[data-testid="park-board-error"] button', '#park-board-title'])}
								>
									{m('parks.retry')}
								</button>
							</p>
						{:else if anyTimes === null}
							<p class="muted">{m('segments.loading')}</p>
						{:else if !anyTimes}
							<EmptyState
								icon="emoji_events"
								headingLevel={3}
								title={m('parks.firstTimeTitle')}
								data-testid="park-board-invite"
							/>
						{:else}
							<div class="board-head">
								<div class="segmented" role="group" aria-label={m('parks.boardKindLabel')}>
									<button
										type="button"
										class={{ active: boardKind === 'fastest' }}
										aria-pressed={boardKind === 'fastest'}
										onclick={() => (boardKind = 'fastest')}
										data-testid="park-board-fastest"
									>
										{m('parks.boardFastest')}
									</button>
									<button
										type="button"
										class={{ active: boardKind === 'completions' }}
										aria-pressed={boardKind === 'completions'}
										onclick={() => (boardKind = 'completions')}
										data-testid="park-board-completions"
									>
										{m('parks.boardCompletions')}
									</button>
								</div>
								<div class="segmented" role="group" aria-label={m('parks.boardSeasonLabel')}>
									<button
										type="button"
										class={{ active: period?.kind === 'month' }}
										aria-pressed={period?.kind === 'month'}
										onclick={() => {
											const next = thisMonth();
											if (next) setPeriod(next);
										}}
										data-testid="park-period-this-month"
									>
										{m('parks.periodThisMonth')}
									</button>
									<button
										type="button"
										class={{ active: period?.kind === 'year' }}
										aria-pressed={period?.kind === 'year'}
										onclick={() => setPeriod({ kind: 'year', season: park!.park_season })}
										data-testid="park-season-this-year"
									>
										{m('parks.seasonThisYear', { year: park.park_season })}
									</button>
									<button
										type="button"
										class={{ active: period?.kind === 'all' }}
										aria-pressed={period?.kind === 'all'}
										onclick={() => setPeriod({ kind: 'all' })}
										data-testid="park-season-all-time"
									>
										{m('parks.seasonAllTime')}
									</button>
								</div>
								<button
									type="button"
									class="btn btn-outline btn-sm h2h-open"
									onclick={() => (showHeadToHead = true)}
									data-testid="park-board-compare"
								>
									<span class="material-symbols" aria-hidden="true">group</span>
									{m('headToHead.compare')}
								</button>
							</div>

							{#if period?.kind === 'month'}
								<div class="month-nav" data-testid="park-period-month-nav">
									<button
										type="button"
										class="month-step"
										aria-label={m('parks.periodPrevMonth')}
										aria-disabled={!prevMonth}
										onclick={() => prevMonth && setPeriod(prevMonth)}
										data-testid="park-period-prev"
									>
										<span class="material-symbols" aria-hidden="true">chevron_left</span>
									</button>
									<span class="month-label" aria-live="polite" data-testid="park-period-month">
										{monthYearLabel(period.season, period.month, currentLocale())}
									</span>
									<button
										type="button"
										class="month-step"
										aria-label={m('parks.periodNextMonth')}
										aria-disabled={!nextMonth}
										onclick={() => nextMonth && setPeriod(nextMonth)}
										data-testid="park-period-next"
									>
										<span class="material-symbols" aria-hidden="true">chevron_right</span>
									</button>
								</div>
							{/if}

							{#if boardKind === 'fastest'}
								<div class="tier-filters" data-testid="park-board-filters">
									<label>
										{m('segments.gender')}
										<select bind:value={genderFilter}>
											<option value={null}>{m('segments.all')}</option>
											<option value="male">{m('segments.men')}</option>
											<option value="female">{m('segments.women')}</option>
										</select>
									</label>
									<label>
										{m('segments.ageBand')}
										<select bind:value={ageFilter}>
											<option value={null}>{m('segments.allAges')}</option>
											{#each SEGMENT_AGE_BANDS as band (band)}
												<option value={band}>{band}</option>
											{/each}
										</select>
									</label>
								</div>
							{/if}

							{#if boardFailed}
								<p class="muted board-error" role="alert" data-testid="park-board-error">
									{m('parks.boardFailed')}
									<button
										type="button"
										class="btn btn-outline btn-sm"
										onclick={handsFocus(() => course && refreshBoard(course.segment.id), ['[data-testid="park-board-error"] button', '#park-board-title'])}
									>
										{m('parks.retry')}
									</button>
								</p>
							{:else if boardKind === 'fastest'}
								<OldMatchNote segment={course.segment} />
								{#if fastest == null}
									<p class="muted">{m('segments.loading')}</p>
								{:else if fastest.length === 0 && (genderFilter || ageFilter)}
									<!-- The course has times; these filters leave none. Saying
									     "run it and yours is the first" here would be untrue. -->
									<p class="muted" data-testid="park-board-empty-filtered">
										{m('segments.noEffortsFiltered')}
										<button
											type="button"
											class="btn btn-outline btn-sm"
											onclick={handsFocus(() => {
												genderFilter = null;
												ageFilter = null;
											}, '#park-board-title')}
											data-testid="park-board-clear-filters"
										>
											{m('segments.clearFilters')}
										</button>
									</p>
								{:else if fastest.length === 0}
									<p class="muted" data-testid="park-board-empty">{m('parks.noEfforts')}</p>
								{:else}
									<ol data-testid="park-board">
										{#each fastest as entry (entry.effort.id)}
											<li class={{
												viewer: entry.effort.user_id === auth.user?.id,
											}}>
												<span class="rank">#{entry.rank}</span>
												<a href="/u/{entry.athlete.id}" class="athlete">
													<Avatar url={entry.athlete.avatar_url} name={entry.athlete.display_name} size="1.6rem" font="0.72rem" />
													<span class="athlete-name">{entry.athlete.display_name ?? m('segments.runnerFallback')}</span>
												</a>
												<span class="value-cell">
													<span class="value">{formatDuration(Math.round(entry.effort.time_seconds))}</span>
													{#if entry.verified}<VerifiedTimeBadge />{/if}
													<AdminEffortLink effortId={entry.effort.id} />
													{#if canFlagEntry(entry.effort.user_id, auth.user?.id)}
														<button
															type="button"
															class="flag-entry"
															onclick={() => (flagEntry = entry)}
															aria-label={m('boardFlag.action')}
															title={m('boardFlag.action')}
															data-testid="board-flag-open"
														>
															<span class="material-symbols" aria-hidden="true">flag</span>
														</button>
													{/if}
												</span>
											</li>
										{/each}
									</ol>
									{#if myPlace}
										<p class="my-place" data-testid="park-board-my-place">
											{m('parks.boardMyPlace', { rank: myPlace.rank, time: formatDuration(myPlace.seconds) })}
											{#if myPlace.verified}<VerifiedTimeBadge />{/if}
										</p>
									{/if}
								{/if}
							{:else if completions == null}
								<p class="muted">{m('segments.loading')}</p>
							{:else if completions.length === 0}
								<p class="muted" data-testid="park-board-empty">{m('parks.noEfforts')}</p>
							{:else}
								<ol data-testid="park-board">
									{#each completions as entry (entry.athlete.id)}
										<li class={{ viewer: entry.athlete.id === auth.user?.id }}>
											<span class="rank">#{entry.rank}</span>
											<a href="/u/{entry.athlete.id}" class="athlete">
												<Avatar url={entry.athlete.avatar_url} name={entry.athlete.display_name} size="1.6rem" font="0.72rem" />
												<span class="athlete-name">{entry.athlete.display_name ?? m('segments.runnerFallback')}</span>
											</a>
											<span class="value">{m('parks.completionDays', { n: entry.completions })}</span>
										</li>
									{/each}
								</ol>
							{/if}
						{/if}
					</section>
				{/snippet}
				{#if twoColumns}
					<div class="col-main">
						{@render mapBlock()}
						{@render elevationBlock()}
						{@render boardBlock()}
					</div>
					<div class="col-side">
						{@render summaryBlock()}
						{@render endsBlock()}
						{@render actionsBlock()}
						{@render groupRunsBlock()}
						{@render noticesBlock()}
						{@render guideBlock()}
					</div>
				{:else}
					{@render mapBlock()}
					{@render summaryBlock()}
					{@render boardCard()}
					{@render endsBlock()}
					{@render actionsBlock()}
					{@render groupRunsBlock()}
					{@render noticesBlock()}
					{@render elevationBlock()}
					{@render guideBlock()}
					{@render boardBlock()}
				{/if}
			</div>
			<ParkCourseReportDialog
				open={showReport}
				courseId={course.id}
				courseName={course.segment.name}
				onclose={() => (showReport = false)}
			/>
			{#if flagEntry}
				<BoardFlagDialog
					open={flagEntry != null}
					effortId={flagEntry.effort.id}
					runnerName={flagEntry.athlete.display_name ?? m('segments.runnerFallback')}
					timeLabel={formatDuration(Math.round(flagEntry.effort.time_seconds))}
					onclose={() => (flagEntry = null)}
				/>
			{/if}
			<HeadToHeadDialog
				open={showHeadToHead}
				onclose={() => (showHeadToHead = false)}
				kind="global_segment"
				targetId={course.segment.id}
			/>
		{/snippet}
		{@render detail(park, course)}
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}
	.back-link {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		margin-bottom: var(--space-md);
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		text-decoration: none;
	}
	.loading {
		min-height: 40vh;
	}
	.detail-header {
		margin-bottom: var(--space-lg);
	}
	.title-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
	}
	.page-menu {
		margin-inline-start: auto;
	}
	.title-row h1 {
		min-width: 0;
		margin: 0;
		overflow-wrap: anywhere;
	}
	.meta {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
		margin: var(--space-xs) 0 0;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}
	.meta .material-symbols {
		font-size: 1rem;
	}
	.closed-banner {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		max-width: var(--page-measure);
		margin: var(--space-md) 0 0;
		padding: var(--space-sm) var(--space-md);
		border-radius: var(--radius-md);
		background: var(--color-warning-light);
		color: var(--color-warning-text);
	}
	/* One column on a phone, in the order a runner needs it: what the course
	   is, the card that jumps to the board, the map with the sentence about
	   its boxes, getting there, the actions, the notices, the profile, the
	   guide, then the board. From 72rem two independent columns, so neither
	   one's length opens a gap in the other: the map with the board right
	   under it, and beside them the summary, getting there, the actions and
	   the guide (its full list folded away). The markup arranges the blocks
	   for each, so nothing here reorders them. */
	.course-layout {
		display: grid;
		grid-template-columns: minmax(0, 1fr);
		gap: var(--space-lg);
		align-items: start;
	}
	.board-card {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		color: var(--color-text);
		text-decoration: none;
	}
	.board-card:hover {
		border-color: var(--color-primary);
	}
	.board-card-text {
		display: flex;
		flex: 1;
		flex-direction: column;
		min-width: 0;
		font-variant-numeric: tabular-nums;
	}
	.board-card-title {
		font-weight: 600;
	}
	.board {
		scroll-margin-top: var(--space-lg);
	}
	.course-layout.two-columns {
		grid-template-columns: minmax(0, 3fr) minmax(18rem, 2fr);
		column-gap: var(--space-xl);
	}
	.col-main,
	.col-side {
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
		min-width: 0;
	}
	.two-columns .map-wrap {
		height: 26rem;
	}
	.locate-note {
		margin: var(--space-sm) 0 0;
		color: var(--color-text-secondary);
	}
	.box-instruction {
		margin: var(--space-sm) 0 0;
		font-size: 1.05rem;
		font-weight: 600;
	}
	/* The facts wrap and the last row's cells stretch to fill it, so no count
	   of facts leaves an empty slot. Each cell draws its own dividers (into the
	   1px gap after it, clipped at the box's edge), so the box behind them is
	   the surface, never a filled block. */
	.key-stats {
		display: flex;
		flex-wrap: wrap;
		gap: 1px;
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		overflow: hidden;
	}
	.key-stat {
		flex: 1 1 8rem;
		box-shadow:
			1px 0 0 0 var(--color-border),
			0 1px 0 0 var(--color-border);
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
		padding: var(--space-sm) var(--space-md);
		background: var(--color-surface);
	}
	.key-stat-value {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs);
		font-size: 1.05rem;
		font-weight: 600;
		font-variant-numeric: tabular-nums;
	}
	.key-stat-label {
		font-size: var(--font-size-section-label);
		text-transform: uppercase;
		letter-spacing: 0.04em;
		color: var(--color-text-tertiary);
	}
	.chip {
		padding: 0.05rem 0.5rem;
		border-radius: var(--radius-pill);
		background: var(--chip-bg);
		color: var(--chip-fg);
		font-size: 0.75rem;
		font-weight: 600;
	}
	.status-line,
	.description {
		margin: var(--space-md) 0 0;
		max-width: var(--page-measure);
		color: var(--color-text-secondary);
		line-height: 1.5;
	}
	.course-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.action {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
	}
	.map-wrap {
		height: 20rem;
		border-radius: var(--radius-md);
		overflow: hidden;
	}
	.attribution {
		margin: var(--space-sm) 0 0;
		font-size: 0.75rem;
		color: var(--color-text-tertiary);
	}
	.board-head {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-bottom: var(--space-sm);
	}
	.segmented {
		display: inline-flex;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-sm);
		overflow: hidden;
	}
	.segmented button {
		padding: 0.35rem 0.7rem;
		border: none;
		background: var(--color-surface);
		color: var(--color-text-secondary);
		cursor: pointer;
		font-size: 0.85rem;
	}
	/* The group clips its corners, which clipped the browser's outside focus
	   ring on every edge but the seams (WCAG 2.4.7): draw it inside. */
	.segmented button:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: -2px;
	}
	.segmented button.active {
		background: var(--color-primary-light);
		color: var(--color-text);
		font-weight: 600;
	}
	.month-nav {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		margin-bottom: var(--space-sm);
	}
	.month-step {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		min-width: 2.75rem;
		min-height: 2.75rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-sm);
		background: var(--color-surface);
		color: var(--color-text);
		cursor: pointer;
	}
	/* aria-disabled, not disabled: stepping into the current month disables
	   the very button that was pressed, and a disabled button drops its focus
	   to the page body (WCAG 2.4.3). The click handlers already ignore it. */
	.month-step[aria-disabled='true'] {
		color: var(--color-text-tertiary);
		cursor: default;
	}
	.month-step:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	.month-label {
		min-width: 0;
		font-weight: 600;
		font-variant-numeric: tabular-nums;
	}
	.h2h-open {
		display: inline-flex;
		align-items: center;
		gap: 0.4rem;
	}
	.tier-filters {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-md);
		margin-bottom: var(--space-md);
	}
	.tier-filters label {
		display: flex;
		flex-direction: column;
		gap: 0.2rem;
		font-size: var(--font-size-section-label);
		text-transform: uppercase;
		letter-spacing: 0.04em;
		color: var(--color-text-tertiary);
	}
	.tier-filters select {
		padding: 0.3rem 0.5rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-sm);
		background: var(--color-surface);
		color: var(--color-text);
	}
	.muted {
		margin: 0;
		color: var(--color-text-tertiary);
		font-size: 0.85rem;
	}
	.board-error {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
	}
	ol {
		list-style: none;
		margin: 0;
		padding: 0;
	}
	ol li {
		display: grid;
		grid-template-columns: 2.2rem minmax(0, 1fr) auto;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-xs);
		border-bottom: 1px solid var(--color-border);
	}
	ol li.viewer {
		background: var(--color-primary-light);
		border-radius: var(--radius-sm);
	}
	.rank {
		text-align: center;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
		font-variant-numeric: tabular-nums;
	}
	.athlete {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		min-width: 0;
		color: var(--color-text);
		text-decoration: none;
	}
	.athlete-name {
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.my-place {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		margin: var(--space-sm) 0 0;
		padding: var(--space-sm);
		background: var(--color-primary-light);
		border-radius: var(--radius-sm);
		font-weight: 600;
		font-variant-numeric: tabular-nums;
	}
	.value-cell {
		display: inline-flex;
		align-items: center;
		gap: var(--space-xs);
	}
	.value {
		font-weight: 600;
		font-variant-numeric: tabular-nums;
	}
	.flag-entry {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		min-width: 2.75rem;
		min-height: 2.75rem;
		border: none;
		border-radius: 999px;
		background: transparent;
		color: var(--color-text-secondary);
		cursor: pointer;
		flex-shrink: 0;
	}
	.flag-entry:hover,
	.flag-entry:focus-visible {
		background: var(--color-bg-tertiary);
		color: var(--color-text);
	}
	.flag-entry .material-symbols {
		font-family: 'Material Symbols Outlined', system-ui;
		font-size: 1.1rem;
	}
</style>
