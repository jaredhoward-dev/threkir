<script lang="ts" module>
	import { auth } from '#lib/stores/auth.svelte.ts';

	/// supabase-js answers a failed refresh from memory for a minute, so asking
	/// again in place would do nothing. Loading the page again asks at once, and
	/// nothing here can be lost by it. Offline, that would lose the page itself.
	export async function askSignInAgain() {
		if (navigator.onLine) {
			location.reload();
			return;
		}
		await auth.refreshSession();
	}
</script>

<script lang="ts">
	import { page } from '$app/state';
	import { signInUrl } from '#lib/core/post_auth_route.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	/// Stands in for a page that needs a sign-in while the stored one cannot be
	/// refreshed (decisions § 3506). With `missing`, a note inside a page open to
	/// visitors, naming what of the runner's own it could not load.
	let { signInHref, missing }: { signInHref?: string; missing?: string } = $props();

	const href = $derived(signInHref ?? signInUrl(page.url.pathname + page.url.search));

	let retrying = $state(false);

	async function retry() {
		if (retrying) return;
		retrying = true;
		try {
			await askSignInAgain();
		} finally {
			retrying = false;
		}
	}
</script>

{#snippet actions()}
	<div class="actions">
		<button type="button" class="btn btn-primary" aria-disabled={retrying} onclick={handsFocus(retry)}>
			{retrying ? m('shell.loading') : m('coachChat.planEditRetry')}
		</button>
		<a class="btn btn-outline" {href}>{m('login.signIn')}</a>
	</div>
{/snippet}

{#if missing}
	<div class="parts" data-testid="sign-in-unread-parts">
		<p role="alert">{missing} {m('shell.signInUnreadBody')}</p>
		{@render actions()}
	</div>
{:else}
	<main id="main-content" class="sign-in-unread" data-testid="sign-in-unread">
		<h1>{m('shell.signInUnreadTitle')}</h1>
		<p role="alert">{m('shell.signInUnreadBody')}</p>
		{@render actions()}
	</main>
{/if}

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

	.parts {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm) var(--space-md);
		margin: var(--space-md) 0;
	}

	.parts p {
		flex: 1 1 18rem;
		margin: 0;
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
