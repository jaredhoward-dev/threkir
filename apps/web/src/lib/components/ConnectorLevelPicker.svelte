<script lang="ts">
	// How much one connected app may change, on the consent screen and the
	// Connected apps card (issue #1684 P3.2, decisions § 3216). `value` null is
	// an app whose connections are set differently, so nothing is selected.
	import { tick } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { CONNECTOR_LEVELS, LEVEL_COPY, type ConnectorLevel } from '#lib/oauth/consent.ts';

	let {
		value,
		legend = m('connectedApps.levelHeading'),
		canEdit = true,
		disabled = false,
		onpick,
	}: {
		value: ConnectorLevel | null;
		legend?: string;
		canEdit?: boolean;
		disabled?: boolean;
		onpick: (level: ConnectorLevel) => void;
	} = $props();

	const uid = $props.id();
	let group = $state<HTMLFieldSetElement>();

	// The browser moves the dot on a click; it stays only if the caller took the
	// level, so a choice still being asked about is not shown as made.
	async function pick(level: ConnectorLevel) {
		onpick(level);
		await tick();
		for (const input of group?.querySelectorAll('input') ?? []) input.checked = input.value === value;
	}
</script>

<fieldset bind:this={group} aria-disabled={disabled} data-testid="connector-level">
	<legend>{legend}</legend>
	{#each CONNECTOR_LEVELS as level (level)}
		<label>
			<input
				type="radio"
				name={`${uid}-level`}
				value={level}
				checked={value === level}
				disabled={level === 'edit' && !canEdit}
				onclick={(e) => {
					if (disabled) e.preventDefault();
				}}
				onchange={() => pick(level)}
				aria-labelledby={`${uid}-${level}-label`}
				aria-describedby={`${uid}-${level}-hint`}
				data-testid={`connector-level-${level}`}
			/>
			<span>
				<span id={`${uid}-${level}-label`}>{m(LEVEL_COPY[level].label)}</span>
				<span class="hint" id={`${uid}-${level}-hint`}>{m(LEVEL_COPY[level].hint)}</span>
			</span>
		</label>
	{/each}
</fieldset>

<style>
	fieldset {
		border: 0;
		margin: 0;
		padding: 0;
		min-width: 0;
		display: grid;
		gap: var(--space-xs);
	}
	fieldset[aria-disabled='true'] {
		opacity: 0.6;
	}
	legend {
		font-weight: 600;
		padding: 0;
		margin-bottom: var(--space-xs);
	}
	label {
		display: flex;
		gap: var(--space-sm);
		align-items: flex-start;
		min-height: 44px;
		cursor: pointer;
	}
	label:has(input:disabled) {
		cursor: default;
	}
	label > span {
		display: grid;
	}
	.hint {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
</style>
