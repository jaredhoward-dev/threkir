<script lang="ts">
	// Supabase Auth's OAuth 2.1 server sends a client's authorize request here
	// (`authorization_url_path` in config.toml). Signed-out readers are sent to
	// /login by the root layout with this URL as return_to, so the request
	// survives the sign-in (issue #1650, decisions § 3032).
	import { page } from '$app/state';
	import ConnectedAppAccess from '#lib/components/ConnectedAppAccess.svelte';
	import ConnectorLevelPicker from '#lib/components/ConnectorLevelPicker.svelte';
	import ConnectorRunNotesChoice from '#lib/components/ConnectorRunNotesChoice.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import {
		CONNECTOR_AGE_COPY,
		CONSENT_FAILURE_COPY,
		LEVEL_COPY,
		holdReadOnly,
		hostNotice,
		TRAINING_READ,
		answerConsentRequest,
		checkBeforeLeaving,
		connectAtLevel,
		connectorAge,
		consentFailureOf,
		isFollowableRedirect,
		loadConsentRequest,
		preselectedLevel,
		readConnectorLevels,
		readConnectorRunNotes,
		recordConsentPage,
		requestAppLevel,
		redirectHost,
		retryable,
		revokeConnectedApp,
		runNotesToSave,
		setConnectorLevels,
		setConnectorRunNotes,
		type ConnectorAge,
		type ConnectorLevel,
		type ConsentFailure,
		type ConsentRequest,
	} from '#lib/oauth/consent.ts';

	type Ask = Extract<ConsentRequest, { kind: 'ask' }>;
	type Confirm = Extract<ConsentRequest, { kind: 'confirm' }>;
	type View =
		| { kind: 'loading' }
		| { kind: 'ask'; request: Ask | Confirm }
		| { kind: 'stopped'; host: string }
		| { kind: 'ageBlocked'; request: Ask | Confirm; age: Exclude<ConnectorAge, 'ok'> }
		| { kind: 'leaving'; host: string }
		| { kind: 'failed'; failure: ConsentFailure };

	const authorizationId = $derived(page.url.searchParams.get('authorization_id')?.trim() ?? '');
	let view = $state<View>({ kind: 'loading' });
	let answering = $state<'approve' | 'deny' | null>(null);
	let started = false;
	let listUnread = $state(false);
	// Auth answers the read of an approved request once, so a retry after a
	// failed age check reuses it.
	let loaded: ConsentRequest | null = null;
	// Null while levels are not switched on for this runner.
	let level = $state<ConnectorLevel | null>(null);
	// The level an app approved before is at now, which this page does not change.
	let levelNow = $state<ConnectorLevel | 'unread' | null>(null);
	// The connections that may read run notes now; null while the choice is not
	// switched on for this runner. The box starts empty every time.
	let notesAllowed = $state<string[] | null>(null);
	let notesTicked = $state(false);

	function leave(url: string) {
		const host = redirectHost(url);
		if (!host || !isFollowableRedirect(url)) {
			view = { kind: 'failed', failure: 'unsafeRedirect' };
			return;
		}
		view = { kind: 'leaving', host };
		window.location.assign(url);
	}

	async function loadLevelNow() {
		levelNow = await requestAppLevel(() =>
			supabase
				.rpc('connector_request_app_level', { p_authorization_id: authorizationId }, { get: true })
				.abortSignal(AbortSignal.timeout(5_000)),
		);
	}

	async function load() {
		if (!authorizationId) {
			view = { kind: 'failed', failure: 'missing' };
			return;
		}
		view = { kind: 'loading' };
		try {
			loaded ??= await loadConsentRequest(supabase, authorizationId, () =>
				supabase
					.rpc('connector_request_app_name', { p_authorization_id: authorizationId }, { get: true })
					.abortSignal(AbortSignal.timeout(5_000)),
			);
			const request = loaded;
			const age = await connectorAge(() =>
				supabase.rpc('connector_age_state', undefined, { get: true }),
			);
			if (age === 'ok' && request.kind === 'ask') {
				const levels = await readConnectorLevels(() => supabase.rpc('list_connector_levels', undefined, { get: true }));
				level = levels && preselectedLevel(levels, request.clientId);
				notesAllowed = await readConnectorRunNotes(() => supabase.rpc('list_connector_run_notes', undefined, { get: true }));
				notesTicked = false;
			} else if (age === 'ok') {
				await loadLevelNow();
			}
			view = age === 'ok' ? { kind: 'ask', request } : { kind: 'ageBlocked', request, age };
		} catch (e) {
			console.error('oauth consent: load failed', e);
			view = { kind: 'failed', failure: consentFailureOf(e) };
		}
	}

	$effect(() => {
		if (started || auth.loading || !auth.loggedIn) return;
		started = true;
		void load();
	});

	const recordPage = () =>
		recordConsentPage(
			(args) => supabase.rpc('record_connector_consent', args).abortSignal(AbortSignal.timeout(5_000)),
			authorizationId,
		);

	const saveLevel = (clientId: string, chosen: ConnectorLevel) =>
		setConnectorLevels(
			(args) => supabase.rpc('set_connector_level', args).abortSignal(AbortSignal.timeout(5_000)),
			[clientId],
			chosen,
		);

	async function answerAgain(request: Confirm, approve: boolean) {
		if (!approve) {
			view = { kind: 'stopped', host: request.host };
			return;
		}
		answering = 'approve';
		listUnread = false;
		const check = await checkBeforeLeaving(supabase, request);
		if (check === 'leave') {
			await recordPage();
			leave(request.url);
		} else if (check === 'changed') view = { kind: 'failed', failure: 'answered' };
		else listUnread = true;
		answering = null;
	}

	// Back can restore this page as it was when it left.
	function onpageshow(e: PageTransitionEvent) {
		if (e.persisted && view.kind === 'leaving') view = { kind: 'failed', failure: 'answered' };
	}

	async function answer(approve: boolean) {
		if (answering || (view.kind !== 'ask' && view.kind !== 'ageBlocked')) return;
		if (approve && view.kind !== 'ask') return;
		if (view.request.kind === 'confirm') {
			await answerAgain(view.request, approve);
			return;
		}
		const { authorizationId: id, clientId } = view.request;
		answering = approve ? 'approve' : 'deny';
		try {
			if (!approve) {
				leave(await answerConsentRequest(supabase, id, false));
				return;
			}
			const result = await connectAtLevel(
				{
					holdReadOnly: () =>
						holdReadOnly((args) => supabase.rpc('hold_connector_read_only', args).abortSignal(AbortSignal.timeout(5_000)), id),
					approve: () => answerConsentRequest(supabase, id, true),
					recordPage,
					saveLevel: (chosen) => saveLevel(clientId, chosen),
					saveRunNotes: (allowed) =>
						setConnectorRunNotes(
							(args) => supabase.rpc('set_connector_run_notes', args).abortSignal(AbortSignal.timeout(5_000)),
							[clientId],
							allowed,
						),
					revoke: () => revokeConnectedApp(supabase, clientId),
				},
				level,
				runNotesToSave(notesAllowed, clientId, notesTicked),
			);
			if ('failure' in result) view = { kind: 'failed', failure: result.failure };
			else leave(result.url);
		} catch (e) {
			console.error('oauth consent: answer failed', e);
			view = { kind: 'failed', failure: consentFailureOf(e) };
		} finally {
			answering = null;
		}
	}
</script>

<svelte:head>
	<title>{m('oauthConsent.title')} — Threkir</title>
</svelte:head>

<svelte:window {onpageshow} />

<div class="page">
	<section class="card consent" data-testid="oauth-consent">
		{#if view.kind === 'loading' || view.kind === 'leaving' || view.kind === 'stopped'}
			<PageHeader title={m('oauthConsent.title')} />
		{/if}
		<div class="live-region" role="status">
			{#if view.kind === 'loading'}
				<p class="muted">{m('oauthConsent.loading')}</p>
			{:else if view.kind === 'leaving'}
				<p class="muted" data-testid="oauth-consent-leaving">
					{m('oauthConsent.redirecting', { host: view.host })}
				</p>
			{:else if view.kind === 'stopped'}
				<p data-testid="oauth-consent-stopped">{m('oauthConsent.stopped', { host: view.host })}</p>
			{/if}
		</div>
		{#if view.kind === 'loading' || view.kind === 'leaving' || view.kind === 'stopped'}
			<!-- Said in the live region above. -->
		{:else if view.kind === 'failed'}
			<PageHeader title={m('oauthConsent.errorTitle')} />
			<p class="error" role="alert" data-testid="oauth-consent-error" data-failure={view.failure}>
				{m(CONSENT_FAILURE_COPY[view.failure])}
			</p>
			{#if retryable(view.failure)}
				<button type="button" class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="oauth-consent-retry"]', '[data-testid="oauth-consent"] h1'])} data-testid="oauth-consent-retry">{m('oauthConsent.retry')}</button>
			{/if}
		{:else if view.kind === 'ageBlocked'}
			<PageHeader title={m('oauthConsent.errorTitle')} />
			<p class="error" role="alert" data-testid="oauth-consent-age" data-age={view.age}>
				{m(CONNECTOR_AGE_COPY[view.age])}
			</p>
			{#if view.request.kind === 'ask'}
				<button
					type="button"
					class="btn btn-outline"
					onclick={() => answer(false)}
					disabled={answering !== null}
					aria-busy={answering === 'deny'}
					data-testid="oauth-consent-back"
				>
					{m('oauthConsent.backToApp')}
				</button>
			{/if}
		{:else}
			{const req = $derived(view.request)}
			{const notice = $derived(hostNotice(req.clientName, req.host))}
			{const name = $derived(req.clientName ?? '')}
			<PageHeader kicker={m('oauthConsent.title')} title={req.clientName === null ? m('oauthConsent.headingAgain') : m('oauthConsent.heading', { name })} />
			<p class="host" data-testid="oauth-consent-host">
				<span class="material-symbols" aria-hidden="true">open_in_new</span>
				<span>{m(req.kind === 'confirm' ? 'oauthConsent.sendsToIfAllowed' : 'oauthConsent.sendsTo', { host: req.host })}</span>
			</p>
			{#if notice === 'mismatch'}
				<p class="warning" role="alert" data-testid="oauth-consent-mismatch">
					{m('oauthConsent.mismatch', { name, host: req.host })}
				</p>
			{:else if notice === 'unconfirmed'}
				<p class="caution" data-testid="oauth-consent-unconfirmed">
					{m('oauthConsent.unconfirmed', { name, host: req.host })}
				</p>
			{:else if notice === 'unknownApp'}
				<p class="caution" data-testid="oauth-consent-unknown-app">
					{m('oauthConsent.unknownApp', { host: req.host })}
				</p>
			{:else}
				<p class="muted">{m('oauthConsent.checkHost', { host: req.host })}</p>
			{/if}

			<div class="access">
				<h2>{m(TRAINING_READ.heading)}</h2>
				<ConnectedAppAccess />
			</div>

			{#if req.kind === 'ask' && level !== null}
				<div class="choice" data-testid="oauth-consent-level">
					<ConnectorLevelPicker value={level} disabled={answering !== null} onpick={(l) => (level = l)} />
					<p class="muted">{m('oauthConsent.levelChangeLater')}</p>
				</div>
			{:else if req.kind === 'confirm' && levelNow !== null}
				<div class="choice" data-testid="oauth-consent-level-now">
					<h2>{m('connectedApps.levelHeading')}</h2>
					{#if levelNow === 'unread'}
						<p class="error" role="alert" data-testid="oauth-consent-level-unread">{m('oauthConsent.levelUnread')}</p>
						<div>
							<button
								type="button"
								class="btn btn-outline btn-sm"
								onclick={handsFocus(loadLevelNow, ['[data-testid="oauth-consent-level-retry"]', '[data-testid="oauth-consent-level-now"] h2'])}
								data-testid="oauth-consent-level-retry"
							>
								{m('oauthConsent.retry')}
							</button>
						</div>
					{:else}
						<p>{m(LEVEL_COPY[levelNow].label)}</p>
						<p class="muted">{m('oauthConsent.levelChangeLater')}</p>
					{/if}
				</div>
			{/if}

			{#if req.kind === 'ask' && notesAllowed !== null}
				<div class="choice" data-testid="oauth-consent-run-notes">
					<ConnectorRunNotesChoice checked={notesTicked} disabled={answering !== null} onchoose={(allowed) => (notesTicked = allowed)} />
					{#if level === null}
						<p class="muted">{m('oauthConsent.levelChangeLater')}</p>
					{/if}
				</div>
			{/if}

			<p class="muted">{m('oauthConsent.revokeNote')}</p>
			{#if req.kind === 'ask'}
				<p class="muted">{m('oauthConsent.signedInAs', { email: req.email })}</p>
			{/if}

			{#if listUnread}
				<p class="error" role="alert" data-testid="oauth-consent-list-unread">{m('oauthConsent.errorNetwork')}</p>
			{/if}

			<div class="actions">
				<button
					type="button"
					class="btn btn-outline"
					onclick={() => answer(false)}
					disabled={answering !== null}
					aria-busy={answering === 'deny'}
					data-testid="oauth-consent-deny"
				>
					{m('oauthConsent.deny')}
				</button>
				<button
					type="button"
					class="btn btn-primary"
					onclick={() => answer(true)}
					disabled={answering !== null}
					aria-busy={answering === 'approve'}
					data-testid="oauth-consent-approve"
				>
					{m('oauthConsent.approve')}
				</button>
			</div>
		{/if}
	</section>
</div>

<style>
	.page {
		max-width: 36rem;
		margin: 0 auto;
		padding: var(--page-padding-y) var(--page-padding-x);
	}
	.consent {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	/* A registrant picks the client name, so a long unbroken one must wrap. */
	.consent :global(h1) {
		overflow-wrap: anywhere;
	}
	h2 {
		font-size: 1rem;
		margin: 0 0 var(--space-xs);
	}
	.host {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		font-weight: 600;
		margin: 0;
		overflow-wrap: anywhere;
	}
	.host .material-symbols {
		font-size: 1.1rem;
		color: var(--color-text-secondary);
	}
	.access,
	.choice {
		border-top: 1px solid var(--color-border);
		padding-top: var(--space-sm);
	}
	.choice {
		display: grid;
		gap: var(--space-xs);
	}
	.muted {
		color: var(--color-text-secondary);
		font-size: 0.9rem;
		margin: 0;
	}
	.caution {
		font-weight: 600;
		margin: 0;
	}
	.warning,
	.error {
		color: var(--color-danger-text);
		font-weight: 600;
		margin: 0;
	}
	.actions {
		display: flex;
		flex-wrap: wrap;
		justify-content: flex-end;
		gap: var(--space-sm);
		margin-top: var(--space-sm);
	}
</style>
