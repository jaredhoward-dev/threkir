<script lang="ts">
	import { invalidateAll } from '$app/navigation';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	// A share page whose row could not be read. It says nothing about whether
	// the thing exists, because the page does not know.
	let retrying = $state(false);
	async function retry() {
		if (retrying) return;
		retrying = true;
		try {
			await invalidateAll();
		} finally {
			retrying = false;
		}
	}
</script>

<main class="content" id="main-content">
	<div class="card" role="alert" data-testid="share-unread">
		<h1>{m('shareUnread.title')}</h1>
		<p>{m('segmentDetail.loadFailedBody')}</p>
		<button
			type="button"
			class="btn btn-primary"
			onclick={handsFocus(retry, ['[data-testid="share-unread"] button', '.share-page h1'])}
			aria-disabled={retrying}
			aria-busy={retrying}>{m('profile.retry')}</button
		>
	</div>
</main>

<style>
	.content {
		max-width: 48rem;
		margin: 0 auto;
		width: 100%;
		padding: var(--space-md);
	}
	.card {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-xl) var(--space-lg);
		margin-top: var(--space-xl);
		text-align: center;
	}
	h1 {
		font-size: 1.4rem;
		font-weight: 700;
		margin: 0 0 var(--space-sm);
	}
	p {
		font-size: 0.9rem;
		color: var(--color-text-secondary);
		max-width: 28rem;
		margin: 0 auto var(--space-lg);
		line-height: 1.5;
	}
</style>
