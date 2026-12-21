<script lang="ts">
	// Settings → Integrations: the OAuth clients the runner has let use their
	// training, from Supabase Auth's own grant list (issue #1650, decisions
	// § 3032), one row per app and where it sends the runner back to, each
	// connection listed and removable on its own (issue #1672). Removing one is
	// not reversible from here (the client has to run its sign-in again), so it
	// confirms rather than offering undo.
	import { onMount } from 'svelte';
	import { supabase } from '#lib/core/supabase.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import {
		groupConnectedApps,
		listConnectedApps,
		loadConnectedAppHosts,
		revokeConnectedAppGroup,
		type AppConnection,
		type ConnectedApp,
	} from '#lib/oauth/consent.ts';

	type Removal = { app: ConnectedApp; only: AppConnection | null };

	let loading = $state(true);
	let loadFailed = $state(false);
	let apps = $state<ConnectedApp[]>([]);
	let confirming = $state<Removal | null>(null);
	let revoking = $state<string | null>(null);
	let actionError = $state<string | null>(null);

	async function load() {
		loading = true;
		loadFailed = false;
		try {
			const [grants, hosts] = await Promise.all([
				listConnectedApps(supabase),
				loadConnectedAppHosts(() => supabase.rpc('my_connected_app_redirects')),
			]);
			apps = groupConnectedApps(grants, hosts);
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
		const removal = confirming;
		confirming = null;
		if (!removal || revoking) return;
		const { app, only } = removal;
		const ids = only ? [only.clientId] : app.connections.map((c) => c.clientId);
		revoking = only ? only.clientId : app.key;
		actionError = null;
		try {
			const { revoked, error } = await revokeConnectedAppGroup(supabase, ids);
			const left = app.connections.filter((c) => !revoked.includes(c.clientId));
			apps = left.length === 0
				? apps.filter((a) => a.key !== app.key)
				: apps.map((a) => (a.key === app.key ? { ...a, connections: left, latestGrantedAt: left[0].grantedAt } : a));
			if (error) {
				console.error('connected apps: revoke failed', error);
				actionError = m('connectedApps.revokeFailed');
			} else {
				showToast(m(only && left.length > 0 ? 'connectedApps.revokedOne' : 'connectedApps.revoked', { name: app.name }), 'success');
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
			{#each apps as app (app.key)}
				<li class="app" data-testid="connected-app-row">
					<div class="head">
						<div class="info">
							<span class="name">{app.name}</span>
							{#if app.host}
								<span class="meta host" data-testid="connected-app-host">{m('connectedApps.host', { host: app.host })}</span>
							{/if}
							<span class="meta">{m('connectedApps.grantedOn', { date: grantedOn(app.latestGrantedAt) })}</span>
							<span class="meta">{m('connectedApps.access')}</span>
						</div>
						<button
							type="button"
							class="btn btn-outline btn-sm danger"
							onclick={() => (confirming = { app, only: null })}
							disabled={revoking !== null}
							aria-busy={revoking === app.key}
							data-testid="connected-app-revoke"
						>
							{app.connections.length > 1 ? m('connectedApps.revokeAll') : m('connectedApps.revoke')}
						</button>
					</div>
					{#if app.connections.length > 1}
						<p class="meta" data-testid="connected-app-connections">{m('connectedApps.connections', { count: app.connections.length })}</p>
						<ul class="connections">
							{#each app.connections as c (c.clientId)}
								<li class="connection" data-testid="connected-app-connection">
									<span class="meta">
										{c.host
											? m('connectedApps.connectionWithHost', { date: grantedOn(c.grantedAt), host: c.host })
											: m('connectedApps.grantedOn', { date: grantedOn(c.grantedAt) })}
									</span>
									<button
										type="button"
										class="btn btn-outline btn-sm danger"
										onclick={() => (confirming = { app, only: c })}
										disabled={revoking !== null}
										aria-busy={revoking === c.clientId}
										aria-label={m('connectedApps.revokeOneLabel', { name: app.name, date: grantedOn(c.grantedAt) })}
										data-testid="connected-app-revoke-one"
									>
										{m('connectedApps.revokeOne')}
									</button>
								</li>
							{/each}
						</ul>
					{/if}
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
	title={confirming ? m('connectedApps.revokeTitle', { name: confirming.app.name }) : ''}
	message={confirming
		? confirming.only && confirming.app.connections.length > 1
			? m('connectedApps.revokeOneMessage', { name: confirming.app.name, date: grantedOn(confirming.only.grantedAt) })
			: m('connectedApps.revokeMessage', { name: confirming.app.name })
		: ''}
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
		flex-direction: column;
		gap: var(--space-xs);
		padding: var(--space-sm) var(--space-md);
		background: var(--color-bg-tertiary);
		border-radius: var(--radius-md);
	}
	.head {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm) var(--space-md);
	}
	.host {
		overflow-wrap: anywhere;
	}
	.connections {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
	}
	.connection {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-2xs) var(--space-sm);
		overflow-wrap: anywhere;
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
