<script lang="ts">
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import ListCard from '#lib/components/ListCard.svelte';
	import SignInUnread from '#lib/components/SignInUnread.svelte';
	import { onDestroy, tick, untrack } from 'svelte';
	import { MediaQuery } from 'svelte/reactivity';
	import { goto } from '$app/navigation';
	import { page } from '$app/state';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { isSignInUnread } from '#lib/core/supabase_error.ts';
	import { formatDistance, formatElevation } from '#lib/format/units.svelte.ts';
	import { formatDuration } from '#lib/format/time.ts';
	import {
		fetchPark,
		fetchParkCourseMonthRunners,
		fetchParkCourseRecords,
		fetchParkCourses,
		type Park,
		type ParkCourse,
		type ParkCourseRecord,
	} from '#lib/core/data.ts';
	import { courseEnds, courseOffersWayfinding, regionCodeFromSlug, regionName } from '#lib/parks/park_courses.ts';
	import { courseSwatchEdge, parkCourseLineColour } from '#lib/parks/park_course_colours.ts';
	import { routeSurfaceLabel } from '#lib/i18n/enum_labels.svelte.ts';
	import { PUBLIC_MAPTILER_KEY as PUBLIC_MAPTILER_KEY_ENV } from '$app/env/public';
	import { basemapIsDarkFromEnv } from '#lib/routes/map-style.svelte.ts';
	import { courseSearch, selectedCourseSlug, startSentence } from '#lib/parks/course_preview.ts';
	import { hasAcceptedConsent } from '#lib/settings/consent.svelte.ts';
	import { parseRouteGuide } from '#lib/parks/route_guide.ts';
	import { mapsStartUrl } from '#lib/routes/course_drive.ts';
	import { courseDirections, parseWalkIn, WALK_DIRECTIONS_LABEL } from '#lib/parks/walk_in.ts';
	import { backUntil } from '#lib/util/step_back.ts';
	import { referrerBack } from '#lib/util/referrer_back.svelte.ts';
	import { BACK_PLACE_KEY } from '#lib/util/back_target.ts';
	import {
		DIFFICULTY_LABEL,
		SHAPE_LABEL,
		STATUS_LABEL,
		labelKey,
		parkTypeKey,
	} from '#lib/parks/park_labels.ts';
	import {
		courseDisplayNames,
		courseLapsChip,
		courseShapeShown,
		sortParkCourses,
	} from '#lib/parks/park_course_distance.ts';
	import { fmtCourseDistance } from '#lib/parks/course_distance_format.ts';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import ClosureSourceLink from '#lib/components/ClosureSourceLink.svelte';
	import { readClosureNote } from '#lib/parks/closure_note.ts';
	import ParkCoursesMap from '#lib/components/parks/ParkCoursesMap.svelte';
	import ParkMapLegend, { type ParkMapLegendItem } from '#lib/components/parks/ParkMapLegend.svelte';
	import type { TrackPoint } from '#lib/types.ts';
	import ParkPartOf from '#lib/components/parks/ParkPartOf.svelte';
	import ParkCourseGroupRuns from '#lib/components/parks/ParkCourseGroupRuns.svelte';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import type { ActionMenuItem } from '#lib/util/action_menu.ts';

	// Map first (decisions § 2612) and to the map-page rules (issue #1631,
	// decisions § 2989): the park's name in one heading row with the page's
	// one action (the park's website), a large map with every course in its
	// own colour and only the round control stack over it, then the region and
	// type over roomy course cards whose strip repeats that colour. A card or
	// a line previews its course: the line is drawn over the others faded, its
	// start says "Start here", and a card floats at the bottom whose name
	// opens the course's page and whose one button is Directions to the start;
	// a second click on the picked card opens its course page too. The
	// description and the notices fold into "About this park" at the end.

	let { data } = $props();

	// With no in-app history a park sits under Races & courses, the place the
	// sidebar names; the parks index is one step further from the nav.
	const back = referrerBack({ href: '/races?show=courses', place: 'races' });

	let park = $state<Park | null>(null);
	let courses = $state<ParkCourse[]>([]);
	let loading = $state(true);
	let loadFailed = $state(false);
	// The season's records are an auxiliary read on their own: when it fails
	// the courses still list, without records. Signed out, there is none.
	let records = $state<Map<string, ParkCourseRecord>>(new Map());
	let recordsLoaded = $state(false);
	let recordsFailed = $state(false);
	// A read of the runner's own view failed on a sign-in that could not be
	// refreshed. The page loads again when that sign-in comes back.
	let recordsUnread = $state(false);
	let monthRunnersUnread = $state(false);
	const unreadParts = $derived(
		[
			auth.signInUnread || recordsUnread ? m('races.anyTimeFastestFailed') : null,
			auth.signInUnread || monthRunnersUnread ? m('parks.monthRunnersFailed') : null,
		].filter((part) => part !== null),
	);
	// How many ran each course this month where the park is, an auxiliary
	// read of its own like the records. A course nobody ran this month has
	// no entry and no line.
	let monthRunners = $state<Map<string, number>>(new Map());
	let monthRunnersFailed = $state(false);
	let highlightId = $state<string | null>(null);

	const sorted = $derived(
		sortParkCourses(courses, (c) => ({
			distanceM: Number(c.segment.distance_m),
			name: c.segment.name,
			slug: c.slug,
			status: c.status,
		})),
	);

	function pointsOf(course: ParkCourse): TrackPoint[] {
		return course.segment.waypoints.map((w) => ({ lat: Number(w.lat), lng: Number(w.lng), ele: w.ele }));
	}

	const prefersDark = typeof window !== 'undefined' && window.matchMedia('(prefers-color-scheme: dark)').matches;
	const darkBasemap = basemapIsDarkFromEnv(PUBLIC_MAPTILER_KEY_ENV ?? '', prefersDark);
	const colourOf = $derived(new Map(sorted.map((c, i) => [c.id, parkCourseLineColour(i, darkBasemap)])));
	const mapCourses = $derived(
		sorted.map((c) => ({ id: c.id, points: pointsOf(c), colour: colourOf.get(c.id) ?? parkCourseLineColour(0, darkBasemap) })),
	);
	// A stored `road` surface is a paved course (decisions § 2582).
	const surfaceLabel = (surface: string) => (surface === 'road' ? m('parks.surfacePaved') : routeSurfaceLabel(surface));
	/** The facts after a card's distance: its climb and its surface. */
	function statsAfterDistance(c: ParkCourse): string[] {
		const gain = Number(c.segment.elevation_m);
		return [
			Number.isFinite(gain) && gain > 0 ? m('parks.courseClimb', { elevation: formatElevation(gain) }) : null,
			c.segment.surface ? surfaceLabel(c.segment.surface) : null,
		].filter((x): x is string => !!x);
	}
	function recordLine(courseId: string): string | null {
		const record = records.get(courseId);
		if (!record || !auth.loggedIn || recordsFailed) return null;
		return record.displayName
			? m('races.anyTimeFastestBy', { year: record.season, time: formatDuration(record.timeSeconds), name: record.displayName })
			: m('races.anyTimeFastest', { year: record.season, time: formatDuration(record.timeSeconds) });
	}
	// Each card's name, without the distance and laps it states where the
	// shorter name stays unique in the park.
	const names = $derived.by(() => {
		const shown = courseDisplayNames(
			sorted.map((c) => c.segment.name),
			park?.name ?? '',
		);
		return new Map(sorted.map((c, i) => [c.id, shown[i]]));
	});
	const hasLines = $derived(mapCourses.some((c) => c.points.length >= 2));
	// One quiet line for the park rather than "no time yet" on every card.
	const noTimesYet = $derived(
		auth.loggedIn && recordsLoaded && !recordsFailed && courses.length > 0 && !courses.some((c) => records.has(c.id)),
	);

	// The previewed course lives in `?course=`, written shallow so the list,
	// its scroll and the back target stay put; back from the course page,
	// a reload or a shared link brings the preview back.
	const shownUrl = () => page.shallow?.url ?? page.url;
	const selectedSlug = $derived(selectedCourseSlug(shownUrl().search, courses.map((c) => c.slug)));
	const selected = $derived(sorted.find((c) => c.slug === selectedSlug) ?? null);
	const selectedClosure = $derived(readClosureNote(selected?.status_note));
	const selectedEnds = $derived.by(() => {
		if (!selected) return null;
		// This map draws pins at the ends of the line, never the boxes, so the
		// line alone says whether they are one pin.
		return courseEnds({ line: pointsOf(selected) });
	});
	const selectedStart = $derived(
		selected
			? startSentence(parseRouteGuide(selected.route_guide), {
					message: (key, params) => m(`parks.guide.${key}`, params),
					distance: formatDistance,
					short: formatElevation,
				})
			: null,
	);
	const legendItems = $derived.by<ParkMapLegendItem[]>(() => {
		if (!selected) return [{ kind: 'trailhead', label: m('parks.legendStart') }];
		if (selectedEnds && !selectedEnds.finish) return [{ kind: 'startFinish', label: m('parks.legendStartFinish') }];
		return [
			{ kind: 'start', label: m('parks.legendStart') },
			{ kind: 'finish', label: m('parks.legendFinish') },
		];
	});

	let previewHeading = $state<HTMLElement | null>(null);
	// The floating preview's height, kept clear at the foot of the page so it
	// never covers the last card or About this park.
	let previewHeight = $state(0);
	// The same height as the document's scroll padding, so Tab never scrolls a
	// course card to rest under the floating preview (WCAG 2.4.11). It sits on
	// the root because that is the box that scrolls; the rule that reads it
	// applies only below 64rem, where the preview floats.
	$effect(() => {
		if (!selected) return;
		const root = document.documentElement;
		root.style.setProperty('--park-preview-space', `${previewHeight}px`);
		return () => root.style.removeProperty('--park-preview-space');
	});
	let mapFrame = $state<HTMLElement | null>(null);
	// Whether the map is drawn; its key shows only under a drawn map.
	let mapShown = $state(hasAcceptedConsent());

	// Why Show my location could not answer. It reads above the map, not
	// under it: below 64rem a picked course's card floats over everything
	// under the map (decisions § 2934), and a note there would not be seen.
	let locateNote = $state<string | null>(null);
	let locateNoteEl = $state<HTMLElement | null>(null);
	$effect(() => {
		locateNoteEl?.scrollIntoView({ block: 'nearest' });
	});
	// A pick brings the map above the card (`revealMap`), measured without
	// the note, so the note goes when the picked course changes.
	$effect(() => {
		void selectedSlug;
		untrack(() => {
			locateNote = null;
		});
	});

	// The page's one action: the park's own site (issue #1631 rule 5).
	const pageActions = $derived<ActionMenuItem[]>(
		park?.website_url
			? [
					{
						id: 'website',
						label: m('parks.website'),
						description: m('parks.websiteHint'),
						icon: 'open_in_new',
						href: park.website_url,
						external: true,
						testid: 'park-website',
					},
				]
			: [],
	);

	function courseHref(slug: string): string {
		return `/parks/${data.region}/${data.park}/${slug}`;
	}

	function focusCard(slug: string) {
		document.querySelector<HTMLElement>(`[data-course-slug="${CSS.escape(slug)}"] .lc-tap`)?.focus();
	}

	// Opening a preview from none adds one history entry, so the browser's or
	// the phone's back closes it; picking another course replaces that entry.
	// `stacked` tells the back link to step over it.
	async function select(slug: string) {
		const opening = !selectedSlug;
		const url = shownUrl();
		await goto(`${url.pathname}${courseSearch(url.search, slug)}`, {
			shallow: true,
			replace: !opening,
			persistState: true,
			state: { ...page.state, stacked: opening ? 1 : (page.state.stacked ?? 0) },
		});
		await tick();
		previewHeading?.focus({ preventScroll: true });
	}

	// On a phone the card floats over the foot of the screen, so a picked
	// course's map is brought into the space above it. The page's foot is
	// cleared first: a short park has nowhere to scroll to without it.
	const floats = new MediaQuery('(max-width: 63.99rem)');
	const turned = new MediaQuery('(max-width: 63.99rem) and (min-width: 480px) and (min-width: 17.01rem) and (max-height: 448px)');
	async function revealMap() {
		const card = previewHeading?.closest<HTMLElement>('.preview');
		if (!mapFrame || !card || !floats.current) return;
		previewHeight = card.offsetHeight;
		await tick();
		// Turned, the rail can take a new width, and the page slides beside it.
		await Promise.allSettled(mapFrame.closest('main')?.getAnimations().map((a) => a.finished) ?? []);
		if (!mapFrame || !card.isConnected) return;
		const box = mapFrame.getBoundingClientRect();
		const over = card.getBoundingClientRect();
		// On a phone on its side the card stands beside the map, not over the foot.
		const foot = over.left >= box.right || over.right <= box.left ? window.innerHeight : over.top;
		if (box.top >= 0 && box.bottom <= foot + 1) return;
		glideTo(mapFrame);
	}

	// A smooth scroll keeps the place it set out for, so the heading taking
	// another line on the way leaves the map short of it, its foot under the
	// card. It is aimed again until it lands or the reader takes over.
	const TAKES_OVER = ['pointerdown', 'touchstart', 'wheel', 'keydown'] as const;
	const GLIDE_MS = 1000;
	let stopGlide = () => {};
	function glideTo(frame: HTMLElement) {
		stopGlide();
		const reduce = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
		const place = () => frame.getBoundingClientRect().top + window.scrollY;
		let aimed = place();
		const go = () => frame.scrollIntoView({ block: 'start', behavior: reduce ? 'auto' : 'smooth' });
		go();
		const page = frame.closest('main');
		if (!page || typeof ResizeObserver === 'undefined') return;
		const follow = () => {
			if (Math.abs(place() - aimed) < 1) return false;
			aimed = place();
			go();
			return true;
		};
		const moved = new ResizeObserver(follow);
		const landed = () => void (follow() || stopGlide());
		const timer = setTimeout(() => stopGlide(), GLIDE_MS);
		stopGlide = () => {
			moved.disconnect();
			clearTimeout(timer);
			document.removeEventListener('scrollend', landed);
			for (const type of TAKES_OVER) window.removeEventListener(type, stopGlide);
			stopGlide = () => {};
		};
		for (const type of TAKES_OVER) window.addEventListener(type, stopGlide, { passive: true });
		document.addEventListener('scrollend', landed);
		moved.observe(page);
	}
	onDestroy(() => stopGlide());

	$effect(() => {
		void mapShown;
		// Again when the card changes place (the phone was turned), never on a
		// plain resize: an address bar folding away must not scroll the page.
		void floats.current;
		void turned.current;
		if (selected?.slug && mapFrame) void tick().then(revealMap);
	});

	function selectById(id: string) {
		const c = sorted.find((x) => x.id === id);
		if (c) void select(c.slug);
	}

	async function closePreview() {
		const from = selectedSlug;
		if (!from) return;
		if (page.state.stacked) {
			await backUntil(() => !new URLSearchParams(location.search).has('course'));
		} else {
			const url = shownUrl();
			await goto(`${url.pathname}${courseSearch(url.search, null)}`, {
				shallow: true,
				replace: true,
				persistState: true,
				state: page.state,
			});
		}
		await tick();
		focusCard(from);
	}

	function onKeydown(e: KeyboardEvent) {
		if (e.key === 'Escape' && selected && !e.defaultPrevented) {
			e.preventDefault();
			void closePreview();
		}
	}

	// Each load counts itself, and only the latest one's answer is shown: the
	// park before an in-place navigation can answer after the park after it.
	let loadSeq = 0;

	async function loadRecords() {
		recordsFailed = recordsUnread = false;
		if (!auth.loggedIn) return;
		try {
			records = await fetchParkCourseRecords();
			recordsLoaded = true;
		} catch (e) {
			console.error('park course records read failed', e);
			recordsFailed = true;
			recordsUnread = isSignInUnread(e);
		}
	}

	async function loadMonthRunners(parkId: string, seq = loadSeq) {
		monthRunnersFailed = monthRunnersUnread = false;
		if (!auth.loggedIn) return;
		try {
			const runners = await fetchParkCourseMonthRunners(parkId);
			if (seq === loadSeq) monthRunners = runners;
		} catch (e) {
			if (seq !== loadSeq) return;
			console.error('park course month runners read failed', e);
			monthRunnersFailed = true;
			monthRunnersUnread = isSignInUnread(e);
		}
	}

	async function load() {
		const seq = ++loadSeq;
		const { region, park: parkSlug } = data;
		loading = true;
		loadFailed = false;
		let nextPark: Park | null = null;
		let nextCourses: ParkCourse[] = [];
		try {
			const regionCode = regionCodeFromSlug(region);
			nextPark = regionCode ? await fetchPark(regionCode, parkSlug) : null;
			nextCourses = nextPark ? await fetchParkCourses(nextPark.id) : [];
		} catch (e) {
			if (seq !== loadSeq) return;
			console.error('park load failed', e);
			loadFailed = true;
		} finally {
			if (seq === loadSeq) loading = false;
		}
		if (seq !== loadSeq || loadFailed) return;
		park = nextPark;
		courses = nextCourses;
		monthRunners = new Map();
		if (park && courses.length > 0) {
			void loadRecords();
			void loadMonthRunners(park.id, seq);
		}
	}

	// Keyed on the address, not run once on mount: a link from one park to
	// another reuses this component.
	$effect(() => {
		void [data.region, data.park];
		void auth.ready().then(load);
	});
</script>

<svelte:head><title>{park?.name ?? m('parks.title')}</title></svelte:head>
<svelte:window onkeydown={onKeydown} />

<div class="page" style:--preview-space="{selected ? previewHeight : 0}px">
	<a href={back.href} onclick={back.handle} class="back-link" data-testid="park-back">
		<span class="material-symbols" aria-hidden="true">arrow_back</span>
		{m(BACK_PLACE_KEY[back.place])}
	</a>

	{#if loading}
		<p class="loading">&nbsp;</p>
	{:else if loadFailed}
		<EmptyState icon="error" tone="danger" title={m('parks.loadFailed')} role="alert" data-testid="park-load-error">
			{#snippet actions()}
				<button
					type="button"
					class="btn btn-outline"
					onclick={handsFocus(load, ['[data-testid="park-load-error"] button', '#main-content h1', '#main-content .empty-state-title'])}
				>{m('parks.retry')}</button>
			{/snippet}
		</EmptyState>
	{:else if !park}
		<EmptyState
			icon="park"
			title={m('parks.parkNotFoundTitle')}
			text={m('parks.parkNotFoundBody')}
			data-testid="park-not-found"
		/>
	{:else}
		{const agencyKey = $derived(parkTypeKey(park.kind, park.agency))}
		<!-- One heading row: the name and the page's action; the region and
		     type open the list (issue #1631 rule 2). -->
		<header class="detail-header">
			<h1>{park.name}</h1>
			{#if pageActions.length > 0}
				<ActionMenu items={pageActions} label={m('parks.pageActions')} testid="park-actions" />
			{/if}
		</header>
		{#snippet parkMeta(shown: Park, agency: ReturnType<typeof parkTypeKey>)}
			<ul class="meta" data-testid="park-meta">
				<li>
					<span class="material-symbols" aria-hidden="true">place</span>
					{regionName(shown.region_code)}
				</li>
				{#if agency}<li>{m(agency)}</li>{/if}
			</ul>
			<ParkPartOf parkId={shown.id} />
		{/snippet}

		{#if courses.length === 0}
			<div class="park-meta-block">{@render parkMeta(park, agencyKey)}</div>
			<EmptyState icon="route" title={m('parks.noCourses')} data-testid="park-no-courses" />
		{:else}
			<div class={['park-layout', { 'with-map': hasLines }]}>
				<div class={['side', { picked: selected && hasLines }]}>
					{#if hasLines}
						<section class="overview" aria-label={m('parks.overviewMapLabel', { park: park.name })}>
							<div class="live-region" role="status">
								{#if locateNote}
									<p class="locate-note" data-testid="park-locate-note" bind:this={locateNoteEl}>{locateNote}</p>
								{/if}
							</div>
							<div class={['map-frame', { drawn: mapShown }]} bind:this={mapFrame}>
								<ParkCoursesMap
									courses={mapCourses}
									{highlightId}
									selectedId={selected?.id ?? null}
									{selectedEnds}
									onselect={selectById}
									label={m('parks.overviewMapLabel', { park: park.name })}
									twoFingerHint={m('parks.mapTwoFingers')}
									bind:consented={mapShown}
									bind:locateNote
									testid="park-overview-map"
								/>
							</div>
							{#if mapShown}
								<ParkMapLegend testid="park-map-legend" items={legendItems} />
							{/if}
						</section>
					{/if}
					{#if selected}
						{const shapeKey = $derived(labelKey(SHAPE_LABEL, selected.course_shape))}
						{const laps = $derived(courseLapsChip(selected.laps))}
						{const gain = $derived(Number(selected.segment.elevation_m))}
						{const name = $derived(names.get(selected.id) ?? selected.segment.name)}
						{const difficultyKey = $derived(labelKey(DIFFICULTY_LABEL, selected.difficulty))}
						{const statusKey = $derived(selected.status === 'open' ? null : labelKey(STATUS_LABEL, selected.status))}
						{const closed = $derived(selected.status === 'closed')}
						{const record = $derived(recordLine(selected.id))}
						{const directions =
							$derived(courseOffersWayfinding(selected.status) && selectedEnds
								? courseDirections(selectedEnds.start, parseWalkIn(selected.walk_in))
								: null)}
						<section
							class="preview card-elevated"
							aria-labelledby="park-preview-title"
							data-testid="park-course-preview"
							bind:offsetHeight={previewHeight}
						>
							<div class="preview-body">
								<div class="preview-head">
									<span class="preview-strip" style:background={colourOf.get(selected.id)} style:box-shadow={courseSwatchEdge(darkBasemap)} aria-hidden="true"></span>
									<!-- The name opens the course: no third button for it (issue #1631 rule 4). -->
									<a
										class="preview-title-link"
										href={courseHref(selected.slug)}
										title={m('parks.courseDetails')}
										data-testid="park-course-preview-open"
									>
										<h2 id="park-preview-title" class="preview-title" tabindex="-1" bind:this={previewHeading}>{name}</h2>
										<span class="material-symbols" aria-hidden="true">chevron_right</span>
									</a>
									{#if statusKey}
										<span class={['status-pill', { closed }]} data-testid="park-course-preview-status">{m(statusKey)}</span>
									{/if}
									<button
										type="button"
										class="preview-close"
										aria-label={m('parks.previewClose')}
										onclick={() => void closePreview()}
										data-testid="park-course-preview-close"
									>
										<span class="material-symbols" aria-hidden="true">close</span>
									</button>
								</div>
								{#if closed}
									<p class="preview-closed" data-testid="park-course-preview-closed">
										{selectedClosure.text || m('parks.closedBanner')}
										{#if selectedClosure.source}<ClosureSourceLink source={selectedClosure.source} />{/if}
									</p>
								{/if}
								<dl class="preview-facts">
									<div>
										<dt>{m('parks.statDistance')}</dt>
										<dd data-testid="park-course-preview-distance">{fmtCourseDistance(selected.segment.distance_m)}</dd>
									</div>
									{#if Number.isFinite(gain) && gain > 0}
										<div>
											<dt>{m('parks.statElevation')}</dt>
											<dd>{formatElevation(gain)}</dd>
										</div>
									{/if}
									{#if laps}
										<div>
											<dt>{m('parks.statLaps')}</dt>
											<dd data-testid="park-course-preview-laps">
												{m('parks.lapsOf', { n: laps, distance: fmtCourseDistance(Number(selected.segment.distance_m) / laps) })}
											</dd>
										</div>
									{/if}
									{#if shapeKey}
										<div>
											<dt>{m('parks.statShape')}</dt>
											<dd data-testid="park-course-preview-shape">{m(shapeKey)}</dd>
										</div>
									{/if}
									{#if difficultyKey}
										<div>
											<dt>{m('parks.statDifficulty')}</dt>
											<dd>{m(difficultyKey)}</dd>
										</div>
									{/if}
								</dl>
								{#if record}
									<p class="preview-record" data-testid="park-course-preview-record">
										<span class="material-symbols" aria-hidden="true">emoji_events</span>
										{record}
									</p>
								{/if}
								{#if selectedStart && !closed}
									<p class="preview-start">
										<span class="material-symbols" aria-hidden="true">place</span>
										<span lang={selectedStart.lang ?? undefined} data-testid="park-course-preview-start">{selectedStart.text}</span>
									</p>
								{/if}
							</div>
							<div class="preview-actions">
								{#if directions}
									<a
										class="btn btn-primary preview-action"
										href={mapsStartUrl('google', directions.to)}
										target="_blank"
										rel="noopener noreferrer"
										data-testid="park-course-preview-directions"
									>
										<span>
											<span class="material-symbols" aria-hidden="true">directions</span>
											{m(directions.end === 'start' ? 'parks.endsDirectionsStart' : WALK_DIRECTIONS_LABEL[directions.end])}
										</span>
									</a>
								{/if}
							</div>
						</section>
					{/if}
				</div>

				<section class="courses" aria-labelledby="park-courses-title">
					<div class="park-meta-block">{@render parkMeta(park, agencyKey)}</div>
					<div class="courses-head">
						<SectionHeader title label={m('parks.coursesTitle')} id="park-courses-title">
							{#snippet badge()}
								<span class="count">{m('parks.courseCount', { n: courses.length })}</span>
							{/snippet}
						</SectionHeader>
						<p class="list-note" id="park-preview-hint">{m('parks.previewHint')}</p>
					</div>
					<ul class="course-list" data-testid="park-courses">
						{#each sorted as course (course.id)}
							{const shapeKey = $derived(courseShapeShown(course.course_shape) ? labelKey(SHAPE_LABEL, course.course_shape) : null)}
							{const statusKey = $derived(labelKey(STATUS_LABEL, course.status))}
							{const difficultyKey = $derived(labelKey(DIFFICULTY_LABEL, course.difficulty))}
							{const laps = $derived(courseLapsChip(course.laps))}
							{const record = $derived(recordLine(course.id))}
							{const ranThisMonth = $derived(monthRunners.get(course.id) ?? 0)}
							{const name = $derived(names.get(course.id) ?? course.segment.name)}
							<li
								data-course-slug={course.slug}
								onmouseenter={() => (highlightId = course.id)}
								onmouseleave={() => (highlightId = null)}
								onfocusin={() => (highlightId = course.id)}
								onfocusout={() => (highlightId = null)}
							>
								<ListCard
									onclick={() => void (selected?.id === course.id ? goto(courseHref(course.slug)) : select(course.slug))}
									selected={selected?.id === course.id}
									title={name}
									class="course-card{course.status === 'closed' ? ' closed' : ''}"
									testid="park-course-card"
								>
									{#snippet leading()}
										<span class="strip" style:background={colourOf.get(course.id)} style:box-shadow={courseSwatchEdge(darkBasemap)} aria-hidden="true"></span>
									{/snippet}
									{#snippet meta()}
										<span class="stats" data-testid="park-course-stats">
											<span class="distance" data-testid="park-course-distance">{fmtCourseDistance(course.segment.distance_m)}</span
											>{#each statsAfterDistance(course) as fact (fact)}&nbsp;·&nbsp;{fact}{/each}
										</span>
										{#if laps || shapeKey || difficultyKey || course.status !== 'open'}
											<span class="facts">
												{#if laps}<span class="chip" data-testid="park-course-laps">{m('parks.lapsChip', { n: laps })}</span>{/if}
												{#if shapeKey}<span class="chip">{m(shapeKey)}</span>{/if}
												{#if difficultyKey}<span class="chip">{m(difficultyKey)}</span>{/if}
												{#if course.status !== 'open' && statusKey}
													<span class={[
														'status-pill',
														{ closed: course.status === 'closed' },
													]}>{m(statusKey)}</span>
												{/if}
											</span>
										{/if}
										{#if record}
											<span class="course-record" data-testid="park-course-record">
												<span class="material-symbols" aria-hidden="true">emoji_events</span>
												{record}
											</span>
										{/if}
										{#if ranThisMonth > 0}
											<span class="course-record" data-testid="park-course-month-runners">
												<span class="material-symbols month-icon" aria-hidden="true">calendar_month</span>
												{m('parks.monthRunners', { n: ranThisMonth })}
											</span>
										{/if}
									{/snippet}
								</ListCard>
							</li>
						{/each}
					</ul>
					<!-- Below the cards, so a line that arrives late never moves a card
					     under a finger about to tap it. -->
					{#if noTimesYet}
						<p class="list-note">
							<span class="material-symbols" aria-hidden="true">emoji_events</span>
							<span data-testid="park-no-times-yet">{m('parks.noTimesYet')}</span>
						</p>
					{/if}
					{#if unreadParts.length > 0}
						<SignInUnread missing={unreadParts.join(' ')} />
					{/if}
					<div class="live-region" role="status">
						{#if recordsFailed && !recordsUnread}
							<p class="records-failed" data-testid="park-records-failed">
								{m('races.anyTimeFastestFailed')}
								<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(loadRecords, ['[data-testid="park-records-retry"]', '#park-courses-title'])} data-testid="park-records-retry">
									{m('parks.retry')}
								</button>
							</p>
						{/if}
					</div>
					<div class="live-region" role="status">
						{#if monthRunnersFailed && !monthRunnersUnread}
							<p class="records-failed" data-testid="park-month-runners-failed">
								{m('parks.monthRunnersFailed')}
								<button
									type="button"
									class="btn btn-outline btn-sm"
									onclick={handsFocus(() => park && loadMonthRunners(park.id), ['[data-testid="park-month-runners-failed"] button', '#park-courses-title'])}
								>
									{m('parks.retry')}
								</button>
							</p>
						{/if}
					</div>
					<ParkCourseGroupRuns
						scope="park"
						class="park-group-runs"
						courses={sorted.map((c) => ({ id: c.id, name: names.get(c.id) ?? c.segment.name }))}
					/>
				</section>
			</div>
		{/if}
		<!-- The park's own words and link, and the notices park_courses.md
		     requires on every park page, folded into one row at the end. -->
		<details class="about" data-testid="park-about">
			<summary data-testid="park-about-toggle">
				<span class="material-symbols" aria-hidden="true">info</span>
				{m('parks.aboutPark')}
			</summary>
			<div class="about-body">
				{#if park.description}<p class="description">{park.description}</p>{/if}
				<p class="not-affiliated" data-testid="park-not-affiliated">{m('parks.notAffiliated')}</p>
				<p class="not-affiliated" data-testid="park-group-permit">{m('parks.groupPermitNotice')}</p>
			</div>
		</details>
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		padding-bottom: calc(var(--page-padding-y) + var(--preview-space, 0px));
	}
	.back-link {
		display: inline-flex;
		align-items: center;
		gap: 0.3rem;
		min-height: var(--tap-target-min);
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		text-decoration: none;
	}
	.loading {
		min-height: 40vh;
	}
	.detail-header {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-bottom: var(--space-md);
	}
	.detail-header h1 {
		flex: 1 1 min(12rem, 100%);
		min-width: 0;
		margin: 0;
		overflow-wrap: anywhere;
	}
	.park-meta-block {
		margin-bottom: var(--space-sm);
	}
	.meta {
		list-style: none;
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs) var(--space-sm);
		margin: 0;
		padding: 0;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}
	.meta li {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
	}
	/* The dot ends an item rather than starting the next, so a wrapped line
	   never opens on one. */
	.meta li:not(:last-child)::after {
		content: '·';
		margin-inline-start: var(--space-sm);
		color: var(--color-text-tertiary);
	}
	.meta .material-symbols {
		font-size: 1rem;
	}
	.park-layout {
		display: grid;
		grid-template-columns: minmax(0, 1fr);
		gap: var(--space-lg);
	}
	/* About two fifths of a phone's screen, so the courses start under it.
	   The floor is in px: a map does not grow with the reader's text size,
	   and a rem floor at large text left no room above the floating card. */
	.page {
		--park-map-height: clamp(224px, 40dvh, 28rem);
	}
	.locate-note {
		margin: 0 0 var(--space-sm);
		color: var(--color-text-secondary);
	}
	.map-frame {
		min-height: var(--park-map-height);
	}
	/* The consent notice is text and takes the room it needs; a drawn map
	   is held to the height the card leaves clear. */
	.map-frame.drawn {
		height: var(--park-map-height);
	}
	.map-frame :global(.park-courses-frame),
	.map-frame :global(.park-courses-map) {
		min-height: 0;
	}
	@media (min-width: 64rem) {
		.park-layout.with-map {
			grid-template-columns: minmax(0, 5fr) minmax(0, 6fr);
			align-items: start;
		}
		.park-layout.with-map .side {
			grid-column: 2;
			grid-row: 1;
			position: sticky;
			top: var(--space-md);
		}
		.park-layout.with-map .courses {
			grid-column: 1;
			grid-row: 1;
		}
		.map-frame,
		.map-frame.drawn {
			min-height: 0;
			height: min(32rem, 60vh);
		}
	}
	.count {
		font-size: 0.85rem;
		font-weight: 400;
		color: var(--color-text-tertiary);
	}
	.records-failed {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin: var(--space-sm) 0 0;
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.courses :global(.park-group-runs) {
		margin-top: var(--space-lg);
	}
	.course-list {
		list-style: none;
		margin: 0;
		padding: 0;
		display: grid;
		gap: var(--space-sm);
	}
	.course-list > li {
		min-width: 0;
	}
	/* The whole name, wrapped, never cut: the card is the place a long
	   catalogue name is read. */
	.course-list :global(.course-card .list-card-title) {
		font-size: 1.05rem;
		overflow-wrap: anywhere;
	}
	.course-list :global(.course-card .lc-leading) {
		align-self: stretch;
	}
	.strip {
		display: block;
		width: 0.4rem;
		height: 100%;
		min-height: 3rem;
		border-radius: var(--radius-pill);
	}
	.list-note {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		margin: 0 0 var(--space-sm);
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.course-list ~ .list-note {
		margin: var(--space-sm) 0 0;
	}
	.list-note .material-symbols {
		flex-shrink: 0;
		font-size: 1rem;
		color: var(--color-crown);
	}
	/* Dimmed by colour, not opacity: 0.6 of the text colour measured 4.28:1 on
	   a selected card over the page (WCAG 1.4.3); the secondary text token is
	   6.66:1 there in light and 7.77:1 in dark. */
	.course-list :global(.course-card.closed .list-card-title) {
		color: var(--color-text-secondary);
	}
	.stats {
		display: block;
		margin-top: var(--space-2xs);
	}
	.distance {
		font-weight: 600;
		color: var(--color-text);
		font-variant-numeric: tabular-nums;
	}
	.facts {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 0.25rem var(--space-sm);
		margin-top: var(--space-2xs);
		font-size: 0.85rem;
	}
	.chip {
		padding: 0.05rem 0.5rem;
		border-radius: var(--radius-pill);
		background: var(--chip-bg);
		color: var(--chip-fg);
		font-size: 0.8rem;
		font-weight: 600;
	}
	.course-record {
		display: flex;
		margin-top: var(--space-2xs);
		align-items: center;
		gap: 0.25rem;
		font-size: 0.9rem;
		color: var(--color-text-secondary);
	}
	.course-record .material-symbols {
		flex-shrink: 0;
		font-size: 1rem;
		color: var(--color-crown);
	}
	.course-record .month-icon {
		color: var(--color-text-tertiary);
	}
	.status-pill {
		padding: 0.1rem 0.5rem;
		border-radius: var(--radius-pill);
		font-size: 0.8rem;
		background: var(--color-bg-secondary);
	}
	.status-pill.closed {
		color: var(--color-danger-text);
	}
	.about {
		max-width: var(--page-measure);
		margin-top: var(--space-xl);
		border-top: 1px solid var(--color-border);
	}
	.about summary {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		min-height: var(--tap-target-min);
		cursor: pointer;
		font-weight: 600;
	}
	.about summary .material-symbols {
		font-size: 1.1rem;
		color: var(--color-text-secondary);
	}
	.about-body > p {
		margin: 0 0 var(--space-sm);
	}
	.description {
		color: var(--color-text-secondary);
		line-height: 1.5;
	}
	.not-affiliated {
		font-size: 0.8rem;
		color: var(--color-text-tertiary);
		line-height: 1.5;
	}
	/* Below 64rem the preview floats over the foot of the screen: the list
	   stays where it was and a tap on another card swaps the course. It is
	   as tall as the screen less the map; past that its words scroll and its
	   button stays in sight under them. It stands beside the rail, whose links
	   keep focus and would keep it under the card (WCAG 2.4.11). */
	@media (max-width: 63.99rem) {
		:global(html) {
			--park-preview-space: 0px;
			scroll-padding-bottom: var(--park-preview-space);
		}
		.preview {
			position: fixed;
			inset-block: auto 0;
			inset-inline: var(--main-offset) 0;
			z-index: var(--z-modal);
			max-height: max(50dvh, calc(100dvh - var(--park-map-height)));
			overflow-y: auto;
			padding: var(--space-md) var(--space-md) calc(var(--space-md) + var(--safe-area-bottom));
			border-radius: var(--radius-lg) var(--radius-lg) 0 0;
			box-shadow: var(--shadow-lg);
		}
	}
	/* A phone on its side is too short for a card under the map: the card takes
	   the start half of what the rail leaves and the page the other half, so
	   nothing of the map or the rail is under it. In px: it is the screen that
	   is short, whatever the text size. Under 17rem the rail is a row over the
	   page, with no side to stand beside. The same query is `turned`. */
	@media (max-width: 63.99rem) and (min-width: 480px) and (min-width: 17.01rem) and (max-height: 448px) {
		:global(html:has(.side.picked)) {
			scroll-padding-bottom: 0;
		}
		.page:has(.side.picked) {
			margin-inline-start: calc((100vw - var(--main-offset)) / 2);
			padding: var(--page-padding-y) 8px;
		}
		.side.picked .map-frame {
			--park-map-height: max(224px, 100dvh - 2 * var(--space-md));
			scroll-margin-top: var(--space-md);
		}
		.side.picked .preview {
			inset-block: 0;
			inset-inline: var(--main-offset) auto;
			z-index: 1;
			width: calc((100vw - var(--main-offset)) / 2);
			padding: 16px;
			max-height: none;
			margin-top: 0;
			border-radius: 0;
			border-start-end-radius: var(--radius-lg);
			border-end-end-radius: var(--radius-lg);
		}
	}
	/* The words scroll before the card does; the least of them kept over the
	   button is the name. The gutter gives the close button and focus rings
	   their room inside the scroller. */
	.preview-body {
		flex: 0 1 auto;
		min-height: 96px;
		overflow-y: auto;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin: calc(var(--space-sm) * -1) calc(var(--space-sm) * -1) 0;
		padding: var(--space-sm) var(--space-sm) 0;
	}
	.preview-body > * {
		flex-shrink: 0;
	}
	.preview-closed {
		margin: 0;
		color: var(--color-danger-text);
		line-height: 1.45;
	}
	.preview-actions {
		flex-shrink: 0;
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.preview {
		margin-top: var(--space-md);
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.preview-head {
		display: flex;
		align-items: flex-start;
		gap: var(--space-sm);
	}
	.preview-strip {
		flex-shrink: 0;
		align-self: stretch;
		width: 0.4rem;
		border-radius: var(--radius-pill);
	}
	.preview-title {
		flex: 1;
		margin: 0;
		font-size: var(--font-size-section-title);
		font-weight: 700;
		line-height: 1.3;
		align-self: center;
		overflow-wrap: anywhere;
	}
	.preview-title-link {
		flex: 1;
		display: flex;
		align-items: center;
		gap: var(--space-2xs);
		min-width: 0;
		color: inherit;
		text-decoration: none;
	}
	.preview-title-link:hover .preview-title {
		text-decoration: underline;
	}
	.preview-title-link .material-symbols {
		flex-shrink: 0;
		color: var(--color-primary);
	}
	.preview-title:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	.preview-close {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		flex-shrink: 0;
		width: var(--tap-target-min);
		height: var(--tap-target-min);
		margin: calc(var(--space-sm) * -1) calc(var(--space-sm) * -1) 0 0;
		border: 0;
		border-radius: var(--radius-pill);
		background: none;
		color: var(--color-text-secondary);
		cursor: pointer;
	}
	.preview-close:hover {
		background: var(--color-fill-subtle);
	}
	.preview-close:focus-visible {
		outline: 2px solid var(--color-primary);
	}
	.preview-facts {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm) var(--space-lg);
		margin: 0;
	}
	.preview-facts dt {
		font-size: 0.8rem;
		color: var(--color-text-secondary);
	}
	.preview-facts dd {
		margin: 0;
		font-weight: 600;
		font-variant-numeric: tabular-nums;
	}
	.preview-record,
	.preview-start {
		display: flex;
		align-items: flex-start;
		gap: var(--space-xs);
		margin: 0;
		color: var(--color-text);
		line-height: 1.45;
	}
	.preview-record .material-symbols {
		flex-shrink: 0;
		font-size: 1.1rem;
		color: var(--color-crown);
		margin-top: 0.1rem;
	}
	.preview-start .material-symbols {
		flex-shrink: 0;
		font-size: 1.1rem;
		color: var(--color-text-secondary);
		margin-top: 0.1rem;
	}
	.preview-action {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		min-height: var(--tap-target-min);
		text-align: center;
	}
	/* In the line of words, so a long label wraps around it on a narrow card. */
	.preview-action .material-symbols {
		margin-inline-end: var(--space-xs);
		vertical-align: middle;
	}
	@media (max-width: 63.99rem) {
		.preview-action {
			flex: 1 1 100%;
			min-width: 0;
			overflow-wrap: anywhere;
			padding-inline: var(--space-sm);
		}
	}
</style>
