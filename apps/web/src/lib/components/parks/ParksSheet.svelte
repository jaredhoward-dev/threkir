<script lang="ts">
	// The parks list sheet (issue #1548): what the map shows, by place. With
	// parks in several states it counts each state, and a state's row lists
	// that state's parks and fits the map to them (issue #1556); inside one
	// state it lists the parks, each opening its page; a spot the reader
	// tapped (parks no zoom parts) lists that spot's parks. On
	// a phone it sits over the foot of the map, half open, and a drag up (or
	// Full list) opens every park as cards; from 64rem it heads the list beside
	// the map.
	import { m } from '#lib/i18n/store.svelte.ts';
	import ListRow from '#lib/components/ListRow.svelte';
	import { regionName } from '#lib/parks/park_courses.ts';
	import { summarisePlaces } from '#lib/parks/park_map.ts';
	import { placeName } from '#lib/parks/place_names.svelte.ts';
	import type { ParkPin } from './ParksMap.svelte';

	/** How far up a drag on the grip opens the full list. */
	const DRAG_OPEN_PX = 32;

	interface Props {
		/** The parks the map shows now. */
		inView: ParkPin[];
		/** The parks of a spot or a state the reader tapped, while the sheet lists them. */
		spot: ParkPin[] | null;
		/** The state `spot` is, when it came from a state's row. */
		spotRegion?: string | null;
		/** False while the map waits for consent: the rows' fits need it. */
		rows: boolean;
		onfit: (regionCode: string) => void;
		onclearspot: () => void;
		onfulllist: () => void;
		height?: number;
	}

	let { inView, spot, spotRegion = null, rows, onfit, onclearspot, onfulllist, height = $bindable(0) }: Props = $props();

	const summary = $derived(summarisePlaces(inView.map((p) => p.regionCode)));
	const where = $derived(spot ? null : summary.place ? placeName(summary.place.level, summary.place.key) : null);
	const byCourses = (list: ParkPin[]) =>
		[...list].sort((a, b) => (b.count ?? 0) - (a.count ?? 0) || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
	const parkRows = $derived(spot ? byCourses(spot) : summary.regions.length === 1 ? byCourses(inView) : []);

	let dragFrom: number | null = null;
</script>

<section class="parks-sheet" aria-labelledby="parks-sheet-title" data-testid="parks-sheet" bind:offsetHeight={height}>
	<!-- The grip is a drag target only; Full list is its keyboard and screen-reader way. -->
	<!-- svelte-ignore a11y_no_static_element_interactions -->
	<div
		class="sheet-grip"
		aria-hidden="true"
		data-testid="parks-sheet-grip"
		onpointerdown={(e) => {
			dragFrom = e.clientY;
			(e.currentTarget as HTMLElement).setPointerCapture?.(e.pointerId);
		}}
		onpointerup={(e) => {
			if (dragFrom !== null && dragFrom - e.clientY >= DRAG_OPEN_PX) onfulllist();
			dragFrom = null;
		}}
		onpointercancel={() => (dragFrom = null)}
	>
		<span class="grip-bar"></span>
	</div>
	<div class="sheet-head">
		<div class="sheet-titles">
			<h2 id="parks-sheet-title" class="sheet-title" data-testid="parks-sheet-title">
				{spot
					? spotRegion
						? m('parks.sheetInPlace', { n: spot.length, place: regionName(spotRegion) })
						: m('parks.sheetHere', { n: spot.length })
					: m('parks.sheetInView', { n: inView.length })}
			</h2>
			{#if where}<span class="sheet-where" data-testid="parks-sheet-place">{where}</span>{/if}
		</div>
		<button type="button" class="btn btn-outline btn-sm full-list" onclick={onfulllist} data-testid="parks-full-list">
			<span class="material-symbols" aria-hidden="true">list</span>
			{m('parks.sheetFullList')}
		</button>
	</div>
	{#if spot}
		<button type="button" class="btn btn-outline btn-sm sheet-back" onclick={onclearspot} data-testid="parks-sheet-all">
			<span class="material-symbols" aria-hidden="true">arrow_back</span>
			{m('parks.sheetAllInView')}
		</button>
	{/if}
	{#if rows || spot}
		<ul class="sheet-rows">
			{#if parkRows.length > 0}
				{#each parkRows as park (park.id)}
					<li>
						<ListRow
							kind="nav"
							title={park.name}
							subtitle={park.count == null ? undefined : m('parks.courseCount', { n: park.count })}
							href={park.href}
							testid="parks-sheet-park"
						/>
					</li>
				{/each}
			{:else}
				{#each summary.regions as region (region.regionCode)}
					<li>
						<ListRow
							kind="nav"
							title={regionName(region.regionCode)}
							subtitle={m('parks.parkCount', { n: region.count })}
							onclick={() => onfit(region.regionCode)}
							testid="parks-sheet-region"
						/>
					</li>
				{/each}
			{/if}
		</ul>
	{/if}
</section>

<style>
	.parks-sheet {
		display: flex;
		flex-direction: column;
		box-sizing: border-box;
		max-height: min(18rem, 45dvh);
		padding: 0 var(--space-md) var(--space-sm);
		border-radius: var(--radius-lg) var(--radius-lg) 0 0;
		background: var(--color-surface);
		box-shadow: var(--shadow-lg);
	}
	.sheet-grip {
		display: flex;
		justify-content: center;
		padding: var(--space-sm) 0 var(--space-xs);
		cursor: grab;
		touch-action: none;
	}
	.grip-bar {
		width: 2.5rem;
		height: 0.3rem;
		border-radius: var(--radius-pill);
		background: var(--color-text-tertiary);
	}
	.sheet-head {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-xs) var(--space-sm);
	}
	.sheet-titles {
		display: flex;
		flex-wrap: wrap;
		align-items: baseline;
		gap: 0 var(--space-sm);
		min-width: 0;
	}
	.sheet-title {
		margin: 0;
		font-size: 1.125rem;
		font-weight: 700;
	}
	.sheet-where {
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}
	.full-list,
	.sheet-back {
		display: inline-flex;
		align-items: center;
		gap: var(--space-xs);
		min-height: var(--tap-target-min);
	}
	.sheet-back {
		align-self: flex-start;
	}
	.sheet-rows {
		list-style: none;
		margin: var(--space-xs) 0 0;
		padding: 0;
		overflow-y: auto;
		overscroll-behavior: contain;
		margin-inline: calc(-1 * var(--space-md));
	}
	.sheet-rows li + li {
		border-top: 1px solid var(--color-border);
	}
	@media (min-width: 64rem) {
		.parks-sheet {
			max-height: 20rem;
			margin-bottom: var(--space-md);
			padding-top: var(--space-sm);
			border: 1px solid var(--color-border);
			border-radius: var(--radius-md);
			box-shadow: none;
		}
		.sheet-grip,
		.full-list {
			display: none;
		}
	}
</style>
