<script lang="ts">
	// Settings → Integrations: the OAuth clients the runner has let read their
	// training, from Supabase Auth's own grant list (issue #1650, decisions
	// § 3032). Removing one is not reversible from here (the client has to run
	// its sign-in again), so it confirms rather than offering undo.
	import { onMount } from 'svelte';
	import type { OAuthGrant } from '@supabase/supabase-js';
	import { supabase } from '#lib/core/supabase.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { listConnectedApps, revokeConnectedApp } from '#lib/oauth/consent.ts';

	let loading = $state(true);
	let loadFailed = $state(false);
	let grants = $state<OAuthGrant[]>([]);
	let confirming = $state<OAuthGrant | null>(null);
	let revoking = $state<string | null>(null);
	let actionError = $state<string | null>(null);

	async function load() {
		loading = true;
		loadFailed = false;
		try {
			grants = await listConnectedApps(supabase);
		} catch (e) {
			console.error('connected apps: load failed', e);
			loadFailed = true;
		} finally {
			loading = false;
		}
	}

	onMount(load);

	const nameOf = (g: OAuthGrant) => g.client.name?.trim() || g.client.id;

	function grantedOn(iso: string): string {
		const d = new Date(iso);
		if (Number.isNaN(d.getTime())) return iso;
		return d.toLocaleDateString(activeFormatLocale(), { year: 'numeric', month: 'short', day: 'numeric' });
	}

	async function revoke() {
		const grant = confirming;
		confirming = null;
		if (!grant || revoking) return;
		revoking = grant.client.id;
		actionError = null;
		try {
			await revokeConnectedApp(supabase, grant.client.id);
			grants = grants.filter((g) => g.client.id !== grant.client.id);
			showToast(m('connectedApps.revoked', { name: nameOf(grant) }), 'success');
		} catch (e) {
			console.error('connected apps: revoke failed', e);
			actionError = m('connectedApps.revokeFailed');
		} finally {
			revoking = null;
		}
	}
</script>

<section class="card" data-testid="connected-apps-card">
	<h2>{m('connectedApps.heading')}</h2>
	<p class="section-desc">{m('connectedApps.description')}</p>

	{#if loading}
		<p class="section-hint" role="status">{m('connectedApps.loading')}</p>
	{:else if loadFailed}
		<p class="error" role="alert" data-testid="connected-apps-load-error">{m('connectedApps.loadFailed')}</p>
		<button type="button" class="btn btn-outline btn-sm" onclick={load}>{m('connectedApps.retry')}</button>
	{:else if grants.length === 0}
		<p class="section-hint" data-testid="connected-apps-empty">{m('connectedApps.empty')}</p>
	{:else}
		<ul class="apps" data-testid="connected-apps-list">
			{#each grants as grant (grant.client.id)}
				<li class="app" data-testid="connected-app-row">
					<div class="info">
						<span class="name">{nameOf(grant)}</span>
						<span class="meta">{m('connectedApps.grantedOn', { date: grantedOn(grant.granted_at) })}</span>
						<span class="meta">{m('connectedApps.access')}</span>
					</div>
					<button
						type="button"
						class="btn btn-outline btn-sm danger"
						onclick={() => (confirming = grant)}
						disabled={revoking !== null}
						aria-busy={revoking === grant.client.id}
						data-testid="connected-app-revoke"
					>
						{m('connectedApps.revoke')}
					</button>
				</li>
			{/each}
		</ul>
	{/if}

	{#if actionError}
		<p class="error" role="alert" data-testid="connected-apps-error">{actionError}</p>
	{/if}
</section>

<ConfirmDialog
	open={confirming !== null}
	title={confirming ? m('connectedApps.revokeTitle', { name: nameOf(confirming) }) : ''}
	message={confirming ? m('connectedApps.revokeMessage', { name: nameOf(confirming) }) : ''}
	confirmLabel={m('connectedApps.revoke')}
	danger
	onconfirm={revoke}
	oncancel={() => (confirming = null)}
	data-testid="connected-app-revoke-confirm"
/>

<style>
	.apps {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.app {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm) var(--space-md);
		padding: var(--space-sm) var(--space-md);
		background: var(--color-bg-tertiary);
		border-radius: var(--radius-md);
	}
	.info {
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		min-width: 0;
		flex: 1 1 14rem;
	}
	.name {
		font-weight: 600;
		overflow-wrap: anywhere;
	}
	.meta {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.danger {
		color: var(--color-danger-text);
		border-color: var(--color-danger-text);
	}
	.error {
		color: var(--color-danger-text);
		font-size: 0.85rem;
		margin: var(--space-sm) 0 0;
	}
</style>
