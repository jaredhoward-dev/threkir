<script lang="ts">
	// Reads the park collections a list of challenges is limited to, so a row
	// can name its own, and says so with Retry when the read failed (decisions
	// § 3485). `collections` stays null until an answer.
	import { untrack } from 'svelte';
	import { fetchParkCollections } from '#lib/core/data.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { anyCollectionScoped, type CollectionRef } from '#lib/social/challenge_collection.ts';
	import type { ChallengeWithMeta } from '#lib/types.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { readWithin } from '#lib/util/read_within.ts';

	interface Props {
		challenges: readonly ChallengeWithMeta[];
		collections: CollectionRef[] | null;
		/// Where focus goes once a Retry has brought the collections.
		after: string;
	}
	let { challenges, collections = $bindable(), after }: Props = $props();

	/// Nothing is read, and no failure shown, until a challenge has a collection.
	const wanted = $derived(anyCollectionScoped(challenges));
	let failed = $state(false);
	let reading = false;

	async function read(): Promise<void> {
		if (reading) return;
		reading = true;
		failed = false;
		try {
			collections = await readWithin(fetchParkCollections());
		} catch (e) {
			console.error('challenge list: park collections read failed', e);
			failed = true;
		} finally {
			reading = false;
		}
	}

	$effect(() => {
		if (wanted) untrack(() => collections === null && void read());
	});
</script>

{#if wanted && failed}
	<div class="collections-unread" role="alert" data-testid="challenge-collections-unread">
		<span>{m('challenges.collectionNamesUnread')}</span>
		<button
			type="button"
			class="btn btn-outline btn-sm"
			onclick={handsFocus(read, ['[data-testid="challenge-collections-unread"] button', after])}
		>
			{m('races.retry')}
		</button>
	</div>
{/if}

<style>
	.collections-unread {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		color: var(--color-danger-text);
		font-size: 0.9rem;
	}
</style>
