<script lang="ts">
	// Settings → Integrations: the OAuth clients the runner has let use their
	// training, from Supabase Auth's own grant list (issue #1650, decisions
	// § 3032), one row per app (issue #1672 N4). Removing one is not reversible
	// from here (the client has to run its sign-in again), so it confirms
	// rather than offering undo. While levels are switched on, each row also
	// carries how much the app may change (issue #1684 P3.2, decisions § 3216),
	// and, while that choice is switched on, whether it may read run titles and
	// notes (issue #1684 P4.1b, decisions § 3551).
	import { onMount } from 'svelte';
	import { supabase } from '#lib/core/supabase.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import ConnectedAppAccess from '#lib/components/ConnectedAppAccess.svelte';
	import ConnectorLevelPicker from '#lib/components/ConnectorLevelPicker.svelte';
	import ConnectorRunNotesChoice from '#lib/components/ConnectorRunNotesChoice.svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import {
		LEVEL_COPY,
		appLevel,
		appRunNotes,
		groupConnectedApps,
		listConnectedApps,
		readConnectorLevels,
		readConnectorRunNotes,
		revokeConnectedAppGroup,
		setConnectorLevels,
		setConnectorRunNotes,
		type ConnectedApp,
		type ConnectorGrantLevel,
		type ConnectorLevel,
	} from '#lib/oauth/consent.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	let loading = $state(true);
	let loadFailed = $state(false);
	let apps = $state<ConnectedApp[]>([]);
	let confirming = $state<ConnectedApp | null>(null);
	let revoking = $state<string | null>(null);
	let actionError = $state<string | null>(null);
	let levels = $state<ConnectorGrantLevel[] | null>(null);
	let levelsFailed = $state(false);
	let savingLevel = $state<string | null>(null);
	let levelErrorFor = $state<string | null>(null);
	let allowingEdit = $state<ConnectedApp | null>(null);
	let notesAllowed = $state<string[] | null>(null);
	let notesFailed = $state(false);
	let savingNotes = $state<string | null>(null);
	let notesErrorFor = $state<string | null>(null);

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

	// Its own failure, so a runner can still see and remove their apps.
	async function loadLevels() {
		levelsFailed = false;
		try {
			levels = await readConnectorLevels(() => supabase.rpc('list_connector_levels', undefined, { get: true }));
		} catch (e) {
			console.error('connected apps: levels not read', e);
			levels = null;
			levelsFailed = true;
		}
	}

	function pickLevel(app: ConnectedApp, level: ConnectorLevel) {
		if (level === 'edit') allowingEdit = app;
		else void saveLevel(app, level);
	}

	function allowEdit() {
		const app = allowingEdit;
		allowingEdit = null;
		if (app) return saveLevel(app, 'edit');
	}

	async function saveLevel(app: ConnectedApp, level: ConnectorLevel) {
		if (savingLevel || !levels) return;
		savingLevel = app.name;
		levelErrorFor = null;
		levels = levels.map((l) => (app.clientIds.includes(l.clientId) ? { ...l, level } : l));
		const saved = await setConnectorLevels((args) => supabase.rpc('set_connector_level', args), app.clientIds, level);
		if (saved) {
			showToast(m('connectedApps.levelSaved', { name: app.name, level: m(LEVEL_COPY[level].label) }), 'success');
		} else {
			levelErrorFor = app.name;
			// Some of its connections may have been changed, so ask what holds now.
			await loadLevels();
		}
		savingLevel = null;
	}

	// Its own failure too: the level and Remove do not wait on it.
	async function loadRunNotes() {
		notesFailed = false;
		try {
			notesAllowed = await readConnectorRunNotes(() => supabase.rpc('list_connector_run_notes', undefined, { get: true }));
		} catch (e) {
			console.error('connected apps: run notes choice not read', e);
			notesAllowed = null;
			notesFailed = true;
		}
	}

	async function saveRunNotes(app: ConnectedApp, allowed: boolean) {
		if (savingNotes || !notesAllowed) return;
		savingNotes = app.name;
		notesErrorFor = null;
		const others = notesAllowed.filter((id) => !app.clientIds.includes(id));
		notesAllowed = allowed ? [...others, ...app.clientIds] : others;
		const saved = await setConnectorRunNotes((args) => supabase.rpc('set_connector_run_notes', args), app.clientIds, allowed);
		if (saved) {
			showToast(m(allowed ? 'connectedApps.runNotesOn' : 'connectedApps.runNotesOff', { name: app.name }), 'success');
		} else {
			notesErrorFor = app.name;
			// Some of its connections may have been changed, so ask what holds now.
			await loadRunNotes();
		}
		savingNotes = null;
	}

	onMount(() => {
		void load();
		void loadLevels();
		void loadRunNotes();
	});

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

	<div class="live-region" role="status">
		{#if loading}
			<p class="section-hint">{m('connectedApps.loading')}</p>
		{/if}
	</div>
	{#if loading}
		<!-- Said in the live region above. -->
	{:else if loadFailed}
		<p class="error" role="alert" data-testid="connected-apps-load-error">{m('connectedApps.loadFailed')}</p>
		<button
			type="button"
			class="btn btn-outline btn-sm"
			onclick={handsFocus(load, ['[data-testid="connected-apps-retry"]', '#connected-apps h2'])}
			data-testid="connected-apps-retry"
		>{m('connectedApps.retry')}</button>
	{:else if apps.length === 0}
		<p class="section-hint" data-testid="connected-apps-empty">{m('connectedApps.empty')}</p>
	{:else}
		<ul class="apps" data-testid="connected-apps-list">
			{#each apps as app (app.name)}
				{const access = $derived(levels ? appLevel(levels, app.clientIds) : null)}
				{const notes = $derived(notesAllowed ? appRunNotes(notesAllowed, app.clientIds) : null)}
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
						onclick={() => (revoking !== null ? undefined : (confirming = app))}
						aria-disabled={revoking !== null}
						aria-busy={revoking === app.name}
						data-testid="connected-app-revoke"
					>
						{m('connectedApps.revoke')}
					</button>
					{#if access}
						<div class="level">
							{#if access.olderPage}
								<p class="note" data-testid="connected-app-older-page">{m('connectedApps.olderPage', { name: app.name })}</p>
							{/if}
							{#if access.level === null}
								<p class="note" data-testid="connected-app-level-mixed">{m('connectedApps.levelMixed', { name: app.name })}</p>
							{/if}
							<ConnectorLevelPicker
								value={access.level}
								canEdit={access.canEdit}
								disabled={savingLevel !== null || revoking !== null}
								onpick={(level) => pickLevel(app, level)}
							/>
							{#if !access.canEdit}
								<p class="note" data-testid="connected-app-edit-needs-reconnect">{m('connectedApps.levelEditNeedsReconnect', { name: app.name })}</p>
							{/if}
						</div>
					{/if}
					{#if levelErrorFor === app.name}
						<p class="error" role="alert" data-testid="connected-app-level-error">{m('connectedApps.levelSaveFailed')}</p>
					{/if}
					{#if notes}
						<div class="level" data-testid="connected-app-run-notes">
							{#if notes.mixed}
								<p class="note" data-testid="connected-app-run-notes-mixed">{m('connectedApps.runNotesMixed', { name: app.name })}</p>
							{/if}
							<ConnectorRunNotesChoice
								checked={notes.on}
								disabled={savingNotes !== null || revoking !== null}
								onchoose={(allowed) => saveRunNotes(app, allowed)}
							/>
						</div>
					{/if}
					{#if notesErrorFor === app.name}
						<p class="error" role="alert" data-testid="connected-app-run-notes-error">{m('connectedApps.levelSaveFailed')}</p>
					{/if}
				</li>
			{/each}
		</ul>
		{#if levelsFailed}
			<p class="error" role="alert" data-testid="connected-apps-levels-error">{m('connectedApps.levelsLoadFailed')}</p>
			<button
				type="button"
				class="btn btn-outline btn-sm"
				onclick={handsFocus(loadLevels, ['[data-testid="connected-apps-levels-retry"]', '[data-testid="connected-apps-list"]', '#connected-apps h2'])}
				data-testid="connected-apps-levels-retry"
			>{m('connectedApps.retry')}</button>
		{/if}
		{#if notesFailed}
			<p class="error" role="alert" data-testid="connected-apps-run-notes-load-error">{m('connectedApps.runNotesLoadFailed')}</p>
			<button
				type="button"
				class="btn btn-outline btn-sm"
				onclick={handsFocus(loadRunNotes, ['[data-testid="connected-apps-run-notes-retry"]', '[data-testid="connected-apps-list"]', '#connected-apps h2'])}
				data-testid="connected-apps-run-notes-retry"
			>{m('connectedApps.retry')}</button>
		{/if}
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
<ConfirmDialog
	open={allowingEdit !== null}
	title={allowingEdit ? m('connectedApps.levelEditConfirmTitle', { name: allowingEdit.name }) : ''}
	message={allowingEdit ? m('connectedApps.levelEditConfirmBody', { name: allowingEdit.name }) : ''}
	confirmLabel={m('connectedApps.levelEditConfirm')}
	onconfirm={allowEdit}
	oncancel={() => (allowingEdit = null)}
	data-testid="connected-app-edit-confirm"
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
	.level {
		flex: 1 1 100%;
		display: grid;
		gap: var(--space-xs);
	}
	.note {
		margin: 0;
		font-size: 0.85rem;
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
