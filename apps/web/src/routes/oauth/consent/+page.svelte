<script lang="ts">
	// Supabase Auth's OAuth 2.1 server sends a client's authorize request here
	// (`authorization_url_path` in config.toml). Signed-out readers are sent to
	// /login by the root layout with this URL as return_to, so the request
	// survives the sign-in (issue #1650, decisions § 3032).
	import { page } from '$app/state';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import {
		CONNECTOR_AGE_COPY,
		CONSENT_FAILURE_COPY,
		TRAINING_READ,
		answerConsentRequest,
		connectorAge,
		consentFailureOf,
		isFollowableRedirect,
		loadConsentRequest,
		nameHostMismatch,
		redirectHost,
		retryable,
		type ConnectorAge,
		type ConsentFailure,
		type ConsentRequest,
	} from '#lib/oauth/consent.ts';

	type Ask = Extract<ConsentRequest, { kind: 'ask' }>;
	type View =
		| { kind: 'loading' }
		| { kind: 'ask'; request: Ask }
		| { kind: 'ageBlocked'; request: Ask; age: Exclude<ConnectorAge, 'ok'> }
		| { kind: 'leaving'; host: string }
		| { kind: 'failed'; failure: ConsentFailure };

	const authorizationId = $derived(page.url.searchParams.get('authorization_id')?.trim() ?? '');
	let view = $state<View>({ kind: 'loading' });
	let answering = $state<'approve' | 'deny' | null>(null);
	let started = false;

	function leave(url: string) {
		const host = redirectHost(url);
		if (!host || !isFollowableRedirect(url)) {
			view = { kind: 'failed', failure: 'unsafeRedirect' };
			return;
		}
		view = { kind: 'leaving', host };
		window.location.assign(url);
	}

	async function load() {
		if (!authorizationId) {
			view = { kind: 'failed', failure: 'missing' };
			return;
		}
		view = { kind: 'loading' };
		try {
			const request = await loadConsentRequest(supabase, authorizationId);
			if (request.kind === 'redirect') {
				leave(request.url);
				return;
			}
			const age = await connectorAge(() =>
				supabase.rpc('connector_age_state', undefined, { get: true }),
			);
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

	async function answer(approve: boolean) {
		if (answering || (view.kind !== 'ask' && view.kind !== 'ageBlocked')) return;
		if (approve && view.kind !== 'ask') return;
		answering = approve ? 'approve' : 'deny';
		try {
			leave(await answerConsentRequest(supabase, view.request.authorizationId, approve));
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

<div class="page">
	<section class="card consent" data-testid="oauth-consent">
		{#if view.kind === 'loading'}
			<PageHeader title={m('oauthConsent.title')} />
			<p class="muted" role="status">{m('oauthConsent.loading')}</p>
		{:else if view.kind === 'leaving'}
			<PageHeader title={m('oauthConsent.title')} />
			<p class="muted" role="status" data-testid="oauth-consent-leaving">
				{m('oauthConsent.redirecting', { host: view.host })}
			</p>
		{:else if view.kind === 'failed'}
			<PageHeader title={m('oauthConsent.errorTitle')} />
			<p class="error" role="alert" data-testid="oauth-consent-error" data-failure={view.failure}>
				{m(CONSENT_FAILURE_COPY[view.failure])}
			</p>
			{#if retryable(view.failure)}
				<button type="button" class="btn btn-outline" onclick={load}>{m('oauthConsent.retry')}</button>
			{/if}
		{:else if view.kind === 'ageBlocked'}
			<PageHeader title={m('oauthConsent.errorTitle')} />
			<p class="error" role="alert" data-testid="oauth-consent-age" data-age={view.age}>
				{m(CONNECTOR_AGE_COPY[view.age])}
			</p>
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
		{:else}
			{@const req = view.request}
			<PageHeader kicker={m('oauthConsent.title')} title={m('oauthConsent.heading', { name: req.clientName })} />
			<p class="host" data-testid="oauth-consent-host">
				<span class="material-symbols" aria-hidden="true">open_in_new</span>
				<span>{m('oauthConsent.sendsTo', { host: req.host })}</span>
			</p>
			{#if nameHostMismatch(req.clientName, req.host)}
				<p class="warning" role="alert" data-testid="oauth-consent-mismatch">
					{m('oauthConsent.mismatch', { name: req.clientName, host: req.host })}
				</p>
			{:else}
				<p class="muted">{m('oauthConsent.checkHost', { host: req.host })}</p>
			{/if}

			<div class="access">
				<h2>{m(TRAINING_READ.heading)}</h2>
				<h3>{m('oauthConsent.canHeading')}</h3>
				<ul class="can">
					{#each TRAINING_READ.can as key (key)}<li>{m(key)}</li>{/each}
				</ul>
				<h3>{m('oauthConsent.changeHeading')}</h3>
				<ul class="change">
					{#each TRAINING_READ.change as key (key)}<li>{m(key)}</li>{/each}
				</ul>
				<h3>{m('oauthConsent.cannotHeading')}</h3>
				<ul class="cannot">
					{#each TRAINING_READ.cannot as key (key)}<li>{m(key)}</li>{/each}
				</ul>
			</div>

			<p class="muted">{m('oauthConsent.revokeNote')}</p>
			<p class="muted">{m('oauthConsent.signedInAs', { email: req.email })}</p>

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
	h3 {
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-text-secondary);
		margin: var(--space-sm) 0 var(--space-2xs);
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
	.access {
		border-top: 1px solid var(--color-border);
		padding-top: var(--space-sm);
	}
	ul {
		margin: 0;
		padding-inline-start: 1.25rem;
		line-height: 1.5;
	}
	.muted {
		color: var(--color-text-secondary);
		font-size: 0.9rem;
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
