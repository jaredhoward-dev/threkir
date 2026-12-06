<script lang="ts" module>
	import type { MapLayerId } from '#lib/explore/map_browse.ts';

	export interface MapLayerOption {
		id: MapLayerId;
		label: string;
		note: string;
		colour: string;
	}
</script>

<script lang="ts">
	import ListRow from './ListRow.svelte';
	import SectionHeader from './SectionHeader.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { withLayer } from '#lib/explore/map_browse.ts';

	// The Filters sheet's "Show on the map" section (issue #1558): a switch per
	// layer, its colour as a dot that matches the map, and a one-line note.
	// Each switch applies at once, like the rest of the sheet.

	let {
		layers,
		on,
		onchange,
		idPrefix,
	}: {
		layers: readonly MapLayerOption[];
		on: readonly MapLayerId[];
		onchange: (on: MapLayerId[]) => void;
		idPrefix: string;
	} = $props();
</script>

<section class="map-layers" aria-labelledby="{idPrefix}-layers-heading" data-testid="{idPrefix}-layers">
	<SectionHeader label={m('mapBrowse.showOnMap')} level={3} id="{idPrefix}-layers-heading" />
	{#each layers as layer (layer.id)}
		<div class="layer">
			<span class="dot" style:background={layer.colour} aria-hidden="true"></span>
			<ListRow
				kind="toggle"
				title={layer.label}
				subtitle={layer.note}
				checked={on.includes(layer.id)}
				onchange={(checked) => onchange(withLayer(on, layer.id, checked))}
				testid="{idPrefix}-layer-{layer.id}"
				class="layer-row"
			/>
		</div>
	{/each}
</section>

<style>
	.map-layers {
		display: flex;
		flex-direction: column;
	}
	.layer {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		border-top: 1px solid var(--color-border);
	}
	.layer :global(.layer-row) {
		flex: 1;
		min-width: 0;
	}
	.dot {
		flex: none;
		width: 0.75rem;
		height: 0.75rem;
		border-radius: 50%;
		box-shadow: 0 0 0 1px var(--color-border);
	}
</style>
