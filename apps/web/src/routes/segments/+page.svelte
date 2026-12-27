<script lang="ts">
	import { onMount } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import RunSurfaceTabs from '#lib/components/RunSurfaceTabs.svelte';
	import RoutesViewNav from '#lib/components/RoutesViewNav.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import Modal from '#lib/components/Modal.svelte';
	import AppSearchField from '#lib/components/AppSearchField.svelte';
	import ExploreListCard from '#lib/components/ExploreListCard.svelte';
	import TrackPreview from '#lib/components/TrackPreview.svelte';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { routeSurfaceLabel } from '#lib/i18n/enum_labels.svelte.ts';
	import { distanceInPreferred, formatElevation } from '#lib/format/units.svelte.ts';
	import { fetchGlobalSegmentSummaries, type GlobalSegmentSummary } from '#lib/core/data.ts';
	import {
		catalogueRegions,
		catalogueSurfaces,
		filterCatalogue,
		sortCatalogue,
		type CatalogueSort,
	} from '#lib/segments/catalogue_browse.ts';
	import { ANY_FACETS, browseHref } from '#lib/explore/map_browse.ts';
	import { UNDER_ROUTES } from '#lib/explore/legacy_redirects.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	// Routes → Explore → Segments: the segment catalogue as a list, searched,
	// filtered and sorted on the page. Its map is Explore's Segments layer
	// (issue #1558). The catalogue is world-readable and fetched whole, every
	// row as its stored 60-point preview rather than its line (decisions
	// § 2728), so the search and the filters cost no round-trip, and the page
	// works signed out. The detail page reads a segment's own line.

	let segments = $state<GlobalSegmentSummary[]>([]);
	let loading = $state(true);
	let loadError = $state<string | null>(null);

	let query = $state('');
	let region = $state<string | null>(null);
	let surface = $state<string | null>(null);
	let sort = $state<CatalogueSort>('name');
	let filtersOpen = $state(false);

	const SORTS: { value: CatalogueSort; key: MessageKey }[] = [
		{ value: 'name', key: 'segments.browseSortName' },
		{ value: 'shortest', key: 'segments.browseSortShortest' },
		{ value: 'longest', key: 'segments.browseSortLongest' },
		{ value: 'climb', key: 'segments.browseSortClimb' },
	];

	const regions = $derived(catalogueRegions(segments));
	const surfaces = $derived(catalogueSurfaces(segments));
	/// The catalogue helpers answer in their own row type; this maps that answer
	/// back onto the full rows, in its order.
	function byIds(rows: readonly { id: string }[]): GlobalSegmentSummary[] {
		const byId = new Map(segments.map((s) => [s.id, s]));
		return rows.map((r) => byId.get(r.id)).filter((s): s is GlobalSegmentSummary => !!s);
	}
	const listed = $derived(byIds(sortCatalogue(filterCatalogue(segments, { query, region, surface }), sort)));
	const filterCount = $derived((region != null ? 1 : 0) + (surface != null ? 1 : 0));

	const mapHref = $derived(
		browseHref('/explore', new URLSearchParams(UNDER_ROUTES), {
			layers: ['segments'],
			facets: { ...ANY_FACETS, surface },
			query,
			list: false,
		}),
	);

	function fmtDist(metres: number | string): string {
		const { value, unit } = distanceInPreferred(Number(metres));
		return `${value.toFixed(2)} ${unit}`;
	}

	function stats(s: GlobalSegmentSummary): string {
		return [
			fmtDist(s.distance_m),
			s.elevation_m != null && Number(s.elevation_m) > 0 ? `${formatElevation(Number(s.elevation_m))} ↑` : null,
			routeSurfaceLabel(s.surface),
		]
			.filter(Boolean)
			.join(' · ');
	}

	async function load() {
		loading = true;
		loadError = null;
		try {
			segments = await fetchGlobalSegmentSummaries();
		} catch (e) {
			// A rejected fetch must not read as "the catalogue is empty".
			loadError = errorCopy(e, m, 'segments: loadError');
		} finally {
			loading = false;
		}
	}

	onMount(load);

	function resetFilters() {
		query = '';
		region = null;
		surface = null;
		sort = 'name';
	}
</script>

<svelte:head><title>{m('segments.browseTitle')}</title></svelte:head>

<Modal open={filtersOpen} onclose={() => (filtersOpen = false)} title={m('filterBar.filters')} data-testid="segment-catalogue-filters-panel">
	<div class="editor-form sheet">
		{#if regions.length > 1}
			<label class="field">
				<span>{m('segments.browseRegion')}</span>
				<select bind:value={region} data-testid="segment-catalogue-region" aria-describedby="segment-filters-hint">
					<option value={null}>{m('segments.browseAllRegions')}</option>
					{#each regions as r (r)}
						<option value={r}>{r}</option>
					{/each}
				</select>
			</label>
		{/if}
		{#if surfaces.length > 1}
			<label class="field">
				<span>{m('segments.browseSurface')}</span>
				<select bind:value={surface} data-testid="segment-catalogue-surface" aria-describedby="segment-filters-hint">
					<option value={null}>{m('segments.browseAllSurfaces')}</option>
					{#each surfaces as s (s)}
						<option value={s}>{routeSurfaceLabel(s)}</option>
					{/each}
				</select>
			</label>
		{/if}
		<p class="filter-hint" id="segment-filters-hint">{m('segments.browseFiltersHint')}</p>
		<div class="sheet-actions">
			{#if filterCount > 0}
				<button type="button" class="btn btn-outline" onclick={handsFocus(resetFilters, '[data-testid="segment-catalogue-filters-done"]')} data-testid="segment-catalogue-reset">
					{m('segments.reset')}
				</button>
			{/if}
			<button type="button" class="btn btn-primary" onclick={() => (filtersOpen = false)} data-testid="segment-catalogue-filters-done">
				{m('filterBar.done')}
			</button>
		</div>
	</div>
</Modal>

<!-- The search's and the sort's explanation, read on the controls that name
     it; the Filters sheet shows it as text. -->
<span class="visually-hidden" id="segment-search-desc">{m('segments.browseFiltersHint')}</span>

<div class="page">
	<!-- Routes → Explore → Segments (issue #1374, owner decision 1). -->
	<RunSurfaceTabs active="routes" />
	<RoutesViewNav view="segments" />

	{#if loading}
		<p class="state-msg">{m('segments.loadingSegments')}</p>
	{:else if loadError !== null}
		<div class="error-banner" role="alert" data-testid="segment-catalogue-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<div>
				<strong>{m('segments.browseFailed')}</strong>
				{#if loadError}<span class="error-detail">{loadError}</span>{/if}
			</div>
			<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(load, ['[data-testid="segment-catalogue-error"] button', '[data-testid="segment-catalogue-count"]', '#main-content .empty-state-title'])}>
				{m('segmentDetail.retry')}
			</button>
		</div>
	{:else if segments.length === 0}
		<EmptyState icon="terrain" title={m('segments.browseEmpty')} data-testid="segment-catalogue-empty">
			{#snippet actions()}
				<a class="btn btn-outline" href="/races?show=courses">
					<span class="material-symbols" aria-hidden="true">park</span>
					{m('parks.browseLink')}
				</a>
			{/snippet}
		</EmptyState>
	{:else}
		<div class="list-controls" data-testid="segment-catalogue-controls">
			<label class="sort">
				<span>{m('exploreMap.sortLabel')}</span>
				<select bind:value={sort} data-testid="segment-catalogue-sort" aria-describedby="segment-search-desc">
					{#each SORTS as option (option.value)}
						<option value={option.value}>{m(option.key)}</option>
					{/each}
				</select>
			</label>
			<button type="button" class="btn btn-outline btn-sm" onclick={() => (filtersOpen = true)} data-testid="segment-catalogue-filters-toggle">
				<span class="material-symbols" aria-hidden="true">tune</span>
				{filterCount > 0 ? m('filterBar.filtersCount', { count: filterCount }) : m('filterBar.filters')}
			</button>
			<a class="btn btn-outline btn-sm" href={mapHref} data-testid="segment-catalogue-map">
				<span class="material-symbols" aria-hidden="true">map</span>
				{m('parks.showMap')}
			</a>
			<a class="btn btn-outline btn-sm" href="/races?show=courses" data-testid="segments-parks-link">
				<span class="material-symbols" aria-hidden="true">park</span>
				{m('parks.browseLink')}
			</a>
		</div>
		<div class="list-search" data-testid="segment-catalogue-search-row">
			<AppSearchField
				bind:value={query}
				label={m('segments.browseSearchLabel')}
				placeholder={m('segments.browseSearchPlaceholder')}
				testid="segment-catalogue-search"
				describedby="segment-search-desc"
			/>
		</div>
		<!-- One persistent live region whose contents swap, so emptying the
		     list is announced too. -->
		<div class="results-status" role="status">
			{#if listed.length === 0}
				<EmptyState icon="filter_alt_off" title={m('segments.browseNoMatches')} data-testid="segment-catalogue-no-matches">
					{#snippet actions()}
						{#if query || filterCount > 0}
							<button type="button" class="btn btn-primary" onclick={handsFocus(resetFilters, '[data-testid="segment-catalogue-filters-toggle"]')}>{m('segments.clearFilters')}</button>
						{/if}
					{/snippet}
				</EmptyState>
			{:else}
				<p class="count" data-testid="segment-catalogue-count">{m('segments.browseCount', { count: listed.length })}</p>
			{/if}
		</div>
		{#if listed.length > 0}
			<ul class="cards" data-testid="segment-catalogue-list">
				{#each listed as s (s.id)}
					<li>
						<ExploreListCard name={s.name} detail={s.region} stats={stats(s)} href="/segments/{s.id}" testid="segment-card-{s.id}">
							{#snippet thumbnail()}
								<TrackPreview points={s.preview?.line ?? []} />
							{/snippet}
						</ExploreListCard>
					</li>
				{/each}
			</ul>
		{/if}
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}
	.state-msg {
		margin: 0;
		color: var(--color-text-tertiary);
		font-size: 0.9rem;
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
	.sheet {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.sheet-actions {
		display: flex;
		justify-content: flex-end;
		gap: var(--space-sm);
	}
	.filter-hint {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		line-height: 1.45;
		margin: 0;
	}
	.list-controls {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-bottom: var(--space-sm);
	}
	.sort {
		display: inline-flex;
		align-items: center;
		gap: var(--space-xs);
		font-size: 0.9rem;
		color: var(--color-text-secondary);
	}
	.sort select {
		min-height: var(--tap-target-min);
		padding: var(--space-xs) var(--space-sm);
		border: 1.5px solid var(--color-border);
		border-radius: 9999px;
		background: var(--color-surface);
		color: var(--color-text);
	}
	.list-search {
		margin-bottom: var(--space-sm);
	}
	.results-status {
		margin-bottom: var(--space-sm);
	}
	.count {
		margin: 0;
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.cards {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin: 0;
		padding: 0;
		list-style: none;
	}
</style>
