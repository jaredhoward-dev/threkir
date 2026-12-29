<script lang="ts">
	// Whether one connected app may read run titles and notes, on the consent
	// screen and the Connected apps card (issue #1684 P4.1b, decisions § 3551).
	import { tick } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { RUN_NOTES_COPY } from '#lib/oauth/consent.ts';

	let {
		checked,
		disabled = false,
		onchoose,
	}: {
		checked: boolean;
		disabled?: boolean;
		onchoose: (allowed: boolean) => void;
	} = $props();

	const uid = $props.id();
	let input = $state<HTMLInputElement>();

	// The browser ticks the box on a click; it stays only if the caller took the
	// choice, so one that was not saved is not shown as made.
	async function choose() {
		if (!input) return;
		onchoose(input.checked);
		await tick();
		input.checked = checked;
	}
</script>

<label data-testid="connector-run-notes">
	<input
		bind:this={input}
		type="checkbox"
		{checked}
		aria-disabled={disabled}
		onclick={(e) => {
			if (disabled) e.preventDefault();
		}}
		onchange={choose}
		aria-labelledby={`${uid}-label`}
		aria-describedby={`${uid}-hint`}
		data-testid="connector-run-notes-box"
	/>
	<span>
		<span class="name" id={`${uid}-label`}>{m(RUN_NOTES_COPY.label)}</span>
		<span class="hint" id={`${uid}-hint`}>{m(RUN_NOTES_COPY.hint)}</span>
	</span>
</label>

<style>
	label {
		display: flex;
		gap: var(--space-sm);
		align-items: flex-start;
		min-height: 44px;
		cursor: pointer;
	}
	label:has(input[aria-disabled='true']) {
		opacity: 0.6;
		cursor: default;
	}
	label > span {
		display: grid;
	}
	.name {
		font-weight: 600;
	}
	.hint {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
</style>
