<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	let { message, retrying, onretry }: { message: string; retrying: boolean; onretry: () => Promise<void> } = $props();

	function retry() {
		if (retrying) return;
		return onretry();
	}
</script>

<div class="guide-load-failed" role="alert" data-testid="guide-load-error">
	<span>{message}</span>
	<button
		type="button"
		class="btn btn-secondary btn-sm"
		aria-disabled={retrying}
		aria-busy={retrying}
		onclick={handsFocus(retry, ['[data-testid="guide-load-error"] button', '#main-content h1'])}
	>
		{m('learn.retry')}
	</button>
</div>

<style>
	.guide-load-failed {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm) var(--space-md);
		font-size: 0.9rem;
		color: var(--color-text-secondary);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		padding: var(--space-sm) var(--space-md);
		margin: 0 0 var(--space-lg);
	}
</style>
