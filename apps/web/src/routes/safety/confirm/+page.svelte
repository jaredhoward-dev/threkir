<script lang="ts">
	import { onMount } from 'svelte';
	import { page } from '$app/state';
	import { confirmSafetyContactByToken } from '#lib/core/data.ts';
	import { m } from '#lib/i18n/store.svelte.ts';

	/// `unread`: the answer never arrived, so the contact may or may not be
	/// confirmed. Never `failure`, which calls a working link dead.
	type Phase = 'prompt' | 'working' | 'success' | 'failure' | 'unread' | 'missing';
	// The anon token flow can't read whether the owner stored a phone, so we
	// always offer the opt-in and let the RPC force it null when there's no
	// number on file.
	const token = page.url.searchParams.get('token');
	let phase = $state<Phase>(token ? 'prompt' : 'missing');
	let smsOptIn = $state(false);
	// The page is prerendered, so the prompt (and its controls) exist in the
	// static HTML before Svelte wires onclick / bind:checked. Gate both on
	// mount: a pre-hydration click would otherwise be silently dropped and a
	// pre-hydration tick would not reach smsOptIn.
	let hydrated = $state(false);
	onMount(() => {
		hydrated = true;
	});

	async function confirm() {
		if (!token) return;
		phase = 'working';
		try {
			phase = (await confirmSafetyContactByToken(token, smsOptIn)) ? 'success' : 'failure';
		} catch (e) {
			console.error('[safety] confirm by link failed', e);
			// The server refuses a token that is not one (a link cut short by a
			// mail app); asking again cannot help.
			phase = (e as { code?: string }).code === '22P02' ? 'failure' : 'unread';
		}
	}

	const message = $derived(
		phase === 'prompt'
			? m('safetyConfirm.prompt')
			: phase === 'working'
				? m('safetyConfirm.working')
				: phase === 'success'
					? m('safetyConfirm.success')
					: phase === 'missing'
						? m('safetyConfirm.missingToken')
						: phase === 'unread'
							? m('safetyConfirm.unread')
							: m('safetyConfirm.failure'),
	);
</script>

<svelte:head>
	<title>{m('safetyConfirm.title')}</title>
</svelte:head>

<main class="confirm-card" id="main-content">
	<div class="card" data-testid="safety-confirm-card" data-state={phase}>
		<h1>{m('safetyConfirm.title')}</h1>
		<p role="status" class={{ ok: phase === 'success', bad: phase === 'failure' || phase === 'unread' || phase === 'missing' }}>
			{message}
		</p>
		{#if phase === 'prompt' || phase === 'unread'}
			<label class="sms-opt">
				<input
					type="checkbox"
					bind:checked={smsOptIn}
					disabled={!hydrated || phase === 'unread'}
					data-testid="safety-confirm-sms"
				/>
				<span>{m('safety.confirmSmsLabel')}</span>
			</label>
			<button
				class="btn-primary"
				onclick={confirm}
				disabled={!hydrated}
				data-testid="safety-confirm-button"
			>
				{m('safetyConfirm.confirmButton')}
			</button>
		{:else if phase !== 'working'}
			<a class="btn-primary" href="/">{m('safetyConfirm.home')}</a>
		{/if}
	</div>
</main>

<style>
	.confirm-card {
		min-height: 100vh;
		display: flex;
		align-items: center;
		justify-content: center;
		padding: 1.5rem;
		background: var(--color-bg);
	}
	.card {
		max-width: 440px;
		width: 100%;
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: 14px;
		padding: 2rem;
		box-shadow: var(--shadow-sm);
		text-align: center;
		color: var(--color-text);
	}
	h1 {
		margin: 0 0 1rem;
		font-size: 1.4rem;
	}
	p {
		margin: 0 0 1.5rem;
		line-height: 1.5;
		color: var(--color-text);
	}
	p.ok {
		color: var(--color-primary-text);
	}
	p.bad {
		color: var(--color-danger-text);
	}
	.sms-opt {
		display: inline-flex;
		align-items: center;
		gap: 0.5rem;
		justify-content: center;
		margin: 0 0 1.25rem;
		font-size: 0.92rem;
		color: var(--color-text);
		cursor: pointer;
	}
</style>
