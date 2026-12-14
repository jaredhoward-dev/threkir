<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';

	// The one control column every map draws (decisions § 2881, § 2887): the
	// zoom pair, and when the page has somewhere to take the reader, a round
	// button under it. It sits on the map's trailing edge above whatever the
	// page's sheet covers (`--sheet-cover`, set by the sheet's owner) and above
	// MapLibre's bottom-right credit (`--credit-clear`, 0 where the host moved
	// the credit), so MapLibre's own NavigationControl is never added beside it.
	let {
		idPrefix,
		onzoom,
		onlocate,
		locating = false,
		locateLabel,
		edge = 'bottom',
		holdLocateSeat = false,
	}: {
		/// Names every part for tests: `<prefix>-controls`, `-zoom-in`, `-zoom-out`, `-locate`.
		idPrefix: string;
		/// One zoom step: +1 in, -1 out, with the press, which `zoomStep`
		/// hands MapLibre so the move counts as the reader's. The buttons are
		/// the single-pointer way to zoom (WCAG 2.5.7) a mouse or trackpad
		/// reader expects.
		onzoom: (delta: 1 | -1, press: MouseEvent) => void;
		/// Absent, the stack is the zoom pair alone.
		onlocate?: () => void;
		locating?: boolean;
		/// What the round button does when it is not the reader's own location.
		locateLabel?: string;
		/// `top` for a map whose foot something else floats over (the park page's course preview).
		edge?: 'bottom' | 'top';
		/// Keep the round button's seat when `onlocate` is absent, so the zoom pair never moves when it comes and goes.
		holdLocateSeat?: boolean;
	} = $props();

	const locateName = $derived(locateLabel ?? m('mapBrowse.locate'));
</script>

<div class="controls" class:top={edge === 'top'} data-testid="{idPrefix}-controls">
	<div class="zoom">
		<button
			type="button"
			aria-label={m('mapBrowse.zoomIn')}
			title={m('mapBrowse.zoomIn')}
			onclick={(e) => onzoom(1, e)}
			data-testid="{idPrefix}-zoom-in"
		>
			<span class="material-symbols" aria-hidden="true">add</span>
		</button>
		<button
			type="button"
			aria-label={m('mapBrowse.zoomOut')}
			title={m('mapBrowse.zoomOut')}
			onclick={(e) => onzoom(-1, e)}
			data-testid="{idPrefix}-zoom-out"
		>
			<span class="material-symbols" aria-hidden="true">remove</span>
		</button>
	</div>
	{#if onlocate}
		<button
			type="button"
			class="locate"
			class:busy={locating}
			aria-label={locateName}
			aria-busy={locating}
			disabled={locating}
			title={locateName}
			onclick={onlocate}
			data-testid="{idPrefix}-locate"
		>
			<span class="material-symbols" aria-hidden="true">near_me</span>
		</button>
	{:else if holdLocateSeat}
		<div class="locate seat" aria-hidden="true"></div>
	{/if}
</div>

<style>
	.controls {
		/* Declared here as the owner's value so the token guard sees a
		   declaration; the sheet's owner sets it on an ancestor. */
		--sheet-cover: inherit;
		--credit-clear: inherit;
		position: absolute;
		inset-inline-end: var(--space-md);
		inset-block-end: calc(var(--sheet-cover, 0px) + var(--credit-clear, 2.25rem) + var(--space-md));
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
	.zoom button:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: -3px;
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
	.locate.busy .material-symbols {
		opacity: 0.5;
	}
	.locate.seat {
		visibility: hidden;
	}
	.controls.top {
		inset-block-end: auto;
		inset-block-start: var(--space-md);
	}
	.locate:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}

	@media (min-width: 64rem) {
		.controls {
			inset-block-end: calc(var(--sheet-cover, 0px) + var(--credit-clear, 2.25rem) + var(--space-xl));
		}
		.controls.top {
			inset-block-end: auto;
		}
	}
</style>
