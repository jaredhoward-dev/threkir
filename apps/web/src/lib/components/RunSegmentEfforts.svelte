<script lang="ts">
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import { onMount, untrack } from 'svelte';
	import { formatDuration } from '#lib/format/time.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import {
		fetchEffortsForRunWithError,
		fetchGlobalEffortsForRun,
		fetchRunParkCoursesScored,
		fetchRunTimingPassPending,
		fetchRunsOnRoute,
		type SegmentEffortWithSegment,
		type GlobalSegmentEffortWithSegment,
	} from '#lib/core/data.ts';
	import { dbError } from '#lib/core/supabase_error.ts';
	import { rankPillClass, rankPillText } from '#lib/segments/effort_rank.ts';
	import { effortStanding } from '#lib/segments/effort_state.ts';
	import { distanceInPreferred } from '#lib/format/units.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import {
		COURSE_TIME_RECHECK_INTERVAL_MS,
		courseLinkCheckAfter,
		courseTimeScored,
		type CourseLinkCheck,
	} from '#lib/parks/course_time_line.ts';
	import { startVisiblePoll } from '#lib/core/visible_poll.ts';
	import { readWithin } from '#lib/util/read_within.ts';

	interface Props {
		runId: string;
		routeId: string | null;
		/// Bumped by the page when this run's course times were read again or
		/// one was added to the board, so the list does not go on saying what
		/// they were.
		refresh?: number;
		/// A new object each time the runner links this run to a route.
		linked?: { runId: string } | null;
		/// Whether the run has a stored track. Without one it is never timed.
		hasTrack: boolean;
		/// When the server could first have timed the run, in ms.
		dueFromMs: number;
	}
	let { runId, routeId, refresh = 0, linked = null, hasTrack, dueFromMs }: Props = $props();

	let efforts = $state<SegmentEffortWithSegment[]>([]);
	let globalEfforts = $state<GlobalSegmentEffortWithSegment[]>([]);
	const AFTER_LOAD = [
		'[data-testid="run-segment-efforts-error"] button',
		'[data-testid="run-segment-efforts"]',
		'[data-testid="run-catalogue-efforts"]',
		'[data-testid="run-segment-efforts-note"]',
	];

	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let catalogueFailed = $state(false);
	let emptyOnOpen = $state(false);
	let checkFailed = $state(false);
	let untimed = $state(false);

	// Two reads can be out at once (the first one and a refresh). Each is
	// numbered as it starts, and one that answers late never replaces what a
	// newer one put on screen.
	let readsStarted = 0;
	let readShown = 0;

	// Reads only: the server times a run over its linked route's segments by
	// its position on the route and is their one writer (decisions § 3011).
	async function load() {
		const read = ++readsStarted;
		loading = true;
		loadError = null;
		catalogueFailed = false;
		emptyOnOpen = false;
		let globalsFailed = false;
		try {
			const [res, globals] = await Promise.all([
				fetchEffortsForRunWithError(runId),
				fetchGlobalEffortsForRun(runId).catch((e) => {
					console.error('RunSegmentEfforts: catalogue read failed', e);
					globalsFailed = true;
					return [];
				}),
			]);
			if (read < readShown) return;
			if (res.error) {
				loadError = errorCopy(res.error, m, 'RunSegmentEfforts: loadError');
				return;
			}
			readShown = read;
			efforts = res.efforts;
			globalEfforts = globals;
			catalogueFailed = globalsFailed;
			emptyOnOpen = res.efforts.length === 0;
		} catch (e) {
			if (read < readShown) return;
			loadError = errorCopy(e, m, 'RunSegmentEfforts: loadError');
		} finally {
			loading = false;
		}
	}

	onMount(load);

	/// Reads again without clearing the list: a failure keeps what it showed.
	/// True when the list on screen is this read's or a newer one's.
	async function reread(): Promise<boolean> {
		const read = ++readsStarted;
		try {
			const [res, globals] = await readWithin(
				Promise.all([fetchEffortsForRunWithError(runId), fetchGlobalEffortsForRun(runId)]),
			);
			if (read < readShown) return true;
			if (res.error) throw dbError(res.error);
			if (loading || loadError !== null) emptyOnOpen = res.efforts.length === 0;
			readShown = read;
			efforts = res.efforts;
			globalEfforts = globals;
			loadError = null;
			catalogueFailed = false;
			loading = false;
			return true;
		} catch (e) {
			console.warn('RunSegmentEfforts: re-read failed', e);
			return false;
		}
	}

	$effect(() => {
		if (refresh > 0) untrack(() => void reread());
	});

	const shownRunId = $derived(runId);
	const shownRouteId = $derived(routeId);
	const trackStored = $derived(hasTrack);
	let linkCheck = $state<CourseLinkCheck>('settled');

	$effect(() => {
		const forRunId = shownRunId;
		const forRouteId = shownRouteId;
		const stored = trackStored;
		const afterLink = linked?.runId === forRunId;
		checkFailed = false;
		untimed = false;
		if (!forRouteId || !(afterLink || emptyOnOpen)) {
			linkCheck = 'settled';
			return;
		}
		return untrack(() => checkTimed(forRunId, forRouteId, afterLink, stored));
	});

	/// Until the server says it scored the run on its route, the list is not
	/// finished and an empty one says nothing about the run (decisions § 3515).
	/// The server says whether a pass is on its way, and the wait ends when
	/// none is: a run it could not judge on the route is never scored
	/// (decisions § 3541). Where it cannot say, a run opened with no times waits
	/// only while the pass over its track is still to come (decisions § 3520).
	function checkTimed(forRunId: string, forRouteId: string, afterLink: boolean, stored: boolean): () => void {
		if (!stored) {
			untimed = true;
			linkCheck = 'settled';
			return () => {};
		}
		linkCheck = 'checking';
		let passSeen = false;
		let checks = 0;
		let reading = false;
		let stopped = false;
		const check = async () => {
			if (reading || stopped) return;
			reading = true;
			let scored = false;
			let never = false;
			const onRoute = async () =>
				(await readWithin(fetchRunsOnRoute(forRouteId))).find((r) => r.id === forRunId);
			try {
				const row = await onRoute();
				scored = row?.scored ?? false;
				const pending =
					scored || row === undefined ? null : await readWithin(fetchRunTimingPassPending(forRunId));
				if (pending === false) {
					// The pass can land between the two reads.
					scored = (await onRoute())?.scored ?? false;
					never = true;
				} else if (pending === null && !scored && !afterLink) {
					const passRan = row !== undefined && (await readWithin(fetchRunParkCoursesScored(forRunId)));
					// The pass can land between the two reads, and it writes the
					// route's times a moment after the answer read here.
					if (passRan && checks === 0) scored = (await onRoute())?.scored ?? false;
					never =
						row === undefined ||
						(passRan && passSeen) ||
						courseTimeScored(false, dueFromMs, Date.now());
					passSeen = passRan;
				}
			} catch (e) {
				console.warn('RunSegmentEfforts: route score read failed', e);
				if (!stopped && !afterLink && checks === 0) {
					checkFailed = true;
					linkCheck = 'settled';
					stop();
				}
			}
			if (stopped) return;
			if (never && !scored) {
				untimed = true;
				linkCheck = 'settled';
				stop();
				return;
			}
			const timesRead = scored && (await reread());
			reading = false;
			if (stopped) return;
			linkCheck = courseLinkCheckAfter({ scored, timesRead, checks: ++checks });
			if (linkCheck !== 'checking') stop();
		};
		const stopPoll = startVisiblePoll(() => void check(), COURSE_TIME_RECHECK_INTERVAL_MS);
		const stop = () => {
			stopped = true;
			stopPoll();
		};
		void check();
		return stop;
	}

	function fmtDist(m: number): string {
		const { value, unit } = distanceInPreferred(m);
		return `${value.toFixed(2)} ${unit}`;
	}

	function fmtTime(s: number): string {
		return formatDuration(Math.round(s));
	}

</script>

{#snippet linkNote()}
	<p class="muted" data-testid="run-segment-efforts-link-check">
		{linkCheck === 'slow' ? m('segmentEfforts.checkSlow') : m('segmentEfforts.checking')}
	</p>
{/snippet}

{#if loading}
	<p class="muted">{m('segmentEfforts.checking')}</p>
{:else if loadError !== null}
	<div class="error-banner" role="alert" data-testid="run-segment-efforts-error">
		<span class="material-symbols" aria-hidden="true">error</span>
		<div>
			<strong>{m('segments.loadFailed')}</strong>
			{#if loadError}<span class="error-detail">{loadError}</span>{/if}
		</div>
		<button class="btn btn-outline btn-sm" onclick={handsFocus(load, AFTER_LOAD)}>{m('runs.retry')}</button>
	</div>
{:else if efforts.length > 0 || globalEfforts.length > 0 || catalogueFailed || checkFailed}
	{#if efforts.length > 0}
		<ul class="efforts" data-testid="run-segment-efforts">
			{#each efforts as e (e.effort.id)}
				<li>
					<a class="effort-row" href="/routes/{e.segment.route_id}#segment-{e.segment.id}">
						<div class="effort-meta">
							<strong>{e.segment.name}</strong>
							<span class="muted small">
								{fmtDist(Number(e.segment.length_m ?? Number(e.segment.end_distance_m) - Number(e.segment.start_distance_m)))}
							</span>
						</div>
						<span
							class="rank-pill {rankPillClass(e.rank)}"
							aria-label={e.rank == null ? m('segmentEfforts.rankUnknown') : undefined}
							title={e.rank == null ? m('segmentEfforts.rankUnknown') : undefined}
						>{rankPillText(e.rank)}</span>
						<span class="time">{fmtTime(e.effort.time_seconds)}</span>
					</a>
				</li>
			{/each}
		</ul>
	{/if}
	<div class="live-region" role="status">
		{#if linkCheck !== 'settled'}{@render linkNote()}{/if}
	</div>
	{#if catalogueFailed || (checkFailed && efforts.length === 0)}
		<div class="error-banner" role="alert" data-testid="run-segment-efforts-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<strong>{m('segments.loadFailed')}</strong>
			<button class="btn btn-outline btn-sm" onclick={handsFocus(load, AFTER_LOAD)}>{m('runs.retry')}</button>
		</div>
	{/if}
	{#if globalEfforts.length > 0}
		<SectionHeader label={m('segmentEfforts.catalogueHeading')} level={3} class="segment-catalogue-head">
			{#snippet trailing()}
				<a class="browse-link" href="/segments">{m('segments.browseAll')}</a>
			{/snippet}
		</SectionHeader>
		<ul class="efforts" data-testid="run-catalogue-efforts">
			{#each globalEfforts as e (e.effort.id)}
				{const standing = $derived(effortStanding(e.effort, e.rank))}
				<li>
					<a class="effort-row" href="/segments/{e.segment.id}">
						<div class="effort-meta">
							<strong>{e.segment.name}</strong>
							<span class="muted small">
								{fmtDist(Number(e.segment.distance_m))}
								{#if e.segment.region}<span class="meta-sep">·</span>{e.segment.region}{/if}
							</span>
							{#if standing.kind === 'held' && standing.reason}
								<span class="muted small held-reason">{standing.reason}</span>
							{/if}
						</div>
						{#if standing.kind === 'held'}
							<span class="rank-pill held">{m(standing.labelKey)}</span>
						{:else if standing.kind === 'unclaimed'}
							<span class="rank-pill held" data-testid="effort-not-on-board">{m(standing.labelKey)}</span>
						{:else if standing.kind === 'unknown'}
							<span class="rank-pill held" data-testid="effort-state-unknown">{m(standing.labelKey)}</span>
						{:else}
							<span
								class="rank-pill {rankPillClass(e.rank)}"
								aria-label={e.rank == null ? m('segmentEfforts.rankUnknown') : undefined}
								title={e.rank == null ? m('segmentEfforts.rankUnknown') : undefined}
							>{rankPillText(e.rank)}</span>
						{/if}
						<span class="time">{fmtTime(e.effort.time_seconds)}</span>
					</a>
				</li>
			{/each}
		</ul>
	{/if}
{:else}
	<div data-testid="run-segment-efforts-note">
		<div class="live-region" role="status">
			{#if linkCheck !== 'settled'}{@render linkNote()}{/if}
		</div>
		{#if linkCheck !== 'settled'}
			<!-- Said in the live region above. -->
		{:else if untimed}
			<p class="muted" data-testid="run-segment-efforts-untimed">{m('segmentEfforts.untimed')}</p>
		{:else}
			<p class="muted" data-testid="run-segment-efforts-none">
				{m(routeId ? 'segmentEfforts.none' : 'segmentEfforts.linkHint')}
			</p>
		{/if}
	</div>
{/if}

<style>
	.muted {
		color: var(--color-text-tertiary);
		font-size: 0.85rem;
		margin: 0;
	}
	.muted.small {
		font-size: 0.78rem;
	}
	:global(.segment-catalogue-head) {
		margin: 0.6rem 0 0.2rem;
	}
	.browse-link {
		font-size: 0.85rem;
		font-weight: 500;
		color: var(--color-primary-text);
		text-decoration: none;
	}
	.browse-link:hover {
		text-decoration: underline;
	}
	.meta-sep {
		margin: 0 0.3rem;
	}
	.error-banner {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-sm) var(--space-md);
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
	.error-detail {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.error-banner .material-symbols {
		color: var(--color-danger-text);
		font-size: 1.3rem;
	}
	.efforts {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 0.4rem;
	}
	.effort-row {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: 0.5rem 0.75rem;
		background: var(--color-bg-secondary);
		border-radius: var(--radius-md);
		text-decoration: none;
		color: inherit;
	}
	.effort-row:hover {
		background: color-mix(in srgb, var(--color-primary) 8%, var(--color-bg-secondary));
	}
	.effort-meta {
		flex: 1;
		min-width: 0;
		display: flex;
		flex-direction: column;
		gap: 0.1rem;
	}
	.effort-meta strong {
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.rank-pill {
		display: inline-grid;
		place-items: center;
		min-width: 2.4rem;
		padding: 0.15rem 0.5rem;
		border-radius: 9999px;
		font-size: 0.78rem;
		font-weight: 700;
		background: var(--color-bg-tertiary);
		color: var(--color-text-secondary);
	}
	/* Both medal fills are fixed metal hues, so their foregrounds are fixed
	   too — the pill is opaque and what sits under it never reaches the text.
	   Silver is a LIGHT metal: it carries dark ink (6.16:1), not the white it
	   shipped with (2.56:1). Bronze is dark enough for white (5.02:1). Gold
	   alone is theme-aware, through the shared crown token. */
	.rank-pill.gold {
		background: var(--color-crown);
		color: var(--color-on-crown);
	}
	.rank-pill.silver {
		background: #94a3b8;
		color: #1A1722;
	}
	.rank-pill.bronze {
		background: #b45309;
		color: white;
	}
	.rank-pill.held {
		white-space: nowrap;
		font-weight: 600;
	}
	.time {
		font-variant-numeric: tabular-nums;
		font-weight: 600;
	}
	@media (max-width: 17rem) {
		.effort-row {
			flex-wrap: wrap;
		}
		.effort-meta {
			flex-basis: 100%;
		}
		.effort-meta strong {
			white-space: normal;
		}
	}
</style>
