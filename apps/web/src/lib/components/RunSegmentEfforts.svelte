<script lang="ts">
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import { onMount, untrack } from 'svelte';
	import { formatDuration } from '#lib/format/time.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import {
		fetchEffortsForRunWithError,
		fetchGlobalEffortsForRun,
		type SegmentEffortWithSegment,
		type GlobalSegmentEffortWithSegment,
	} from '#lib/core/data.ts';
	import { dbError } from '#lib/core/supabase_error.ts';
	import { rankPillClass, rankPillText } from '#lib/segments/effort_rank.ts';
	import { effortStanding } from '#lib/segments/effort_state.ts';
	import { distanceInPreferred } from '#lib/format/units.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	interface Props {
		runId: string;
		routeId: string | null;
		/// Bumped by the page when this run's course times were read again, so
		/// the list does not go on saying what they were.
		refresh?: number;
	}
	let { runId, routeId, refresh = 0 }: Props = $props();

	let efforts = $state<SegmentEffortWithSegment[]>([]);
	let globalEfforts = $state<GlobalSegmentEffortWithSegment[]>([]);
	const AFTER_LOAD = [
		'[data-testid="run-segment-efforts-error"] button',
		'[data-testid="run-segment-efforts"]',
		'[data-testid="run-catalogue-efforts"]',
		'[data-testid="run-segment-efforts-none"]',
	];

	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let catalogueFailed = $state(false);

	// Reads only: the server times a run over its linked route's segments by
	// its position on the route and is their one writer (decisions § 3011).
	async function load() {
		loading = true;
		loadError = null;
		catalogueFailed = false;
		try {
			const [res, globals] = await Promise.all([
				fetchEffortsForRunWithError(runId),
				fetchGlobalEffortsForRun(runId).catch((e) => {
					console.error('RunSegmentEfforts: catalogue read failed', e);
					catalogueFailed = true;
					return [];
				}),
			]);
			if (res.error) {
				loadError = errorCopy(res.error, m, 'RunSegmentEfforts: loadError');
				return;
			}
			efforts = res.efforts;
			globalEfforts = globals;
		} catch (e) {
			loadError = errorCopy(e, m, 'RunSegmentEfforts: loadError');
		} finally {
			loading = false;
		}
	}

	onMount(load);

	let rereads = 0;

	/// Reads again without clearing the list: a failure keeps what it showed.
	async function reread() {
		if (loading || loadError !== null || catalogueFailed) return;
		const seq = ++rereads;
		try {
			const [res, globals] = await Promise.all([fetchEffortsForRunWithError(runId), fetchGlobalEffortsForRun(runId)]);
			if (seq !== rereads) return;
			if (res.error) throw dbError(res.error);
			efforts = res.efforts;
			globalEfforts = globals;
		} catch (e) {
			console.warn('RunSegmentEfforts: re-read failed', e);
		}
	}

	$effect(() => {
		if (refresh > 0) untrack(() => void reread());
	});

	function fmtDist(m: number): string {
		const { value, unit } = distanceInPreferred(m);
		return `${value.toFixed(2)} ${unit}`;
	}

	function fmtTime(s: number): string {
		return formatDuration(Math.round(s));
	}

</script>

{#if loading}
	<p class="muted">{m('segmentEfforts.checking')}</p>
{:else if loadError !== null}
	<div class="error-banner" role="alert" data-testid="run-segment-efforts-error">
		<span class="material-symbols" aria-hidden="true">error</span>
		<div>
			<strong>{m('runs.loadFailed')}</strong>
			{#if loadError}<span class="error-detail">{loadError}</span>{/if}
		</div>
		<button class="btn btn-outline btn-sm" onclick={handsFocus(load, AFTER_LOAD)}>{m('runs.retry')}</button>
	</div>
{:else if efforts.length > 0 || globalEfforts.length > 0 || catalogueFailed}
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
	{#if catalogueFailed}
		<div class="error-banner" role="alert" data-testid="run-segment-efforts-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<strong>{m('runs.loadFailed')}</strong>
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
				{@const standing = effortStanding(e.effort, e.rank)}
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
{:else if routeId}
	<p class="muted" data-testid="run-segment-efforts-none">
		{m('segmentEfforts.none')}
	</p>
{:else}
	<p class="muted" data-testid="run-segment-efforts-none">
		{m('segmentEfforts.linkHint')}
	</p>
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
		color: var(--color-primary);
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
</style>
