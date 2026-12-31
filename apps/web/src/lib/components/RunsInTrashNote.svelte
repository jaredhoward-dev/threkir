<script lang="ts">
	/// Said by an import or a restored backup about the runs it did not add,
	/// because the runner deleted them and can still restore them (decisions
	/// § 3237).
	import { m } from '#lib/i18n/store.svelte.ts';

	let { count }: { count: number } = $props();
</script>

<div class="live-region" role="status">
	{#if count > 0}
		<p class="runs-in-trash" data-testid="runs-in-trash">
			{m('recentlyDeleted.runsNotAdded', { count })}
			<a href="/settings/account/deleted">{m('recentlyDeleted.title')}</a>
		</p>
	{/if}
</div>

<style>
	.runs-in-trash {
		margin: var(--space-sm) 0 0;
		font-size: 0.85rem;
		line-height: 1.5;
	}
	a {
		display: inline-block;
		padding: 0.35rem 0;
	}
</style>
