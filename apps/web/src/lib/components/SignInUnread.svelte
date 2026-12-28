<script lang="ts">
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	/// Stands in for a page that needs a sign-in while the stored one cannot be
	/// refreshed (decisions § 3506).
	let { signInHref }: { signInHref: string } = $props();

	let retrying = $state(false);

	/// supabase-js answers a failed refresh from memory for a minute, so asking
	/// again in place would do nothing. Loading the page again asks at once, and
	/// nothing here can be lost by it. Offline, that would lose the page itself.
	async function retry() {
		if (retrying) return;
		retrying = true;
		if (navigator.onLine) {
			location.reload();
			return;
		}
		try {
			await auth.refreshSession();
		} finally {
			retrying = false;
		}
	}
</script>

<main id="main-content" class="sign-in-unread" data-testid="sign-in-unread">
	<h1>{m('shell.signInUnreadTitle')}</h1>
	<p role="alert">{m('shell.signInUnreadBody')}</p>
	<div class="actions">
		<button type="button" class="btn btn-primary" aria-disabled={retrying} onclick={handsFocus(retry)}>
			{retrying ? m('shell.loading') : m('coachChat.planEditRetry')}
		</button>
		<a class="btn btn-outline" href={signInHref}>{m('login.signIn')}</a>
	</div>
</main>

<style>
	.sign-in-unread {
		display: flex;
		flex-direction: column;
		align-items: center;
		justify-content: center;
		gap: var(--space-md);
		min-height: 100vh;
		padding: var(--space-lg);
		text-align: center;
	}

	h1 {
		font-size: 1.5rem;
	}

	p {
		max-width: 32rem;
		color: var(--color-text-secondary);
	}

	.actions {
		display: flex;
		flex-wrap: wrap;
		justify-content: center;
		gap: var(--space-sm);
	}
</style>
