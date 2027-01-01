<script lang="ts">
	import { tick } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';

	// The one control column every map draws (decisions § 2881, § 2887): the
	// zoom pair, and when the page has somewhere to take the reader, a round
	// button under it. It sits on the map's trailing edge above whatever the
	// page's sheet covers (`--sheet-cover`, set by the sheet's owner) and above
	// MapLibre's bottom-right credit (`--credit-clear`, 0 where the host moved
	// the credit), so MapLibre's own NavigationControl is never added beside it.
	// That bottom seat is the only one (issue #1631 rule 7): a map whose foot
	// something floats over keeps its foot clear instead.
	//
	// `.seat` is the map a reader can see: above those two and below whatever
	// floats on the map's top edge (`--bar-clear`, set by the bar's owner).
	// Where it is shorter than the column the buttons stand side by side, and
	// where it is too narrow for that Whole course goes first, then locate
	// (decisions § 3666, § 3673). Where it is shorter than the zoom pair, the
	// last to go, nothing is drawn: a raised sheet has the map.
	let {
		idPrefix,
		onzoom,
		onlocate,
		locating = false,
		locateLabel,
		holdLocateSeat = false,
		onwhole,
		wholeLabel,
		wholeIcon = 'zoom_out_map',
		wholeShown = false,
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
		/// Keep the round button's seat when `onlocate` is absent, so the zoom pair never moves when it comes and goes.
		holdLocateSeat?: boolean;
		/// Back to the framed view (Whole course, Show everyone): a round
		/// button at the top of the stack, so it moves nothing when it comes
		/// and goes (issue #1631 rule 3). Absent, the map frames nothing.
		onwhole?: () => void;
		wholeLabel?: string;
		/// The glyph when the frame is one moving point (a runner), not an extent.
		wholeIcon?: string;
		/// Shown once the reader has moved the map away from its frame.
		wholeShown?: boolean;
	} = $props();

	const locateName = $derived(locateLabel ?? m('mapBrowse.locate'));

	// The credit's real height, so the gap above it is the same on every map
	// (rule 7): MapLibre's compact credit opens on a narrow map, wraps to two
	// or three lines, and closes on the first drag, so no constant clears it.
	// Absent (a host that moved the credit), `--credit-clear` stands.
	let seat = $state<HTMLDivElement | null>(null);
	let zoom = $state<HTMLDivElement | null>(null);
	let fits = $state(true);
	// The button with the keyboard's focus. A browser drops focus from a
	// button that is hidden, before or after we hear of it, so it is kept
	// until focus leaves a button that is still there.
	let held: HTMLElement | null = null;
	const shown = (el: HTMLElement) => el.checkVisibility({ visibilityProperty: true });

	/// A button the map has no room for any more hands its focus to the zoom
	/// pair, and the pair to the map, which takes the arrow, + and - keys.
	function handOn() {
		if (!held || shown(held)) return;
		const at = document.activeElement;
		if (at !== held && at !== null && at !== document.body) return;
		held = null;
		const next = fits ? zoom?.querySelector('button') : seat?.parentElement?.querySelector<HTMLElement>('.maplibregl-canvas');
		next?.focus({ preventScroll: true });
	}

	$effect(() => {
		const [box, pair] = [seat, zoom];
		if (!box || !pair || typeof ResizeObserver === 'undefined') return;
		const sized = new ResizeObserver(() => {
			fits = box.clientHeight >= pair.offsetHeight;
			void tick().then(handOn);
		});
		sized.observe(box);
		sized.observe(pair);
		return () => sized.disconnect();
	});

	let creditClear = $state<number | null>(null);
	$effect(() => {
		const host = seat?.parentElement;
		if (!host || typeof ResizeObserver === 'undefined') return;
		let sized: ResizeObserver | null = null;
		const measure = (credit: HTMLElement) => {
			creditClear = credit.offsetHeight + (parseFloat(getComputedStyle(credit).marginBottom) || 0);
		};
		const find = () => {
			const credit = host.querySelector<HTMLElement>('.maplibregl-ctrl-bottom-right .maplibregl-ctrl-attrib');
			if (!credit || sized) return;
			sized = new ResizeObserver(() => measure(credit));
			sized.observe(credit);
			measure(credit);
			added.disconnect();
		};
		const added = new MutationObserver(find);
		added.observe(host, { childList: true, subtree: true });
		find();
		return () => {
			added.disconnect();
			sized?.disconnect();
		};
	});
</script>

<div class="seat" bind:this={seat} style:--credit-clear={creditClear === null ? undefined : `${creditClear}px`}>
<div
	class={['controls', { crowded: !fits }]}
	onfocusin={(e) => (held = e.target as HTMLElement)}
	onfocusout={() => {
		if (held && shown(held)) held = null;
	}}
	data-testid="{idPrefix}-controls"
>
	{#if onwhole && wholeShown}
		<button
			type="button"
			class="round"
			aria-label={wholeLabel}
			title={wholeLabel}
			onclick={onwhole}
			data-testid="{idPrefix}-whole"
		>
			<span class="material-symbols" aria-hidden="true">{wholeIcon}</span>
		</button>
	{/if}
	<div class="zoom" bind:this={zoom}>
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
			class={['locate', { busy: locating }]}
			aria-label={locateName}
			aria-busy={locating}
			aria-disabled={locating}
			title={locateName}
			onclick={() => (locating ? undefined : onlocate?.())}
			data-testid="{idPrefix}-locate"
		>
			<span class="material-symbols" aria-hidden="true">near_me</span>
		</button>
	{:else if holdLocateSeat}
		<div class="locate held" aria-hidden="true"></div>
	{/if}
</div>
</div>

<style>
	.seat {
		/* Declared here as the owner's value so the token guard sees a
		   declaration; the sheet's owner sets it on an ancestor. */
		--sheet-cover: inherit;
		--credit-clear: inherit;
		--bar-clear: inherit;
		--seat-foot: calc(var(--sheet-cover, 0px) + var(--credit-clear, 2.25rem) + var(--space-md));
		position: absolute;
		inset-inline: var(--space-md);
		inset-block-end: var(--seat-foot);
		height: calc(100% - var(--seat-foot) - var(--bar-clear, var(--space-xs)));
		container-type: size;
		z-index: 2;
		display: flex;
		align-items: flex-end;
		justify-content: flex-end;
		pointer-events: none;
	}
	.controls {
		display: flex;
		/* From the foot up, so on a short map it is the button at the top,
		   Whole course, that steps to a second column and no other moves. */
		flex-flow: column-reverse wrap-reverse;
		max-height: 100%;
		align-items: center;
		gap: var(--space-sm);
	}
	.controls > * {
		flex-shrink: 0;
		pointer-events: auto;
	}
	.zoom {
		order: 2;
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
		width: 52px;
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
		order: 1;
	}
	.round {
		order: 3;
	}
	/* As the zoom pair's height is, in px: a finger and a map do not grow
	   with the text, and at 200 % the stack was taller than a phone's map. */
	.locate,
	.round {
		display: grid;
		place-items: center;
		width: 52px;
		height: 52px;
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
	.locate.held {
		visibility: hidden;
	}
	.locate:focus-visible,
	.round:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}

	/* The buttons are 52, 96 and 52 px tall and 52 px wide, a gap apart. The
	   zoom pair is the one with no other single-pointer way, so it stays. */
	@container (max-height: calc(199px + 1rem)) and (max-width: calc(103px + 0.5rem)) {
		.round {
			display: none;
		}
	}
	@container (max-height: calc(147px + 0.5rem)) and (max-width: calc(155px + 1rem)) {
		.round {
			display: none;
		}
	}
	@container (max-height: calc(147px + 0.5rem)) and (max-width: calc(103px + 0.5rem)) {
		.locate {
			display: none;
		}
	}
	/* Hidden, not removed: the pair keeps the height it is measured by. */
	.controls.crowded {
		visibility: hidden;
	}

	@media (min-width: 64rem) {
		.seat {
			--seat-foot: calc(var(--sheet-cover, 0px) + var(--credit-clear, 2.25rem) + var(--space-xl));
		}
	}
</style>
