<script lang="ts">
	import type { Snippet } from 'svelte';
	import { onMount } from 'svelte';
	import FilterBar from './FilterBar.svelte';
	import AppSearchField from './AppSearchField.svelte';
	import MapLayersSection, { type MapLayerOption } from './MapLayersSection.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { layerSummary, type MapLayerId, type SheetState } from '#lib/explore/map_browse.ts';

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
		onretry?: () => void;
		/// The every-layer-off note's button: back to the page's defaults.
		resetLabel: string;
		onresetlayers: () => void;
		onlocate: () => void;
		/// One zoom step: +1 in, -1 out. The buttons are the single-pointer
		/// way to zoom (WCAG 2.5.7) a mouse or trackpad reader expects.
		onzoom: (delta: 1 | -1) => void;
		locating?: boolean;
		/// A note from the page (a refused location) shown at the sheet's top.
		note?: string | null;
		/// A button beside the note (Try again after a failed read).
		noteAction?: { label: string; run: () => void } | null;
		ondismissnote?: () => void;
		announce: string;
	} = $props();

	const summary = $derived(
		layerSummary(
			on,
			(id) => layers.find((l) => l.id === id)?.label ?? id,
			m('mapBrowse.nothingShown'),
		),
	);

	let root: HTMLDivElement | undefined = $state();
	let height = $state(560);
	// How far the sheet covers the map's foot, so the locate button and the
	// basemap credit stand above it rather than under it.
	let sheetHeight = $state(0);

	onMount(() => {
		const measure = () => {
			if (!root) return;
			const top = root.getBoundingClientRect().top + window.scrollY;
			height = Math.max(420, window.innerHeight - top - 16);
		};
		measure();
		window.addEventListener('resize', measure);
		return () => window.removeEventListener('resize', measure);
	});
</script>

<div class="map-browse" bind:this={root} style:--browse-h="{height}px" style:--sheet-cover="{sheetHeight}px" data-testid={idPrefix}>
	<h1 class="visually-hidden">{heading}</h1>
	<div class="map-pane">
		{@render map()}
		<div class="top">
			<FilterBar
				{idPrefix}
				bind:filtersOpen
				activeFilterCount={badgeCount}
				filtersTitle={m('filterBar.filters')}
			>
				{#snippet search()}
					<div class="search">
						<AppSearchField bind:value={query} label={searchLabel} testid="{idPrefix}-search" />
						<p class="summary" class:none={on.length === 0} data-testid="{idPrefix}-summary">{summary}</p>
					</div>
				{/snippet}
				{#snippet filters()}
					<MapLayersSection {layers} {on} onchange={onlayers} {idPrefix} />
					{#if facets}<div class="editor-form facets">{@render facets()}</div>{/if}
				{/snippet}
			</FilterBar>
		</div>
		<div class="controls" data-testid="{idPrefix}-controls">
			<div class="zoom">
				<button
					type="button"
					aria-label={m('mapBrowse.zoomIn')}
					title={m('mapBrowse.zoomIn')}
					onclick={() => onzoom(1)}
					data-testid="{idPrefix}-zoom-in"
				>
					<span class="material-symbols" aria-hidden="true">add</span>
				</button>
				<button
					type="button"
					aria-label={m('mapBrowse.zoomOut')}
					title={m('mapBrowse.zoomOut')}
					onclick={() => onzoom(-1)}
					data-testid="{idPrefix}-zoom-out"
				>
					<span class="material-symbols" aria-hidden="true">remove</span>
				</button>
			</div>
			<button
				type="button"
				class="locate"
				class:busy={locating}
				aria-label={m('mapBrowse.locate')}
				aria-busy={locating}
				title={m('mapBrowse.locate')}
				onclick={onlocate}
				data-testid="{idPrefix}-locate"
			>
				<span class="material-symbols" aria-hidden="true">near_me</span>
			</button>
		</div>
	</div>

	<section class="sheet" bind:offsetHeight={sheetHeight} class:expanded={listOpen || sheet === 'selected' || !!results} aria-label={heading} data-testid="{idPrefix}-sheet" data-state={sheet}>
		{#if sheet !== 'selected'}
			<button
				type="button"
				class="grip"
				aria-expanded={listOpen}
				aria-label={listOpen ? m('exploreMap.backToMap') : m('mapBrowse.openList')}
				onclick={() => onlist(!listOpen)}
				data-testid="{idPrefix}-sheet-toggle"
			>
				<span class="bar" aria-hidden="true"></span>
			</button>
		{/if}
		{#if note}
			<div class="note" role="status" data-testid="{idPrefix}-note">
				<p>{note}</p>
				{#if noteAction}
					<button type="button" class="btn btn-secondary btn-sm" onclick={noteAction.run} data-testid="{idPrefix}-note-action">
						{noteAction.label}
					</button>
				{/if}
				{#if ondismissnote}
					<button type="button" class="close" aria-label={m('modal.close')} onclick={ondismissnote}>
						<span class="material-symbols" aria-hidden="true">close</span>
					</button>
				{/if}
			</div>
		{/if}
		{#if results && sheet !== 'selected'}
			<div class="results" data-testid="{idPrefix}-results">{@render results()}</div>
		{/if}
		{#if sheet === 'selected' && card}
			<div class="card" data-testid="{idPrefix}-card">{@render card()}</div>
		{:else if sheet === 'nothing'}
			<div class="state" data-testid="{idPrefix}-nothing">
				<h2>{m('mapBrowse.nothingShown')}</h2>
				<p>{m('mapBrowse.nothingHint')}</p>
				<button type="button" class="btn btn-primary" onclick={onresetlayers} data-testid="{idPrefix}-reset-layers">{resetLabel}</button>
			</div>
		{:else if sheet === 'error'}
			<div class="state" role="alert" data-testid="{idPrefix}-error">
				<p>{m('mapBrowse.loadFailed')}</p>
				{#if onretry}
					<button type="button" class="btn btn-secondary" onclick={onretry}>{m('mapBrowse.retry')}</button>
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
				<div class="list" data-testid="{idPrefix}-list">
					{#if list}{@render list()}{/if}
				</div>
			{/if}
		{/if}
	</section>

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
	.map-pane {
		position: relative;
		min-height: 0;
		border-radius: var(--radius-lg);
		overflow: hidden;
		background: var(--color-bg-secondary);
	}
	.top {
		position: absolute;
		inset-block-start: var(--space-sm);
		inset-inline: var(--space-sm);
		/* No z-index: one would make this bar a stacking context, and the
		   Filters sheet FilterBar renders inside it would then sit under the
		   controls, the bottom sheet and the sidebar instead of over the page.
		   Coming after the map in the document already paints it above. */
		padding: var(--space-xs) var(--space-sm);
		border-radius: var(--radius-xl);
		background: var(--color-surface);
		box-shadow: var(--shadow-lg);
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
		color: var(--color-primary);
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
	.controls {
		position: absolute;
		inset-inline-end: var(--space-md);
		inset-block-end: calc(var(--sheet-cover, 0px) + var(--space-md));
		z-index: 2;
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: var(--space-sm);
	}
	.zoom {
		display: flex;
		flex-direction: column;
		border-radius: var(--radius-xl);
		background: var(--color-surface);
		box-shadow: var(--shadow-lg);
		overflow: hidden;
	}
	.zoom button {
		display: grid;
		place-items: center;
		width: 3.25rem;
		height: var(--tap-target-min);
		border: none;
		background: none;
		color: var(--color-text);
		cursor: pointer;
	}
	.zoom button + button {
		border-top: 1px solid var(--color-border);
	}
	.locate {
		display: grid;
		place-items: center;
		width: 3.25rem;
		height: 3.25rem;
		border: none;
		border-radius: 50%;
		background: var(--color-surface);
		color: var(--color-text);
		box-shadow: var(--shadow-lg);
		cursor: pointer;
	}
	.map-pane :global(.maplibregl-ctrl-bottom-left),
	.map-pane :global(.maplibregl-ctrl-bottom-right) {
		bottom: var(--sheet-cover, 0px);
	}
	.zoom button:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: -3px;
	}
	.locate.busy .material-symbols {
		opacity: 0.5;
	}
	.locate:focus-visible,
	.grip:focus-visible,
	.peek:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}

	/* Phone: the sheet floats over the map's foot, collapsed to its peek. */
	.sheet {
		position: absolute;
		inset-inline: 0;
		inset-block-end: 0;
		z-index: 3;
		max-height: 30%;
		display: flex;
		flex-direction: column;
		padding: 0 var(--space-md) var(--space-md);
		border-radius: var(--radius-xl) var(--radius-xl) 0 0;
		background: var(--color-surface);
		box-shadow: var(--shadow-lg);
		overflow-y: auto;
	}
	.sheet.expanded {
		max-height: 75%;
	}
	.sheet:not(.expanded) .list {
		display: none;
	}
	.grip {
		align-self: center;
		display: grid;
		place-items: center;
		min-width: var(--tap-target-min);
		min-height: 1.75rem;
		border: none;
		background: none;
		cursor: pointer;
	}
	.grip .bar {
		width: 2.5rem;
		height: 0.3rem;
		border-radius: 999px;
		background: var(--color-border);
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

	/* Wide: the sheet is a column beside the map, its list always open. */
	@media (min-width: 64rem) {
		.map-browse {
			grid-template-columns: minmax(20rem, 26rem) 1fr;
			gap: var(--space-md);
		}
		.map-pane {
			grid-column: 2;
			grid-row: 1;
		}
		.sheet {
			position: static;
			grid-column: 1;
			grid-row: 1;
			max-height: none;
			border-radius: var(--radius-lg);
			box-shadow: none;
			border: 1px solid var(--color-border);
		}
		.sheet:not(.expanded) .list {
			display: block;
		}
		.grip,
		.hint {
			display: none;
		}
		.controls {
			inset-block-end: var(--space-xl);
		}
		.map-pane :global(.maplibregl-ctrl-bottom-left),
		.map-pane :global(.maplibregl-ctrl-bottom-right) {
			bottom: 0;
		}
	}
</style>
