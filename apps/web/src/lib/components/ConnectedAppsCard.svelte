<script lang="ts">
	// Settings → Integrations: the OAuth clients the runner has let use their
	// training, from Supabase Auth's own grant list (issue #1650, decisions
	// § 3032), one row per app (issue #1672 N4). Removing one is not reversible
	// from here (the client has to run its sign-in again), so it confirms
	// rather than offering undo.
	import { onMount } from 'svelte';
	import { supabase } from '#lib/core/supabase.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import ConnectedAppAccess from '#lib/components/ConnectedAppAccess.svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { groupConnectedApps, listConnectedApps, revokeConnectedAppGroup, type ConnectedApp } from '#lib/oauth/consent.ts';

	let loading = $state(true);
	let loadFailed = $state(false);
	let apps = $state<ConnectedApp[]>([]);
	let confirming = $state<ConnectedApp | null>(null);
	let revoking = $state<string | null>(null);
	let actionError = $state<string | null>(null);

	async function load() {
		loading = true;
		loadFailed = false;
		try {
			apps = groupConnectedApps(await listConnectedApps(supabase));
		} catch (e) {
			console.error('connected apps: load failed', e);
			loadFailed = true;
		} finally {
			loading = false;
		}
	}

	onMount(load);

	function grantedOn(iso: string): string {
		const d = new Date(iso);
		if (Number.isNaN(d.getTime())) return iso;
		return d.toLocaleDateString(activeFormatLocale(), { year: 'numeric', month: 'short', day: 'numeric' });
	}

	async function revoke() {
		const app = confirming;
		confirming = null;
		if (!app || revoking) return;
		revoking = app.name;
		actionError = null;
		try {
			const { revoked, error } = await revokeConnectedAppGroup(supabase, app.clientIds);
			const left = app.clientIds.filter((id) => !revoked.includes(id));
			apps = left.length === 0
				? apps.filter((a) => a !== app)
				: apps.map((a) => (a === app ? { ...a, clientIds: left } : a));
			if (error) {
				console.error('connected apps: revoke failed', error);
				actionError = m('connectedApps.revokeFailed');
			} else {
				showToast(m('connectedApps.revoked', { name: app.name }), 'success');
			}
		} finally {
			revoking = null;
		}
	}
</script>

<section class="card" id="connected-apps" data-testid="connected-apps-card">
	<h2>{m('connectedApps.heading')}</h2>
	<p class="section-desc">{m('connectedApps.description')}</p>

	{#if loading}
		<p class="section-hint" role="status">{m('connectedApps.loading')}</p>
	{:else if loadFailed}
		<p class="error" role="alert" data-testid="connected-apps-load-error">{m('connectedApps.loadFailed')}</p>
		<button type="button" class="btn btn-outline btn-sm" onclick={load}>{m('connectedApps.retry')}</button>
	{:else if apps.length === 0}
		<p class="section-hint" data-testid="connected-apps-empty">{m('connectedApps.empty')}</p>
	{:else}
		<ul class="apps" data-testid="connected-apps-list">
			{#each apps as app (app.name)}
				<li class="app" data-testid="connected-app-row">
					<div class="info">
						<span class="name">{app.name}</span>
						<span class="meta">{m('connectedApps.grantedOn', { date: grantedOn(app.latestGrantedAt) })}</span>
						{#if app.clientIds.length > 1}
							<span class="meta" data-testid="connected-app-connections">{m('connectedApps.connections', { count: app.clientIds.length })}</span>
						{/if}
					</div>
					<button
						type="button"
						class="btn btn-outline btn-sm danger"
						onclick={() => (confirming = app)}
						disabled={revoking !== null}
						aria-busy={revoking === app.name}
						data-testid="connected-app-revoke"
					>
						{m('connectedApps.revoke')}
					</button>
				</li>
			{/each}
		</ul>
		<details class="access" data-testid="connected-apps-access">
			<summary>{m('connectedApps.accessHeading')}</summary>
			<ConnectedAppAccess />
		</details>
	{/if}

	{#if actionError}
		<p class="error" role="alert" data-testid="connected-apps-error">{actionError}</p>
	{/if}
</section>

<ConfirmDialog
	open={confirming !== null}
	title={confirming ? m('connectedApps.revokeTitle', { name: confirming.name }) : ''}
	message={confirming ? m('connectedApps.revokeMessage', { name: confirming.name }) : ''}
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
	.access {
		margin-top: var(--space-sm);
		font-size: 0.9rem;
	}
	.access summary {
		cursor: pointer;
		font-weight: 600;
		padding: var(--space-xs) 0;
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
