<script lang="ts">
	import { settingRowId } from '#lib/settings/settings_search.ts';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import RunsInTrashNote from '#lib/components/RunsInTrashNote.svelte';
	import RestoreBackupCard from '#lib/components/RestoreBackupCard.svelte';
	import { activeFormatLocale, formatDate } from '#lib/format/time.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import HelpLink from '#lib/components/help/HelpLink.svelte';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { onMount, tick } from 'svelte';
	import { page } from '$app/state';
	import { goto } from '$app/navigation';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import type { StravaEnd } from '#lib/integrations/strava_disconnect.ts';
	import { fetchIntegrations, fetchStravaEnd, dismissStravaEnd, fetchStravaRevokeUnconfirmed, disconnectIntegration } from '#lib/core/data.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import {
		stravaAuthUrl,
		completeStravaOAuth,
		mintStravaOAuthState,
		storeStravaOAuthState,
		syncStrava,
		isStravaConfigured,
		countStravaTracksOwed,
	} from '#lib/integrations/strava.ts';
	import { stravaGrantNotice } from '#lib/integrations/strava_grant_notice.svelte.ts';
	import { isStravaOAuthCallback } from '#lib/integrations/strava_oauth_callback.ts';
	import {
		STRAVA_LOOKBACK_DEFAULT_DAYS,
		STRAVA_LOOKBACK_OPTIONS,
	} from '#lib/integrations/strava_sync_result.ts';
	import { stravaWaitText } from '#lib/integrations/strava_wait_message.ts';
	import { leftOutTotal } from '#lib/integrations/strava-zip.ts';
	import { stravaImport } from '#lib/integrations/strava_import_session.svelte.ts';
	import { importGarminBundle, type GarminZipProgress } from '#lib/integrations/garmin-zip.ts';
	import HealthConsentNotice from '#lib/components/HealthConsentNotice.svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import StravaGrantDialog from '#lib/components/StravaGrantDialog.svelte';
	import StravaImportResult from '#lib/components/StravaImportResult.svelte';
	import ImportFailureReport from '#lib/components/ImportFailureReport.svelte';
	import ImportMapNotes from '#lib/components/ImportMapNotes.svelte';
	import { newImportFailureLog, type ImportFailureLog } from '#lib/integrations/import_failures.ts';
	import { newMapReport, type MapReport } from '#lib/integrations/import_maps.ts';
	import { importRefusalMessage } from '#lib/i18n/import_refusal_message.ts';
	import {
		CONNECT_INTEGRATIONS,
		RACE_INTEGRATIONS,
		resolveIntegrationVerdicts,
	} from '#lib/integrations/availability.ts';
	import {
		integrationIsStranded,
		visibleIntegrations,
		type GateVerdict,
	} from '#lib/integrations/integration_visibility.ts';
	import InfoTip from '#lib/components/InfoTip.svelte';
	import ParkrunBarcodeCard from '#lib/components/ParkrunBarcodeCard.svelte';
	import PlanCalendarFeedCard from '#lib/components/PlanCalendarFeedCard.svelte';
	import ConnectedAppsCard from '#lib/components/ConnectedAppsCard.svelte';

	interface IntegrationUI {
		provider: string;
		name: string;
		icon: string;
		connected: boolean;
		lastSync: string | null;
		loading: boolean;
	}

	// Brand name + icon come from the catalogue; the translatable description is
	// NOT stored here — it's rendered reactively in the template via m() so it
	// tracks locale changes (storing it in the integrations $state below would
	// capture one locale at init).
	let integrations = $state<IntegrationUI[]>(
		CONNECT_INTEGRATIONS.map((p) => ({
			provider: p.provider,
			name: p.name,
			icon: p.icon,
			connected: false,
			lastSync: null,
			loading: false,
		}))
	);

	// Resolved gate answers, keyed by provider. Starts EMPTY, which every gate
	// reads as `pending` — so no card is offered before its gate has answered,
	// and a deployment that configured none of this offers none of it.
	let verdicts = $state<Record<string, GateVerdict>>({});

	const connectedProviders = $derived(
		integrations.filter((i) => i.connected).map((i) => i.provider)
	);
	const visibleConnect = $derived(
		visibleIntegrations(CONNECT_INTEGRATIONS, verdicts, connectedProviders)
	);
	// Whether an account can be connected from here at all. Every sentence that
	// offers one hangs off this, so a deployment that offers none never says it.
	const offersConnection = $derived(visibleConnect.some((g) => g.connected || g.actionable));
	// The race cards are not connections — the import is a per-race act on
	// /races — so none of them reads as "connected" here.
	const visibleRace = $derived(visibleIntegrations(RACE_INTEGRATIONS, verdicts, []));

	function uiFor(provider: string): IntegrationUI {
		// Every visible card is one of the catalogue entries `integrations` was
		// built from, so this cannot miss.
		return integrations.find((i) => i.provider === provider)!;
	}

	let pageLoading = $state(true);
	// The provider whose disconnect is awaiting confirmation. Keyed by provider
	// rather than by index: the rendered list is now a filtered view of the
	// catalogue, so an index into it means nothing to `integrations`.
	let confirmingDisconnect = $state<string | null>(null);

	// `accountsKnown` is false until a read answers: a card drawn before then
	// would offer Connect on an account that is already connected.
	let accountsKnown = $state(false);
	let accountsError = $state<string | null>(null);

	async function refreshIntegrations() {
		let saved: Awaited<ReturnType<typeof fetchIntegrations>>;
		try {
			saved = await fetchIntegrations();
		} catch (e) {
			accountsError = errorCopy(e, m, 'settings/integrations: accountsError');
			return;
		}
		accountsError = null;
		accountsKnown = true;
		for (const ui of integrations) {
			const match = saved.find((s) => s.provider === ui.provider);
			ui.connected = Boolean(match);
			ui.lastSync = match?.last_sync_at ?? null;
		}
		const userId = auth.user?.id;
		const stravaConnected = integrations.find((i) => i.provider === 'strava')?.connected;
		stravaTracksOwed = userId && stravaConnected ? ((await countStravaTracksOwed(userId)) ?? 0) : 0;
		stravaEnd = stravaConnected ? null : await fetchStravaEnd();
	}

	function closeStravaEnd() {
		if (stravaEnd) void dismissStravaEnd(stravaEnd.at);
		stravaEnd = null;
	}

	onMount(async () => {
		// fetchIntegrations returns [] silently when auth.user is null,
		// so a hard reload during the auth race rendered every row as
		// "Connect" (unconnected) even for a runner who has Strava
		// connected per seed.
		await auth.ready();
		await refreshIntegrations();
		let tellFirstImport = () => {};

		// OAuth callback: Strava redirects back to this page with a
		// `code` in the URL, or an `error` when the runner said no.
		// Exchange the code for tokens, then strip the params so a
		// refresh doesn't replay a dead single-use code.
		const params = page.url.searchParams;
		if (isStravaOAuthCallback(params)) {
			const strava = integrations.find((i) => i.provider === 'strava');
			if (strava) strava.loading = true;
			try {
				const result = await completeStravaOAuth(params, page.url.origin);
				await refreshIntegrations();
				// A first-connect backfill that Strava throttled — or that hit
				// any other early exit — is a PARTIAL import. Saying "connected,
				// N imported" is what stops the runner coming back for the rest,
				// and the rest is only reachable until it ages out of the
				// 90-day lookback window.
				// The truncation outlives the toast on this path too. A
				// first-connect backfill is the sync MOST likely to come up
				// short — it is the only one that walks the whole window — so
				// leaving the card silent here is where "sync again" would
				// never be said at all.
				tellFirstImport = () => {
					stravaPartial = result.complete ? null : { resumable: result.resumable };
					stravaTracksOwed = result.tracksOwed;
					stravaTrashed = result.trashed;
					stravaJustConnected = true;
				};
				const counts = { imported: result.imported, skipped: result.skipped };
				showToast(
					result.complete
						? m('settingsIntegrations.stravaConnected', counts)
						: result.rateLimited
							? m('settingsIntegrations.stravaConnectedPartialRateLimited', {
								...counts,
								wait: stravaWaitText(m, result.retryAfterS),
							})
							: m('settingsIntegrations.stravaConnectedPartial', counts),
					result.complete ? 'success' : 'info',
				);
			} catch (err) {
				// `completeStravaOAuth` throws an `AppError` naming the sentence for
				// each refusal the function codes (`stravaConnectError`), so the
				// reason slot never carries the function's code or its text.
				showToast(
					m('settingsIntegrations.stravaConnectFailed', {
						error: errorCopy(err, m, 'settingsIntegrations.stravaConnectFailed'),
					}),
					'error',
				);
			} finally {
				if (strava) strava.loading = false;
				// Remove the OAuth params from history so a refresh is clean.
				goto('/settings/integrations', { replace: true, reset: false });
			}
		}

		// After the callback, because connecting again settles it.
		void tellUnconfirmedRevoke();

		// Resolved before the skeleton clears, so a card never renders and then
		// vanishes under the runner as its probe lands.
		verdicts = await resolveIntegrationVerdicts();

		pageLoading = false;
		// Told once the cards are up: a live region that arrives holding its
		// text announces nothing (decisions § 736).
		await tick();
		tellFirstImport();
	});

	/// A Disconnect whose tab closed before Strava answered is told here, on the
	/// next visit from any device.
	async function tellUnconfirmedRevoke() {
		const ownerId = auth.user?.id ?? null;
		if (await fetchStravaRevokeUnconfirmed()) stravaGrantNotice.show(ownerId, StravaGrantDialog);
	}

	async function toggle(item: IntegrationUI) {
		if (item.loading) return;
		if (item.connected) {
			confirmingDisconnect = item.provider;
			return;
		}

		if (item.provider === 'strava') {
			if (!isStravaConfigured()) {
				showToast(m('settingsIntegrations.stravaNotConfigured'), 'error');
				return;
			}
			// OAuth 2.0 CSRF state. Mint, stash, then forward to Strava.
			// The callback handler verifies + clears via consumeState.
			// /audit/strava May 2026 Critical #1.
			const state = mintStravaOAuthState();
			storeStravaOAuthState(state);
			// Redirect the window directly — Strava's OAuth page doesn't
			// frame cleanly and the callback must come back to us.
			window.location.href = stravaAuthUrl(window.location.origin, state);
		}
	}

	async function performDisconnect() {
		const provider = confirmingDisconnect;
		if (provider === null) return;
		const item = uiFor(provider);
		confirmingDisconnect = null;
		item.loading = true;
		const ownerId = auth.user?.id ?? null;
		try {
			const outcome = await disconnectIntegration(item.provider);
			item.connected = false;
			item.lastSync = null;
			if (item.provider === 'strava') {
				// A dialog, not a toast or a line on the card: there is something
				// left for the runner to do, and the card itself leaves on a build
				// with no Strava keys. The root layout draws it, so it is still
				// said when the runner has left this page.
				if (outcome === 'grant_may_remain') stravaGrantNotice.show(ownerId, StravaGrantDialog);
				else showToast(m('settingsIntegrations.stravaDisconnected'), 'success');
			}
		} catch (err) {
			showToast(
				m('settingsIntegrations.disconnectFailed', {
					error: errorCopy(err, m, 'settingsIntegrations.disconnectFailed')
				}),
				'error'
			);
		} finally {
			item.loading = false;
		}
	}

	// --- Strava bulk-zip import ---

	let zipFileInput: HTMLInputElement | null = $state(null);
	const zipProgress = $derived(stravaImport.progress);
	const zipDone = $derived(
		zipProgress === null
			? 0
			: zipProgress.imported + zipProgress.skipped + leftOutTotal(zipProgress) + zipProgress.failed,
	);

	async function handleZipSelect(e: Event) {
		const input = e.target as HTMLInputElement;
		const file = input.files?.[0];
		if (!file) return;
		await stravaImport.start(file, m('settingsIntegrations.readingArchive'));
		input.value = '';
	}

	// --- Garmin bulk import (single .fit OR full Account Data .zip) ---

	// The walk runs on the main thread for as long as the archive is, so the
	// browser is asked to confirm a tab-close while one is in flight. The
	// browser owns the dialog text (no i18n string).
	function beforeUnloadGuard(event: BeforeUnloadEvent) {
		event.preventDefault();
		event.returnValue = '';
	}

	let garminProgress = $state<GarminZipProgress | null>(null);
	let garminError = $state('');
	let garminHeartRateDropped = $state(0);
	let garminTrashed = $state(0);
	let garminOtherSports = $state(0);
	let garminNoActivity = $state(0);
	let garminFilledHeartRate = $state(0);
	let garminMissingHeartRate = $state(0);
	let garminMaps = $state<MapReport | null>(null);
	let garminFailures = $state<ImportFailureLog | null>(null);
	let garminFileInput: HTMLInputElement | null = $state(null);

	function chooseZip(input: HTMLInputElement | null) {
		if (stravaImport.running || garminProgress !== null) return;
		input?.click();
	}

	function garminDone(p: GarminZipProgress): number {
		return p.imported + p.skipped + p.otherSports + p.noActivity + p.failed + (p.trashed ?? 0);
	}

	async function handleGarminSelect(e: Event) {
		const input = e.target as HTMLInputElement;
		const file = input.files?.[0];
		if (!file) return;
		garminError = '';
		garminFailures = null;
		garminMaps = null;
		garminHeartRateDropped = 0;
		garminTrashed = 0;
		garminOtherSports = 0;
		garminNoActivity = 0;
		garminFilledHeartRate = 0;
		garminMissingHeartRate = 0;
		garminProgress = { total: 0, imported: 0, skipped: 0, otherSports: 0, noActivity: 0, failed: 0, failures: newImportFailureLog(), ...newMapReport(), currentName: m('settingsIntegrations.readingFile') };
		window.addEventListener('beforeunload', beforeUnloadGuard);
		try {
			const result = await importGarminBundle(file, (p) => {
				garminProgress = { ...p };
			});
			showToast(
				result.failed
					? m('settingsIntegrations.garminImportWithFailed', { imported: result.imported, skipped: result.skipped, failed: result.failed })
					: m('settingsIntegrations.garminImport', { imported: result.imported, skipped: result.skipped }),
				'success',
			);
			garminHeartRateDropped = result.heartRateDropped ?? 0;
			garminTrashed = result.trashed ?? 0;
			garminOtherSports = result.otherSports;
			garminNoActivity = result.noActivity;
			if (result.filledMaps + result.missingMaps.items.length + result.tooLargeMaps.items.length + result.unfitMaps.items.length > 0) {
				garminMaps = result;
			}
			garminFilledHeartRate = result.filledHeartRate ?? 0;
			garminMissingHeartRate = result.missingHeartRate ?? 0;
			if (result.hrZonesImported) {
				showToast(m('settingsIntegrations.garminHrZonesImported'), 'success');
			}
			if (result.failures.items.length > 0 || result.failures.truncated > 0) {
				garminFailures = result.failures;
			}
		} catch (err) {
			garminError = importRefusalMessage(m, err, 'settingsIntegrations.garminImportFailed');
		} finally {
			window.removeEventListener('beforeunload', beforeUnloadGuard);
			input.value = '';
			setTimeout(() => (garminProgress = null), 4000);
		}
	}

	// The window a manual sync asks for. The default stays at 90 — Strava's
	// per-user budget is 100 requests / 15 minutes and the walk spends one per
	// 50 activities, so raising it for every routine sync would be several
	// times heavier for history the runner already has. Widening is the
	// recovery path for a truncation left long enough that the missed
	// activities have aged out of the default window.
	let stravaLookbackDays = $state<number>(STRAVA_LOOKBACK_DEFAULT_DAYS);
	// A truncated sync is a state of the connection, not a moment. The toast
	// says it once and the runner dismisses it; this outlives that, so "sync
	// again" is still on the card when they come back.
	let stravaPartial = $state<{ resumable: boolean } | null>(null);
	// Runs a throttled sync imported without their maps. Read from the runs
	// themselves, so it is still said after a reload, until a sync fetches them.
	let stravaTracksOwed = $state(0);
	let stravaTrashed = $state(0);
	// When a link the runner did not end stopped, until they connect again or
	// close the notice (decisions § 3397).
	let stravaEnd = $state<StravaEnd | null>(null);
	let stravaJustConnected = $state(false);

	async function handleSyncStrava(item: IntegrationUI) {
		if (item.loading) return;
		item.loading = true;
		stravaJustConnected = false;
		try {
			const result = await syncStrava(stravaLookbackDays);
			await refreshIntegrations();
			stravaPartial = result.complete ? null : { resumable: result.resumable };
			stravaTracksOwed = result.tracksOwed;
			stravaTrashed = result.trashed;
			const counts = { imported: result.imported, skipped: result.skipped };
			showToast(
				!result.complete
					? result.rateLimited
						? m('settingsIntegrations.stravaSyncPartialRateLimited', {
							...counts,
							wait: stravaWaitText(m, result.retryAfterS),
						})
						: m('settingsIntegrations.stravaSyncPartial', counts)
					: result.failed
						? m('settingsIntegrations.stravaSyncCompleteWithFailed', { ...counts, failed: result.failed })
						: m('settingsIntegrations.stravaSyncComplete', counts),
				result.complete ? 'success' : 'info',
			);
		} catch (err) {
			// `syncStrava` throws an `AppError` for each refusal the card words
			// (`stravaRefusal`), so the slot never carries the function's code.
			showToast(
				m('settingsIntegrations.stravaSyncFailed', {
					error: errorCopy(err, m, 'settingsIntegrations.stravaSyncFailed'),
				}),
				'error',
			);
		} finally {
			item.loading = false;
		}
	}
</script>

<div class="page">
	<PageHeader kicker={m('shell.settings')} title={m('settingsIntegrations.title')} subtitle={m(offersConnection ? 'settingsIntegrations.tagline' : 'settingsIntegrations.taglineFiles')}>
		{#snippet help()}
			<HelpLink route="/settings/integrations" />
		{/snippet}
	</PageHeader>

	{#if pageLoading}
		<div class="skeleton-stack" aria-hidden="true">
			{#each Array(4) as _, i (i)}
				<div class="skel-row">
					<SkeletonBlock height="2rem" width="2rem" radius="var(--radius-md)" />
					<div class="skel-info">
						<SkeletonBlock height="0.85rem" width="30%" />
						<SkeletonBlock height="0.85rem" width="60%" />
					</div>
					<SkeletonBlock height="2.2rem" width="6rem" radius="var(--radius-md)" />
				</div>
			{/each}
		</div>
		<p class="visually-hidden" role="status">{m('settingsIntegrations.loading')}</p>
	{:else}
		<section class="card bulk-import first-card">
			<div class="title-row">
				<h2 id={settingRowId('settingsIntegrations.stravaBulkHeading')}>{m('settingsIntegrations.stravaBulkHeading')}</h2>
				<InfoTip
					label={m('settingsIntegrations.infoAbout', { name: 'Strava' })}
					title={m('settingsIntegrations.stravaBulkHeading')}
					body={m('settingsIntegrations.stravaBulkInfo')}
					testId="info-strava-bulk"
				/>
			</div>
			<p class="card-sub">
				{m('settingsIntegrations.stravaBulkPrefix')}<a href="https://www.strava.com/athlete/delete_your_account" target="_blank" rel="noopener noreferrer"
					>{m('settingsIntegrations.stravaBulkLink')}</a
				>{m('settingsIntegrations.stravaBulkSuffix')}
			</p>
			<!-- One import at a time: each reads the runs already here once, at its
			     start, so a second one beside it would not see what the first adds. -->
			<button
				type="button"
				class="zip-btn"
				aria-disabled={stravaImport.running || garminProgress !== null}
				onclick={() => chooseZip(zipFileInput)}
			>
				{m('settingsIntegrations.chooseStravaZip')}
			</button>
			<input
				bind:this={zipFileInput}
				type="file"
				accept=".zip,application/zip"
				onchange={handleZipSelect}
				style="display: none"
			/>
			{#if stravaImport.error !== null}
				<p class="zip-error" role="alert">
					{importRefusalMessage(m, stravaImport.error, 'settingsIntegrations.stravaZipImportFailed')}
				</p>
			{/if}
			{#if zipProgress}
				<div class="zip-progress">
					{#if zipProgress.total > 0}
						<div class="zip-bar">
							<div
								class="zip-bar-fill"
								style="width: {Math.min(
									100,
									Math.round(
										(zipDone / zipProgress.total) * 100,
									),
								)}%"
							></div>
						</div>
					{/if}
					<p class="zip-status">
						{#if zipProgress.total === 0}
							{zipProgress.currentName ?? '…'}
						{:else}
							{m('settingsIntegrations.progressDone', { done: zipDone, total: zipProgress.total })} · {m('settingsIntegrations.progressImported', { imported: zipProgress.imported })} ·
							{m('settingsIntegrations.progressSkipped', { skipped: zipProgress.skipped })}{leftOutTotal(zipProgress)
								? ` · ${m('settingsIntegrations.progressDropped', { dropped: leftOutTotal(zipProgress) })}`
								: ''}{zipProgress.failed
								? ` · ${m('settingsIntegrations.progressFailed', { failed: zipProgress.failed })}`
								: ''}
							{#if zipProgress.currentName}
								<br /><span class="zip-current">{zipProgress.currentName}</span>
							{/if}
						{/if}
					</p>
					<p class="zip-status">{m('settingsIntegrations.stravaImportResume')}</p>
				</div>
			{/if}
			<!-- The result is a long card that arrives with its text, so what is
			     announced is its heading and the two notes about what was left out. -->
			<div class="visually-hidden" role="status">
				{#if stravaImport.result}
					<p>{m('settingsIntegrations.stravaResultTitle')}</p>
					{#if stravaImport.result.trashed > 0}
						<p>{m('recentlyDeleted.runsNotAdded', { count: stravaImport.result.trashed })} {m('recentlyDeleted.title')}</p>
					{/if}
					{#if stravaImport.result.droppedHeartRate > 0}
						<p>{m('healthConsent.importHeartRateDropped', { count: stravaImport.result.droppedHeartRate })}</p>
					{/if}
				{/if}
			</div>
			{#if stravaImport.result}
				<StravaImportResult result={stravaImport.result} ondismiss={() => stravaImport.dismiss()} />
			{/if}
		</section>

		{#if accountsError !== null}
			<EmptyState
				icon="cloud_off"
				tone="danger"
				title={m('settingsIntegrations.loadFailed')}
				text={accountsError}
				role="alert"
				data-testid="integrations-load-error"
			>
				{#snippet actions()}
					<button class="btn btn-primary" type="button" onclick={handsFocus(refreshIntegrations, ['[data-testid="integrations-load-error"] button', '.integration-card button', '#main-content h1'])}>
						{m('settingsIntegrations.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{/if}
		{#if accountsKnown && offersConnection && connectedProviders.length === 0}
			<div class="integrations-empty">
				<EmptyState icon="link" title={m('settingsIntegrations.emptyTitle')} text={m('settingsIntegrations.emptyText')} />
			</div>
		{/if}
		{#if accountsKnown && visibleConnect.length > 0}
		<section class="provider-section">
			<SectionHeader id={settingRowId('settingsIntegrations.availableHeading')} label={m('settingsIntegrations.availableHeading')} class="integrations-section-head" />
			<div class="integration-list">
			{#each visibleConnect as gated (gated.spec.provider)}
				{const integration = $derived(uiFor(gated.spec.provider))}
				<div
					class={['integration-card', { connected: integration.connected }]}
					data-testid="integration-{integration.provider}"
				>
					<div class="integration-icon" data-provider={integration.provider} aria-hidden="true">
						<span class="material-symbols">{integration.icon}</span>
					</div>
					<div class="integration-info">
						<div class="title-row">
							<h3>{integration.name}</h3>
							<InfoTip
								label={m('settingsIntegrations.infoAbout', { name: integration.name })}
								title={integration.name}
								body={m(`settingsIntegrations.${integration.provider}Info` as MessageKey)}
								testId="info-{integration.provider}"
							/>
						</div>
						<p>{m(`settingsIntegrations.${integration.provider}Description` as MessageKey)}</p>
						{#if integrationIsStranded(gated.status, gated.connected)}
							<p class="sync-note" data-testid="stranded-{integration.provider}">
								{m('settingsIntegrations.strandedNote')}
							</p>
						{/if}
						<div class="live-region" role="status">
							{#if integration.provider === 'strava' && stravaEnd}
								<p class="sync-partial" data-testid="strava-ended">
									{m(stravaEnd.heldElsewhere ? 'settingsIntegrations.stravaEndedElsewhere' : 'settingsIntegrations.stravaEnded', {
										date: formatDate(stravaEnd.at),
									})}
								</p>
							{/if}
						</div>
						{#if integration.provider === 'strava' && stravaEnd}
							<button
								type="button"
								class="btn-outline btn-sm"
								onclick={handsFocus(closeStravaEnd, '[data-testid="integration-strava"] .btn-connect')}
							>
								{m('planNudge.dismiss')}
							</button>
						{/if}
						{#if integration.connected && integration.lastSync}
							<span class="last-sync">
								{m('settingsIntegrations.lastSynced', { date: new Date(integration.lastSync).toLocaleDateString(activeFormatLocale(), {
									day: 'numeric',
									month: 'short',
									hour: '2-digit',
									minute: '2-digit',
								}) })}
							</span>
						{/if}
						<div class="live-region" role="status">
							{#if stravaJustConnected && integration.connected && integration.provider === 'strava'}
								<p class="sync-note" data-testid="strava-first-import-reach">
									{m('settingsIntegrations.stravaFirstImportReach')}
								</p>
							{/if}
						</div>
						{#if integration.connected && integration.provider === 'strava'}
							<p class="sync-note">
								{m('settingsIntegrations.syncNotePrefix')}<strong>{m('settingsIntegrations.syncNoteBold')}</strong>{m('settingsIntegrations.syncNoteSuffix')}
							</p>
						{/if}
						<div class="live-region" role="status">
							{#if stravaPartial && integration.connected && integration.provider === 'strava'}
								<p class="sync-partial" data-testid="strava-partial-note">
									{stravaPartial.resumable
										? m('settingsIntegrations.stravaSyncPartialNoteResumable')
										: m('settingsIntegrations.stravaSyncPartialNote')}
								</p>
							{/if}
						</div>
						<div class="live-region" role="status">
							{#if stravaTracksOwed > 0 && integration.connected && integration.provider === 'strava'}
								<p class="sync-partial" data-testid="strava-tracks-owed">
									{m('settingsIntegrations.stravaTracksOwed', { count: stravaTracksOwed })}
								</p>
							{/if}
						</div>
						<div class="live-region" role="status">
							{#if integration.connected && integration.provider === 'strava'}
								<RunsInTrashNote count={stravaTrashed} />
							{/if}
						</div>
					</div>
					<div class="btn-group">
						{#if integration.connected && integration.provider === 'strava'}
							<label class="lookback">
								<span class="sr-only">{m('settingsIntegrations.stravaLookbackLabel')}</span>
								<select
									bind:value={stravaLookbackDays}
									disabled={integration.loading}
									data-testid="strava-lookback"
								>
									{#each STRAVA_LOOKBACK_OPTIONS as days (days)}
										<option value={days}>
											{m(`settingsIntegrations.stravaLookback${days}` as MessageKey)}
										</option>
									{/each}
								</select>
							</label>
							<button
								class="btn btn-sync"
								aria-disabled={integration.loading}
								onclick={() => handleSyncStrava(integration)}
							>
								{integration.loading ? m('settingsIntegrations.syncing') : m('settingsIntegrations.syncNow')}
							</button>
						{/if}
						<button
							class={[
								'btn',
								{
									'btn-disconnect': integration.connected,
									'btn-connect': !integration.connected,
								},
							]}
							aria-disabled={integration.loading}
							onclick={() => toggle(integration)}
						>
							{#if integration.loading}
								...
							{:else}
								{integration.connected ? m('settingsIntegrations.disconnect') : m('settingsIntegrations.connect')}
							{/if}
						</button>
					</div>
				</div>
			{/each}
			</div>
		</section>
		{/if}

		<ParkrunBarcodeCard storedNumber={auth.user?.parkrun_number ?? null} />

		<PlanCalendarFeedCard />

		<div id={settingRowId('connectedApps.heading')}>
			<ConnectedAppsCard />
		</div>

		<section class="card bulk-import">
			<div class="title-row">
				<h2 id={settingRowId('settingsIntegrations.garminBulkHeading')}>{m('settingsIntegrations.garminBulkHeading')}</h2>
				<InfoTip
					label={m('settingsIntegrations.infoAbout', { name: 'Garmin' })}
					title={m('settingsIntegrations.garminBulkHeading')}
					body={m('settingsIntegrations.garminBulkInfo')}
					testId="info-garmin-bulk"
				/>
			</div>
			<p class="card-sub">
				{m('settingsIntegrations.garminBulkFrag1')}<code>.fit</code>{m('settingsIntegrations.garminBulkFrag2')}<code>.zip</code>{m('settingsIntegrations.garminBulkFrag3')}<a href="https://www.garmin.com/account/datamanagement/exportdata/" target="_blank" rel="noopener noreferrer"
					>{m('settingsIntegrations.garminBulkLink')}</a
				>{m('settingsIntegrations.garminBulkFrag4')}<code>.fit</code>{m('settingsIntegrations.garminBulkFrag5')}<code>.gpx</code> /
				<code>.tcx</code>{m('settingsIntegrations.garminBulkFrag6')}
			</p>
			<button
				type="button"
				class="zip-btn"
				aria-disabled={stravaImport.running || garminProgress !== null}
				onclick={() => chooseZip(garminFileInput)}
			>
				{m('settingsIntegrations.chooseGarminExport')}
			</button>
			<input
				bind:this={garminFileInput}
				type="file"
				accept=".fit,.zip,application/octet-stream,application/zip"
				onchange={handleGarminSelect}
				style="display: none"
			/>
			<div class="live-region" role="status">
				{#if garminHeartRateDropped > 0}
					<HealthConsentNotice
						testid="garmin-hr-dropped"
						message={m('healthConsent.importHeartRateDropped', { count: garminHeartRateDropped })}
					/>
				{/if}
			</div>
			<div class="live-region" role="status"><RunsInTrashNote count={garminTrashed} /></div>
			<div class="live-region" role="status">
				{#if garminOtherSports + garminNoActivity > 0}
					<div class="garmin-maps" data-testid="garmin-import-left-out">
						{#if garminOtherSports > 0}
							<p>{m('settingsIntegrations.garminOtherSports', { count: garminOtherSports })}</p>
						{/if}
						{#if garminNoActivity > 0}
							<p>{m('settingsIntegrations.garminNoActivity', { count: garminNoActivity })}</p>
						{/if}
					</div>
				{/if}
			</div>
			<div class="live-region" role="status">
				{#if garminMaps}
					<div class="garmin-maps" data-testid="garmin-import-maps">
						{#if garminMaps.filledMaps > 0}
							<p>{m('settingsIntegrations.stravaResultFilledMaps', { count: garminMaps.filledMaps })}</p>
						{/if}
						<ImportMapNotes report={garminMaps} testid="garmin-import" />
					</div>
				{/if}
			</div>
			<div class="live-region" role="status">
				{#if garminFilledHeartRate + garminMissingHeartRate > 0}
					<div class="garmin-maps" data-testid="garmin-import-heart-rate">
						{#if garminFilledHeartRate > 0}
							<p>{m('settingsIntegrations.stravaResultFilledHeartRate', { count: garminFilledHeartRate })}</p>
						{/if}
						{#if garminMissingHeartRate > 0}
							<p>{m('settingsIntegrations.stravaResultMissingHeartRate', { count: garminMissingHeartRate })}</p>
						{/if}
					</div>
				{/if}
			</div>
			{#if garminError}
				<p class="zip-error" role="alert">{garminError}</p>
			{/if}
			{#if garminProgress}
				<div class="zip-progress">
					{#if garminProgress.total > 0}
						<div class="zip-bar">
							<div
								class="zip-bar-fill"
								style="width: {Math.min(
									100,
									Math.round(
										(garminDone(garminProgress) /
											garminProgress.total) *
											100,
									),
								)}%"
							></div>
						</div>
					{/if}
					<p class="zip-status">
						{#if garminProgress.total === 0}
							{garminProgress.currentName ?? '…'}
						{:else}
							{m('settingsIntegrations.progressDone', { done: garminDone(garminProgress), total: garminProgress.total })} · {m('settingsIntegrations.progressImported', { imported: garminProgress.imported })} ·
							{m('settingsIntegrations.progressSkipped', { skipped: garminProgress.skipped })}{garminProgress.failed
								? ` · ${m('settingsIntegrations.progressFailed', { failed: garminProgress.failed })}`
								: ''}
							{#if garminProgress.currentName}
								<br /><span class="zip-current">{garminProgress.currentName}</span>
							{/if}
						{/if}
					</p>
				</div>
			{/if}
			{#if garminFailures}
				<ImportFailureReport
					log={garminFailures}
					provider="garmin"
					ondismiss={() => (garminFailures = null)}
				/>
			{/if}
		</section>

		<RestoreBackupCard />

		{#each visibleRace as gated (gated.spec.provider)}
			<section class="card runsignup-card" data-testid="{gated.spec.provider}-card">
				<div class="integration-icon" data-provider={gated.spec.provider} aria-hidden="true">
					<span class="material-symbols">{gated.spec.icon}</span>
				</div>
				<div class="runsignup-body">
					<div class="title-row">
						<h2>{m(`integrations.${gated.spec.provider}` as MessageKey)}</h2>
						<InfoTip
							label={m('settingsIntegrations.infoAbout', { name: gated.spec.name })}
							title={gated.spec.name}
							body={m(`integrations.${gated.spec.provider}Info` as MessageKey)}
							testId="info-{gated.spec.provider}"
						/>
					</div>
					<p class="card-sub">{m(`integrations.${gated.spec.provider}Connect` as MessageKey)}</p>
					<a class="btn btn-connect" href="/races" data-testid="{gated.spec.provider}-open">
						{m(`integrations.${gated.spec.provider}Open` as MessageKey)}
					</a>
				</div>
			</section>
		{/each}
	{/if}
</div>

<ConfirmDialog
	open={confirmingDisconnect !== null}
	title={m('settingsIntegrations.disconnectDialogTitle')}
	message={confirmingDisconnect !== null
		? m('settingsIntegrations.disconnectDialogMessage', { name: uiFor(confirmingDisconnect).name })
		: ''}
	confirmLabel={m('settingsIntegrations.disconnect')}
	danger
	onconfirm={performDisconnect}
	oncancel={() => (confirmingDisconnect = null)}
/>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		max-width: 64rem;
	}

	.provider-section { margin-bottom: var(--space-xl); }
	:global(.integrations-section-head) {
		margin-bottom: var(--space-md);
	}

	/* Empty-state card — matches /u/[id]'s shape. */
	.integrations-empty {
		margin-bottom: var(--space-xl);
	}

	/* Skeletons */
	.skeleton-stack { display: flex; flex-direction: column; gap: var(--space-md); }
	.skel-row {
		display: flex;
		align-items: center;
		gap: var(--space-lg);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-lg);
		pointer-events: none;
	}
	.skel-info { flex: 1; display: flex; flex-direction: column; gap: 0.5rem; }
	.sr-only {
		position: absolute;
		width: 1px;
		height: 1px;
		padding: 0;
		margin: -1px;
		overflow: hidden;
		clip: rect(0, 0, 0, 0);
		white-space: nowrap;
		border: 0;
	}

	.integration-list {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}

	.integration-card {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-md) var(--space-lg);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-lg);
		transition: all var(--transition-fast);
	}

	.integration-card.connected {
		border-color: var(--color-secondary);
		border-inline-start: 3px solid var(--color-secondary);
	}

	.integration-icon {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		width: 2.75rem;
		height: 2.75rem;
		border-radius: var(--radius-md);
		background: var(--color-bg-tertiary);
		color: var(--color-text-secondary);
		flex-shrink: 0;
	}
	.integration-icon .material-symbols {
		font-family: 'Material Symbols Outlined';
		font-size: 1.4rem;
	}
	/* The disc keeps the provider's brand hue; the glyph takes the theme-keyed
	   --provider-<x>-ink rung beside it. A brand's MARK is fixed by the brand,
	   its hue reused as our ink is not — and on the card these actually land on
	   the frozen inks failed 1.4.11 in one theme each (Strava 2.921:1 light,
	   ultrasignup 2.690 and chronotrack 2.886 dark, decisions § 529). */
	.integration-icon[data-provider="strava"] {
		background: rgba(252, 76, 2, 0.12);
		color: var(--provider-strava-ink);
	}
	.integration-icon[data-provider="garmin"] {
		background: rgba(0, 119, 200, 0.12);
		color: var(--provider-garmin-ink);
	}
	.integration-icon[data-provider="healthkit"] {
		background: rgba(252, 61, 90, 0.12);
		color: var(--provider-healthkit-ink);
	}
	.integration-icon[data-provider="runsignup"] {
		background: rgba(217, 142, 207, 0.14);
		color: var(--provider-runsignup-ink);
	}

	.integration-icon[data-provider="chronotrack"] {
		background: rgba(56, 142, 142, 0.14);
		color: var(--provider-chronotrack-ink);
	}

	.runsignup-card {
		display: flex;
		gap: var(--space-md);
		align-items: flex-start;
	}
	.runsignup-body {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		align-items: flex-start;
	}
	.runsignup-body h2 { margin: 0; }

	.integration-info {
		flex: 1;
		min-width: 0;
	}

	h3 {
		font-size: 1rem;
		font-weight: 600;
		margin-bottom: 0.125rem;
	}

	p {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}

	.last-sync {
		display: block;
		font-size: 0.75rem;
		color: var(--color-secondary-text);
		margin-top: var(--space-xs);
	}

	.btn-connect {
		background: var(--color-primary);
		color: var(--color-on-primary);
		border: none;
	}

	.btn-connect:hover:not(:disabled) {
		background: var(--color-primary-hover);
	}

	.btn-disconnect {
		background: transparent;
		border: 1.5px solid var(--color-border);
		color: var(--color-text-secondary);
	}

	.btn-disconnect:hover:not(:disabled) {
		border-color: var(--color-danger);
		color: var(--color-danger-text);
	}
	.btn-group {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs);
	}
	.btn-sync {
		background: var(--color-secondary, var(--color-primary));
		color: white;
		border: none;
	}
	.btn-sync:hover:not(:disabled):not([aria-disabled='true']) {
		filter: brightness(1.08);
	}
	.card {
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		padding: var(--space-lg);
		margin-top: var(--space-xl);
	}
	.card.first-card {
		margin: 0 0 var(--space-xl);
	}
	.card h2 {
		font-size: 1rem;
		font-weight: 700;
		margin: 0 0 var(--space-xs);
	}
	/* The heading and its (i) sit side by side in a row rather than the tip
	   nesting inside the heading, where its "About …" label would be read
	   as part of the heading's name (info_tip_placement_guard.test.ts). The
	   row takes over the margin each heading carried, so it must follow
	   `.card h2` for the reset below to win. */
	.title-row {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
	}
	.title-row > h2,
	.title-row > h3 {
		margin: 0;
	}
	.integration-info .title-row {
		margin-bottom: 0.125rem;
	}
	.card .title-row {
		margin: 0 0 var(--space-xs);
	}
	.card-sub {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		margin: 0 0 var(--space-md);
		line-height: 1.45;
	}
	.sync-note {
		font-size: 0.78rem;
		color: var(--color-text-secondary);
		margin: var(--space-sm) 0 0;
		line-height: 1.4;
	}
	.sync-partial {
		font-size: 0.78rem;
		color: var(--color-warning-text);
		margin: var(--space-xs) 0 0;
		line-height: 1.4;
		font-weight: 600;
	}
	.lookback select {
		padding: 0.4rem 0.5rem;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		color: var(--color-text);
		font-family: inherit;
		font-size: 0.85rem;
	}
	.card-sub a {
		color: var(--color-primary-text);
	}
	.zip-btn {
		display: inline-block;
		padding: 0.5rem 0.9rem;
		background: var(--color-primary);
		color: var(--color-on-primary);
		border: none;
		border-radius: var(--radius-md);
		font-family: inherit;
		font-size: 0.85rem;
		font-weight: 600;
		cursor: pointer;
	}
	.zip-btn:hover { filter: brightness(1.05); }
	.garmin-maps {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin-top: var(--space-md);
		font-size: 0.85rem;
	}
	.garmin-maps p {
		margin: 0;
	}
	.zip-error {
		margin: var(--space-sm) 0 0;
		font-size: 0.85rem;
		color: var(--color-danger-text);
	}
	.zip-progress {
		margin-top: var(--space-md);
	}
	.zip-bar {
		width: 100%;
		height: 6px;
		background: var(--color-fill-subtle);
		border-radius: 999px;
		overflow: hidden;
	}
	.zip-bar-fill {
		height: 100%;
		background: var(--color-primary);
		transition: width 150ms linear;
	}
	.zip-status {
		margin: 0.5rem 0 0;
		font-size: 0.8rem;
		color: var(--color-text-secondary);
	}
	.zip-current {
		color: var(--color-text-tertiary);
		font-size: 0.75rem;
	}
</style>
