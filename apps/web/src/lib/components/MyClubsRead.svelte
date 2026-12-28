<script lang="ts">
	// Reads the runner's clubs for a page that shows something only to a club's
	// admin, and says so with Retry when the read failed (decisions § 3461).
	// `clubs` stays null until an answer: null is "not known", [] is "none".
	import { untrack } from 'svelte';
	import { fetchMyClubsWithError } from '#lib/core/data.ts';
	import { dbError } from '#lib/core/supabase_error.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { ClubWithMeta } from '#lib/types.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	interface Props {
		clubs: ClubWithMeta[] | null;
		failed?: boolean;
		/// Whether the page has anything that depends on the clubs. Nothing is
		/// read, and no failure shown, until it does.
		wanted?: boolean;
		/// What the failure hides, when it is not a club admin's controls.
		message?: string;
		/// Where focus goes once a Retry has brought the clubs.
		after?: string;
	}
	let {
		clubs = $bindable(),
		failed = $bindable(false),
		wanted = true,
		message,
		after = '#main-content h1',
	}: Props = $props();

	let reading = false;

	async function read(): Promise<void> {
		if (reading) return;
		reading = true;
		failed = false;
		try {
			const answer = await fetchMyClubsWithError();
			if (answer.error) throw dbError(answer.error);
			clubs = answer.clubs;
		} catch (e) {
			console.error('my clubs read failed', e);
			failed = true;
		} finally {
			reading = false;
		}
	}

	$effect(() => {
		if (wanted) untrack(() => clubs === null && void read());
	});
</script>

{#if wanted && failed}
	<div class="my-clubs-unread" role="alert" data-testid="my-clubs-unread">
		<span>{message ?? m('myClubs.adminUnread')}</span>
		<button
			type="button"
			class="btn btn-outline btn-sm"
			onclick={handsFocus(read, ['[data-testid="my-clubs-unread"] button', after])}
		>
			{m('socialClubs.retry')}
		</button>
	</div>
{/if}

<style>
	.my-clubs-unread {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
		margin-block: var(--space-sm);
		color: var(--color-danger-text);
		font-size: 0.9rem;
	}
</style>
