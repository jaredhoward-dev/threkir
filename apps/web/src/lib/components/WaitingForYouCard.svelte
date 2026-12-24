<script lang="ts">
	// Home's way in to Waiting for you (issue #1684 P3.3, decisions § 3222):
	// drawn only while a connected app's request waits for the runner's answer.
	// A read in flight, a failed one, the switch off and nothing waiting all
	// draw nothing.
	import { onMount } from 'svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { waitingChangeCount } from '#lib/settings/change_requests_api.ts';
	import ListCard from './ListCard.svelte';

	let count = $state<number | null>(null);
	onMount(async () => {
		count = await waitingChangeCount();
	});
</script>

{#if count}
	<ListCard
		href="/settings/account/waiting"
		title={m('waiting.count', { count })}
		subtitle={m('waiting.homeHint')}
		chevron
		dense
		testid="dash-waiting"
	>
		{#snippet leading()}<span class="material-symbols" aria-hidden="true">hourglass_empty</span>{/snippet}
	</ListCard>
{/if}
