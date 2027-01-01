<script lang="ts">
	import type { Snippet } from 'svelte';
	import { onMount, tick } from 'svelte';
	import FilterBar from './FilterBar.svelte';
	import AppSearchField from './AppSearchField.svelte';
	import MapLayersSection, { type MapLayerOption } from './MapLayersSection.svelte';
	import MapControlStack from './MapControlStack.svelte';
	import MapSearchBar from './MapSearchBar.svelte';
	import MapSheet from './MapSheet.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { layerSummary, type MapLayerId, type SheetState } from '#lib/explore/map_browse.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	// The one template every browse map uses (issue #1558, owner decision
	// 2026-12-05, "direction C"; contract in docs/features/explore_map.md):
	//
	// - a search bar floating on the map's top edge: the query, a line naming
	//   the layers that are on, and one Filters button whose badge counts the
	//   page's facets. It is FilterBar, so the sheet is the list pages' sheet;
	//   "Show on the map" (MapLayersSection) leads it, the page's facets follow;
	// - one control stack on the map's trailing edge: zoom in, zoom out and the
	//   round locate button, whose behaviour the page supplies through
	//   `onlocate` and whose refusal is a note in the sheet;
	// - a bottom sheet for everything that is not the map: collapsed, the count
	//   in view and the layer line; expanded, the list; a selected item's card;
	//   and the empty, error and every-layer-off notes. Nothing else sits over
	//   the map. From 64rem the sheet stands beside the map with the list open;
	// - an aria-live line the page words.
	//
	// `headed` (issue #1642): the page stands under a visible header of its own
	// (Explore under the run surface's tabs, wide screens only). The header
	// holds the page's h1, so the map's name becomes an h2, and the search bar
	// leaves the map for a toolbar row above the list and the map, with the
	// layer line under the row so the field and Filters are one height.
	//
	// The pure rules (layer URL, summary, badge, opening camera, sheet state)
	// live in lib/explore/map_browse.ts.
	let {
		idPrefix,
		heading,
		map,
		query = $bindable(''),
		searchLabel,
		layers,
		on,
		onlayers,
		facets,
		badgeCount,
		filtersOpen = $bindable(false),
		inView,
		capped = false,
		sheet,
		listOpen,
		onlist,
		card,
		list,
		empty,
		results,
		onretry,
		resetLabel,
		onresetlayers,
		onlocate,
		onzoom,
		locating = false,
		note = null,
		noteAction = null,
		ondismissnote,
		announce,
		headed = false,
	}: {
		/// Names every part for tests: `<prefix>-search`, `-layer-<id>`, `-sheet`, ...
		idPrefix: string;
		/// The page's name, for a screen reader; the map is the page.
		heading: string;
		map: Snippet;
		query?: string;
		searchLabel: string;
		layers: readonly MapLayerOption[];
		on: readonly MapLayerId[];
		onlayers: (on: MapLayerId[]) => void;
		/// The page's own controls, below "Show on the map".
		facets?: Snippet;
		badgeCount: number;
		filtersOpen?: boolean;
		inView: number;
		/// A read came back full, so more may be in view than were counted:
		/// the count reads "100+".
		capped?: boolean;
		sheet: SheetState;
		listOpen: boolean;
		onlist: (open: boolean) => void;
		card?: Snippet;
		list?: Snippet;
		/// The empty view's content: what is closest, a way to it.
		empty?: Snippet;
		/// What the search found beyond the map (routes anywhere, places),
		/// leading the sheet while there is a query.
		results?: Snippet;
		/// Returns its reads, so focus moves on once they have landed.
		onretry?: () => void | Promise<void>;
		/// The every-layer-off note's button: back to the page's defaults.
		resetLabel: string;
		/// Returns its navigation, so focus moves on once the layers are back.
		onresetlayers: () => void | Promise<void>;
		onlocate: () => void;
		/// One zoom step: +1 in, -1 out. The buttons are the single-pointer
		/// way to zoom (WCAG 2.5.7) a mouse or trackpad reader expects.
		onzoom: (delta: 1 | -1, press: MouseEvent) => void;
		locating?: boolean;
		/// A note from the page (a refused location) shown at the sheet's top.
		note?: string | null;
		/// A button beside the note (Try again after a failed read).
		noteAction?: { label: string; run: () => void | Promise<void> } | null;
		ondismissnote?: () => void;
		announce: string;
		/// A visible header stands above the page: see the note at the top.
		headed?: boolean;
	} = $props();

	const summary = $derived(
		layerSummary(
			on,
			(id) => layers.find((l) => l.id === id)?.label ?? id,
			m('mapBrowse.nothingShown'),
		),
	);

	// The count in view, or the sheet itself while a selected item's card is up.
	const sheetTargets = $derived([`[data-testid="${idPrefix}-peek"]`, `[data-testid="${idPrefix}-sheet"]`]);

	let root: HTMLDivElement | undefined = $state();
	let height = $state(560);
	// How far the sheet covers the map's foot, so the locate button and the
	// basemap credit stand above it rather than under it.
	let sheetHeight = $state(0);
	let barHeight = $state(0);

	function measure() {
		if (!root) return;
		const top = root.getBoundingClientRect().top + window.scrollY;
		height = Math.max(420, window.innerHeight - top - 16);
	}

	onMount(() => {
		measure();
		window.addEventListener('resize', measure);
		return () => window.removeEventListener('resize', measure);
	});

	// A header arriving or leaving above the page moves its top edge.
	$effect(() => {
		void headed;
		void tick().then(measure);
	});
</script>

{#snippet layerLine()}
	<p class={['summary', { none: on.length === 0 }]} data-testid="{idPrefix}-summary">{summary}</p>
{/snippet}

{#snippet bar()}
	<FilterBar
		{idPrefix}
		bind:filtersOpen
		activeFilterCount={badgeCount}
		filtersTitle={m('filterBar.filters')}
	>
		{#snippet search()}
			<div class="search">
				<AppSearchField bind:value={query} label={searchLabel} testid="{idPrefix}-search" />
				{#if !headed}{@render layerLine()}{/if}
			</div>
		{/snippet}
		{#snippet filters()}
			<MapLayersSection {layers} {on} onchange={onlayers} {idPrefix} />
			{#if facets}<div class="editor-form facets">{@render facets()}</div>{/if}
		{/snippet}
	</FilterBar>
{/snippet}

<div
	class={['map-browse', { headed, floating: !headed }]}
	bind:this={root}
	style:--browse-h="{height}px"
	style:--sheet-cover="{sheetHeight}px"
	style:--bar-height="{barHeight}px"
	data-testid={idPrefix}
>
	{#if headed}
		<h2 class="visually-hidden">{heading}</h2>
		<div class="toolbar" data-testid="{idPrefix}-toolbar">
			{@render bar()}
			{@render layerLine()}
		</div>
	{:else}
		<h1 class="visually-hidden">{heading}</h1>
	{/if}
	<div class="map-pane">
		{@render map()}
		{#if !headed}
			<MapSearchBar bind:cover={barHeight}>{@render bar()}</MapSearchBar>
		{/if}
		<MapControlStack {idPrefix} {onzoom} {onlocate} {locating} />
	</div>

	<MapSheet
		{idPrefix}
		label={heading}
		state={sheet}
		expanded={listOpen || sheet === 'selected' || !!results}
		grip={sheet !== 'selected'}
		gripLabel={listOpen ? m('exploreMap.backToMap') : m('mapBrowse.openList')}
		ongrip={() => onlist(!listOpen)}
		bind:cover={sheetHeight}
	>
		<div class="live-region" role="status">
			{#if note}
				<div class="note" data-testid="{idPrefix}-note">
					<p>{note}</p>
					{#if noteAction}
						<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(noteAction.run, [`[data-testid="${idPrefix}-note-action"]`, ...sheetTargets])} data-testid="{idPrefix}-note-action">
							{noteAction.label}
						</button>
					{/if}
					{#if ondismissnote}
						<button type="button" class="close" aria-label={m('modal.close')} onclick={handsFocus(ondismissnote, sheetTargets)}>
							<span class="material-symbols" aria-hidden="true">close</span>
						</button>
					{/if}
				</div>
			{/if}
		</div>
		{#if results && sheet !== 'selected'}
			<div class="results" data-testid="{idPrefix}-results">{@render results()}</div>
		{/if}
		{#if sheet === 'selected' && card}
			<div class="card" data-testid="{idPrefix}-card">{@render card()}</div>
		{:else if sheet === 'nothing'}
			<div class="state" data-testid="{idPrefix}-nothing">
				<h2>{m('mapBrowse.nothingShown')}</h2>
				<p>{m('mapBrowse.nothingHint')}</p>
				<button type="button" class="btn btn-primary" onclick={handsFocus(onresetlayers, sheetTargets)} data-testid="{idPrefix}-reset-layers">{resetLabel}</button>
			</div>
		{:else if sheet === 'error'}
			<div class="state" role="alert" data-testid="{idPrefix}-error">
				<p>{m('mapBrowse.loadFailed')}</p>
				{#if onretry}
					<button type="button" class="btn btn-secondary" onclick={handsFocus(onretry, [`[data-testid="${idPrefix}-error"] button`, ...sheetTargets])}>{m('mapBrowse.retry')}</button>
				{/if}
			</div>
		{:else}
			<button type="button" class="peek" onclick={() => onlist(!listOpen)} data-testid="{idPrefix}-peek">
				<span class="count" data-testid="{idPrefix}-count"
					>{capped ? m('mapBrowse.inViewCapped', { count: inView }) : m('mapBrowse.inView', { count: inView })}</span
				>
				<span class="meta">
					{summary}{#if badgeCount > 0}{' · '}{m('mapBrowse.filtersOn', { count: badgeCount })}{/if}
				</span>
			</button>
			{#if sheet === 'empty'}
				<div class="state" data-testid="{idPrefix}-empty">
					{#if empty}{@render empty()}{/if}
				</div>
			{:else}
				{#if !listOpen}<p class="hint">{m('mapBrowse.peekHint')}</p>{/if}
				<div class={['list', { collapsed: !listOpen && !results }]} data-testid="{idPrefix}-list">
					{#if list}{@render list()}{/if}
				</div>
			{/if}
		{/if}
	</MapSheet>

	<p class="visually-hidden" aria-live="polite" data-testid="{idPrefix}-announce">{announce}</p>
</div>

<style>
	.map-browse {
		position: relative;
		display: grid;
		grid-template-columns: 1fr;
		height: var(--browse-h);
		min-height: 0;
	}
	/* The bar stands var(--space-sm) in from the pane's edge, and the stack as
	   far under the bar. */
	.map-browse.floating {
		--bar-clear: calc(var(--bar-height) + 2 * var(--space-sm));
	}
	/* The search bar and the sheet grow with the text and the zoom pair does
	   not, so on a small screen at large text the page grows, and scrolls,
	   until the pair fits between them: the bar, the pair (96px), the credit
	   (34px) and the pair's gap over it are the seven tenths the collapsed
	   sheet leaves. */
	@media (max-width: 63.99rem) {
		.map-browse.floating {
			height: max(var(--browse-h), calc((var(--bar-clear) + 96px + 34px + var(--space-md)) / 0.7));
		}
	}
	/* On a screen this short the bar gives up its layer line first: the
	   sheet's peek says it too. */
	@media (max-width: 63.99rem) and (max-height: 19rem) {
		.search .summary {
			display: none;
		}
	}
	.map-pane {
		position: relative;
		min-height: 0;
		border-radius: var(--radius-lg);
		overflow: hidden;
		background: var(--color-bg-secondary);
	}
	/* A grid, not a flex column: AppSearchField's own `flex: 1 1 12rem` is a
	   width basis in the bar's row, and in a column it became a 12rem height. */
	.search {
		flex: 1 1 14rem;
		min-width: 0;
		display: grid;
		gap: 0.1rem;
	}
	.summary {
		margin: 0;
		padding-inline-start: var(--space-xs);
		font-size: 0.8rem;
		font-weight: 600;
		color: var(--color-primary-text);
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.summary.none {
		color: var(--color-text-secondary);
	}
	.facets {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
		margin-top: var(--space-md);
	}
	.map-pane :global(.maplibregl-ctrl-bottom-left),
	.map-pane :global(.maplibregl-ctrl-bottom-right) {
		bottom: var(--sheet-cover, 0px);
	}

	.peek:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}

	/* Phone: the sheet (MapSheet) floats over the map's foot, collapsed to its peek. */
	.list.collapsed {
		display: none;
	}
	.peek {
		display: flex;
		flex-direction: column;
		align-items: flex-start;
		gap: 0.15rem;
		padding: var(--space-xs) 0;
		border: none;
		background: none;
		color: var(--color-text);
		font: inherit;
		text-align: start;
		cursor: pointer;
	}
	.count {
		font-size: 1.05rem;
		font-weight: 700;
	}
	.meta,
	.hint {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.hint {
		margin: 0;
	}
	.state {
		display: flex;
		flex-direction: column;
		align-items: flex-start;
		gap: var(--space-sm);
		padding-block: var(--space-xs);
	}
	.state h2 {
		margin: var(--space-xs) 0 0;
		font-size: 1.1rem;
	}
	.state p {
		margin: 0;
		color: var(--color-text-secondary);
	}
	.note {
		display: flex;
		align-items: flex-start;
		gap: var(--space-sm);
		margin-block: var(--space-xs);
		padding: var(--space-sm);
		border-radius: var(--radius-md);
		background: var(--color-bg-secondary);
	}
	.note p {
		flex: 1;
		margin: 0;
		font-size: 0.9rem;
	}
	.note .close {
		display: grid;
		place-items: center;
		min-width: var(--tap-target-min);
		min-height: var(--tap-target-min);
		margin: calc(-1 * var(--space-sm));
		border: none;
		background: none;
		color: var(--color-text-secondary);
		cursor: pointer;
	}
	.card {
		padding-block-start: var(--space-md);
	}
	.results {
		padding-block: var(--space-xs);
		border-bottom: 1px solid var(--color-border);
	}

	/* Wide: the sheet is a column beside the map, its list always open. It
	   takes the grid's first cell by auto-placement, the map pane the second. */
	@media (min-width: 64rem) {
		.map-browse {
			grid-template-columns: minmax(20rem, 26rem) 1fr;
			gap: var(--space-md);
		}
		.map-pane {
			grid-column: 2;
			grid-row: 1;
			--sheet-cover: 0px;
		}
		.list.collapsed {
			display: block;
		}
		.hint {
			display: none;
		}
		/* Under a header: the search and Filters are a row across both
		   columns, and the list and the map take the row below it. */
		.map-browse.headed {
			grid-template-rows: auto minmax(0, 1fr);
		}
		.map-browse.headed .toolbar {
			grid-column: 1 / -1;
			grid-row: 1;
		}
		.map-browse.headed .map-pane {
			grid-row: 2;
		}
	}
</style>
