<!--
	An icon button drawn over a photo: a dark scrim disc around a white glyph,
	inside the full --tap-target-min box. The run, route and club photo tiles
	each hand-built a 1.85rem (29.6 px) .icon-btn with delete 4 px from edit,
	under the 44 px bar the tap-target sweeps hold an icon button to (#1374
	A11Y-6, the web half). The twin is ui_kit's OverlayIconButton.

	The disc is the box's content area (background-clip), so the disc keeps its
	look while the target is the whole box, and two buttons side by side need
	no gap. The scrim is the mobile twin's 70 % black: over a white photo the
	glyph is 8.45:1, where the old 55 % scrim gave 4.74:1.
-->
<script lang="ts">
	interface Props {
		icon: string;
		/** Already localized; the accessible name and the hover title. */
		label: string;
		onclick: (event: MouseEvent) => void;
	}

	let { icon, label, onclick }: Props = $props();
</script>

<button type="button" class="overlay-icon-btn" aria-label={label} title={label} {onclick}>
	<span class="material-symbols" aria-hidden="true">{icon}</span>
</button>

<style>
	.overlay-icon-btn {
		display: inline-grid;
		place-items: center;
		box-sizing: border-box;
		inline-size: var(--tap-target-min);
		block-size: var(--tap-target-min);
		padding: 6px;
		border: none;
		border-radius: 50%;
		background: rgba(0, 0, 0, 0.7);
		background-clip: content-box;
		color: #fff;
		cursor: pointer;
	}

	.overlay-icon-btn:hover {
		background-color: rgba(0, 0, 0, 0.85);
	}

	.overlay-icon-btn:focus-visible {
		outline: 2px solid #fff;
		outline-offset: -4px;
	}

	.overlay-icon-btn .material-symbols {
		font-size: 1.25rem;
	}
</style>
