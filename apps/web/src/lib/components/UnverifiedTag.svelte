<!--
	The Unverified tag a runner's posted group run carries wherever it is
	listed (issue #1623, decisions § 2982): nobody has checked who posts it,
	and the reader should know that before they turn up.
-->
<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';

	let { testid = 'unverified-tag' }: { testid?: string } = $props();
</script>

<span class="unverified-tag" data-testid={testid}>{m('groupRun.unverified')}</span>

<style>
	.unverified-tag {
		display: inline-block;
		flex: none;
		font-size: 0.72rem;
		font-weight: 600;
		line-height: 1.4;
		padding: 0.1rem 0.45rem;
		border-radius: 999px;
		background: var(--color-fill-subtle);
		color: var(--color-text-secondary);
		white-space: nowrap;
	}
</style>
