<script lang="ts">
	import { settingRowId } from '#lib/settings/settings_search.ts';
	import ListRow from '#lib/components/ListRow.svelte';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { effective, peekCachedSettings, updateUniversal } from '#lib/settings/settings.ts';
	import { SettingsNotAppliedError } from '#lib/settings/settings_write.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import {
		setDiscoverableArea,
		clearDiscoverableArea,
		fetchMyDiscoverableArea,
		fetchMyProfilePrivate,
		setProfilePrivate,
		fetchMyDmReadReceipts,
		setDmReadReceipts,
		fetchMyDmRequests,
		setDmRequests,
	} from '#lib/core/data.ts';
	import { NEARBY_RUNNERS_ENABLED } from '#lib/social/nearby_flag.ts';
	import { geocodePlace } from '#lib/routes/geocoding.ts';
	import { MIN_PLACE_QUERY_LENGTH } from '#lib/routes/geocoding_math.ts';
	import { ZONES_FROM_KEY } from '#lib/settings/zone_changes.ts';
	import { PRIVACY_ZONES_KEY, effectiveZoneRadius, type PrivacyZone } from '#lib/routes/privacy.ts';
	import Modal from '#lib/components/Modal.svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { consent } from '#lib/settings/consent.svelte.ts';
	import { createPrefsPage } from '#lib/settings/prefs_page.svelte.ts';
	import { withoutZone } from '#lib/settings/zone_removal.ts';
	import PrefsPage from '#lib/components/settings/PrefsPage.svelte';
	import StreamerOverlayCard from '#lib/components/StreamerOverlayCard.svelte';

	let privacyDefault = $state<'public' | 'followers' | 'private'>('followers');
	let stravaAutoShare = $state(false);
	// Default true for back-compat: every existing account stays findable until
	// it opts out. The `search_user_profiles` RPC reads the same key.
	let discoverableInSearch = $state(true);
	let discoverableNearby = $state(false);
	// A column on user_profiles, not a prefs key: RLS and the public views read
	// it (decisions § 1967), so it is written straight to the profile row.
	let profilePrivate = $state(false);
	let profilePrivateSaving = $state(false);
	// A column on user_settings, not a prefs key: the server reads it when a
	// message is marked read (migration 20271113000001).
	let readReceipts = $state(true);
	let readReceiptsSaving = $state(false);
	let messageRequests = $state(true);
	let messageRequestsSaving = $state(false);
	let nearbyAreaLabel = $state<string | null>(null);
	let nearbyAreaFailed = $state(false);
	let nearbyAreaInput = $state('');
	let nearbySavingArea = $state(false);

	// Privacy zones — geofences clipped from public track renders.
	let privacyZones = $state<PrivacyZone[]>([]);
	let showZonePicker = $state(false);
	// PrivacyZonePicker pulls in maplibre-gl (~250KB gz). Lazy-load it the first
	// time the picker opens so a visit to this page doesn't ship the map engine
	// in its initial chunk.
	let PrivacyZonePicker = $state<typeof import('#lib/components/PrivacyZonePicker.svelte').default | null>(null);
	async function openZonePicker() {
		if (!PrivacyZonePicker) {
			PrivacyZonePicker = (await import('#lib/components/PrivacyZonePicker.svelte')).default;
		}
		showZonePicker = true;
	}

	// Work the save queue cannot see: a column write in flight, a zone list
	// being written, the zone picker or the remove dialog open. A change made
	// elsewhere waits for all of it (decisions § 3573).
	const editingHere = $derived.by(
		() =>
			profilePrivateSaving ||
			readReceiptsSaving ||
			messageRequestsSaving ||
			nearbySavingArea ||
			zonesSaving > 0 ||
			showZonePicker ||
			zoneToRemove !== null,
	);
	// Told when such work begins as well as when it ends: a read that was out
	// across a whole write may hold the value from before it.
	$effect(() => {
		void editingHere;
		prefs.editEnded();
	});

	const prefs = createPrefsPage(async ({ settings }) => {
		let area: { label: string | null } | null = null;
		if (NEARBY_RUNNERS_ENABLED) {
			try {
				area = { label: await fetchMyDiscoverableArea() };
			} catch (e) {
				console.error('settings/privacy: nearby area read failed', e);
			}
		}
		const isPrivate = await fetchMyProfilePrivate();
		const receipts = await fetchMyDmReadReceipts();
		const requests = await fetchMyDmRequests();
		return () => {
			privacyDefault = effective(settings, 'privacy_default', 'private') ?? 'private';
			stravaAutoShare = effective(settings, 'strava_auto_share', false) ?? false;
			discoverableInSearch = effective(settings, 'discoverable_in_search', true) ?? true;
			discoverableNearby = effective(settings, 'discoverable_nearby', false) ?? false;
			if (NEARBY_RUNNERS_ENABLED) {
				if (area) nearbyAreaLabel = area.label;
				nearbyAreaFailed = area === null;
			}
			privacyZones = effective<PrivacyZone[]>(settings, PRIVACY_ZONES_KEY) ?? [];
			profilePrivate = isPrivate;
			readReceipts = receipts;
			messageRequests = requests;
		};
	}, { editing: () => editingHere });

	async function saveMessageRequests() {
		if (messageRequestsSaving) return;
		const next = messageRequests;
		messageRequestsSaving = true;
		try {
			await setDmRequests(next);
		} catch (e) {
			messageRequests = !next;
			showToast(m('prefs.messageRequestsFailed', { error: errorCopy(e, m, 'prefs.messageRequestsFailed') }), 'error');
		} finally {
			messageRequestsSaving = false;
		}
	}

	async function saveReadReceipts() {
		if (readReceiptsSaving) return;
		const next = readReceipts;
		readReceiptsSaving = true;
		try {
			await setDmReadReceipts(next);
		} catch (e) {
			readReceipts = !next;
			showToast(m('prefs.readReceiptsFailed', { error: errorCopy(e, m, 'prefs.readReceiptsFailed') }), 'error');
		} finally {
			readReceiptsSaving = false;
		}
	}

	// A refused write must not read as saved: the switch is a promise about who
	// sees the runner's activity, so the checkbox rolls back on failure.
	async function saveProfilePrivate() {
		if (profilePrivateSaving) return;
		const next = profilePrivate;
		profilePrivateSaving = true;
		try {
			await setProfilePrivate(next);
		} catch (e) {
			profilePrivate = !next;
			showToast(m('prefs.privateProfileFailed', { error: errorCopy(e, m, 'prefs.privateProfileFailed') }), 'error');
		} finally {
			profilePrivateSaving = false;
		}
	}

	// Opt-in "runners nearby" area (issue #466). Geocodes the typed place to a
	// coarse centroid via MapTiler (same path as ClubEditor), then hands it to
	// the definer RPC which rounds it to ~1 km before storing. Never live GPS.
	async function saveNearbyArea() {
		const q = nearbyAreaInput.trim();
		if (q.length < MIN_PLACE_QUERY_LENGTH || nearbySavingArea) return;
		nearbySavingArea = true;
		try {
			const outcome = await geocodePlace(q);
			if (outcome.status === 'too_short' || outcome.status === 'aborted') return;
			if (outcome.status === 'unavailable') {
				showToast(m('discover.nearUnavailable'), 'error');
				return;
			}
			const place = outcome.place;
			if (!place) {
				showToast(m('prefs.nearbyAreaNotFound'), 'error');
				return;
			}
			const stored = await setDiscoverableArea(place.center.lng, place.center.lat, q);
			nearbyAreaLabel = stored ?? q;
			nearbyAreaInput = '';
			showToast(m('prefs.nearbyAreaSaved'), 'success');
		} catch (e) {
			showToast(m('prefs.nearbyAreaFailed', { error: errorCopy(e, m, 'prefs.nearbyAreaFailed') }), 'error');
		} finally {
			nearbySavingArea = false;
		}
	}

	async function clearNearbyArea() {
		if (nearbySavingArea) return;
		nearbySavingArea = true;
		try {
			await clearDiscoverableArea();
			nearbyAreaLabel = null;
			showToast(m('prefs.nearbyAreaCleared'), 'success');
		} catch (e) {
			showToast(m('prefs.nearbyAreaFailed', { error: errorCopy(e, m, 'prefs.nearbyAreaFailed') }), 'error');
		} finally {
			nearbySavingArea = false;
		}
	}

	// A refused zone write must never look like a saved one: the whole point of
	// the zone is that the area is clipped out of every public share, and a
	// runner who believes their home is hidden when it isn't is the worst
	// outcome on this page.
	let zonesSaving = $state(0);
	async function persistZones(next: PrivacyZone[]) {
		if (!auth.user) return;
		zonesSaving++;
		try {
			// Projected field by field on the way into the jsonb bag, which pins
			// what a zone persists as: § 33 makes that a privacy contract, so a
			// field later added to `PrivacyZone` has to be admitted here rather
			// than riding along.
			const stored = (zones: PrivacyZone[]) =>
				zones.map((z) => ({ lat: z.lat, lng: z.lng, radius_m: effectiveZoneRadius(z) }));
			let queued = false;
			await updateUniversal(
				auth.user.id,
				{ [PRIVACY_ZONES_KEY]: stored(next), [ZONES_FROM_KEY]: stored(privacyZones) },
				() => (queued = true),
			);
			if (queued) showToast(m('prefs.zonesSavedOnBrowser'), 'info', 8000);
			privacyZones = effective<PrivacyZone[]>(peekCachedSettings(auth.user.id), PRIVACY_ZONES_KEY) ?? next;
		} catch (e) {
			if (e instanceof SettingsNotAppliedError && auth.user) {
				privacyZones = effective<PrivacyZone[]>(peekCachedSettings(auth.user.id), PRIVACY_ZONES_KEY) ?? [];
			}
			showToast(m('prefs.zoneSaveFailed', { error: errorCopy(e, m, 'prefs.zoneSaveFailed') }), 'error');
		} finally {
			zonesSaving--;
		}
	}

	async function addZone(zone: PrivacyZone) {
		showZonePicker = false;
		await persistZones([...privacyZones, zone]);
	}

	// Removing a privacy zone re-exposes that area on every public share, so it
	// confirms first (the write persists immediately via persistZones).
	// The dialog holds the zone itself, and a zone no longer in the list is
	// already gone, so nothing is written for it.
	let zoneToRemove = $state<PrivacyZone | null>(null);
	async function removeZone(zone: PrivacyZone) {
		const next = withoutZone(privacyZones, zone);
		if (next) await persistZones(next);
	}
</script>

<PrefsPage heading={m('prefs.privacySharingHeading')} tagline={m('prefs.privacyTagline')} page={prefs}>
	<section class="card">
		<SectionHeader id={settingRowId('prefs.yourRunsHeading')} label={m('prefs.yourRunsHeading')} class="prefs-section-head" />
		<div class="form-stack">
			<div class="field">
				<label id={settingRowId('prefs.defaultVisibility')} class="field">
					<span class="label-text">{m('prefs.defaultVisibility')}</span>
					<select bind:value={privacyDefault} onchange={() => prefs.save({ privacy_default: privacyDefault })} aria-describedby="default-visibility-hint">
						<option value="public">{m('prefs.visibilityPublic')}</option>
						<option value="followers">{m('prefs.visibilityFollowers')}</option>
						<option value="private">{m('prefs.visibilityPrivate')}</option>
					</select>
				</label>
				<p class="hint" id="default-visibility-hint">{m('prefs.defaultVisibilityHint')}</p>
			</div>
			<ListRow
				kind="toggle"
				id={settingRowId('prefs.autoPushStrava')}
				title={m('prefs.autoPushStrava')}
				subtitle={m('prefs.autoPushStravaHint')}
				bind:checked={stravaAutoShare}
				onchange={() => prefs.save({ strava_auto_share: stravaAutoShare })}
			/>
		</div>
	</section>

	<section class="card">
		<SectionHeader id={settingRowId('prefs.beingFoundHeading')} label={m('prefs.beingFoundHeading')} class="prefs-section-head" />
		<div class="form-stack">
			<ListRow
				kind="toggle"
				id={settingRowId('prefs.privateProfile')}
				title={m('prefs.privateProfile')}
				subtitle={m('prefs.privateProfileHint')}
				testid="private-profile-toggle"
				bind:checked={profilePrivate}
				busy={profilePrivateSaving}
				onchange={saveProfilePrivate}
			/>
			{#if profilePrivate}
				<a id={settingRowId('prefs.followRequestsLink')} class="link-row" href="/follow-requests">{m('prefs.followRequestsLink')}</a>
			{/if}
			<ListRow
				kind="toggle"
				id={settingRowId('prefs.showInSearch')}
				title={m('prefs.showInSearch')}
				subtitle={m('prefs.showInSearchHint')}
				bind:checked={discoverableInSearch}
				onchange={() => prefs.save({ discoverable_in_search: discoverableInSearch })}
			/>
			{#if NEARBY_RUNNERS_ENABLED}
				<ListRow
					kind="toggle"
					id={settingRowId('prefs.discoverableNearby')}
					title={m('prefs.discoverableNearby')}
					subtitle={m('prefs.discoverableNearbyHint')}
					bind:checked={discoverableNearby}
					onchange={() => prefs.save({ discoverable_nearby: discoverableNearby })}
				/>
				<div id={settingRowId('prefs.nearbyAreaLabel')} class="nearby-area">
					<label class="label-text" for="nearby-area-input">{m('prefs.nearbyAreaLabel')}</label>
					<p class="hint" id="nearby-area-status" data-testid="nearby-area-status">
						{nearbyAreaFailed
							? m('runs.loadFailed')
							: nearbyAreaLabel
								? m('prefs.nearbyAreaCurrent', { label: nearbyAreaLabel })
								: m('prefs.nearbyAreaNone')}
					</p>
					<div class="nearby-area-row">
						<input
							id="nearby-area-input"
							type="text"
							bind:value={nearbyAreaInput}
							placeholder={m('prefs.nearbyAreaPlaceholder')}
							aria-describedby="nearby-area-status"
						/>
						<button
							type="button"
							class="btn btn-outline btn-sm"
							aria-disabled={nearbySavingArea || (nearbyAreaInput.trim().length < MIN_PLACE_QUERY_LENGTH)}
							onclick={saveNearbyArea}
						>
							{m('prefs.nearbyAreaSet')}
						</button>
						{#if nearbyAreaLabel}
							<button
								type="button"
								class="btn btn-outline btn-sm"
								aria-disabled={nearbySavingArea}
								onclick={handsFocus(clearNearbyArea, '.nearby-area-row input')}
							>
								{m('prefs.nearbyAreaClear')}
							</button>
						{/if}
					</div>
				</div>
			{/if}
		</div>
	</section>

	<section class="card">
		<SectionHeader id={settingRowId('prefs.messagesHeading')} label={m('prefs.messagesHeading')} class="prefs-section-head" />
		<div class="form-stack">
			<ListRow
				kind="toggle"
				id={settingRowId('prefs.readReceipts')}
				title={m('prefs.readReceipts')}
				subtitle={m('prefs.readReceiptsHint')}
				testid="read-receipts-toggle"
				bind:checked={readReceipts}
				busy={readReceiptsSaving}
				onchange={saveReadReceipts}
			/>
			<ListRow
				kind="toggle"
				id={settingRowId('prefs.messageRequests')}
				title={m('prefs.messageRequests')}
				subtitle={m('prefs.messageRequestsHint')}
				testid="message-requests-toggle"
				bind:checked={messageRequests}
				busy={messageRequestsSaving}
				onchange={saveMessageRequests}
			/>
		</div>
	</section>

	<!-- Privacy zones — clipped from the start and end of public tracks. -->
	<section class="card" id="privacy-zones">
		<SectionHeader id={settingRowId('prefs.privacyZonesHeading')} label={m('prefs.privacyZonesHeading')} class="prefs-section-head" />
		<p class="section-hint">{m('prefs.privacyZonesDesc')}</p>

		{#if privacyZones.length === 0}
			<div class="inline-empty">
				<span class="material-symbols" aria-hidden="true">my_location</span>
				<p>{m('prefs.privacyZonesEmpty')}</p>
			</div>
		{:else}
			<ul class="zone-list">
				{#each privacyZones as zone, idx (idx)}
					<li class="zone-row">
						<div>
							<div class="zone-coords">
								{zone.lat.toFixed(5)}, {zone.lng.toFixed(5)}
							</div>
							<div class="zone-radius">{m('prefs.zoneRadius', { radius: String(effectiveZoneRadius(zone)) })}</div>
						</div>
						<button class="btn btn-outline btn-sm" type="button" onclick={() => (zoneToRemove = zone)}>
							{m('prefs.removeZone')}
						</button>
					</li>
				{/each}
			</ul>
		{/if}

		<div>
			<button class="btn btn-primary" type="button" onclick={openZonePicker}>
				<span class="material-symbols">add</span>
				{m('prefs.addZone')}
			</button>
		</div>
	</section>

	<StreamerOverlayCard />

	<!-- Telemetry consent (Sentry). Mirrors the cookie banner's accept/reject
	     choice so a returning runner can withdraw an earlier acceptance per
	     GDPR Art 7(3) / Art 21. hooks.server.ts + hooks.client.ts gate Sentry
	     on this state. -->
	<section class="card">
		<SectionHeader id={settingRowId('prefs.telemetryHeading')} label={m('prefs.telemetryHeading')} class="prefs-section-head" />
		<p class="section-desc" id="telemetry-desc">{m('prefs.telemetryDesc')}</p>
		<label id={settingRowId('prefs.telemetryConsent')} class="consent-checkbox">
			<input
				type="checkbox"
				checked={consent.choice === 'accepted'}
				aria-describedby="telemetry-desc"
				onchange={(e) => {
					const enabled = (e.currentTarget as HTMLInputElement).checked;
					consent.set(enabled ? 'accepted' : 'rejected');
					showToast(
						enabled ? m('prefs.telemetryEnabledToast') : m('prefs.telemetryDisabledToast'),
						'success',
					);
				}}
			/>
			<span>{m('prefs.telemetryConsent')}</span>
		</label>
		{#if consent.timestamp}
			<p class="section-hint">
				{m('prefs.choiceRecordedOn', { date: new Date(consent.timestamp).toLocaleDateString() })}
			</p>
		{/if}
	</section>
</PrefsPage>

<Modal
	open={showZonePicker}
	title={m('prefs.addZoneModalTitle')}
	onclose={() => (showZonePicker = false)}
	wide
>
	{#if PrivacyZonePicker}
		<PrivacyZonePicker oncreated={addZone} oncancel={() => (showZonePicker = false)} />
	{/if}
</Modal>

<ConfirmDialog
	open={zoneToRemove !== null}
	title={m('prefs.removeZoneTitle')}
	message={m('prefs.removeZoneMessage')}
	confirmLabel={m('prefs.removeZone')}
	onconfirm={() => {
		const zone = zoneToRemove;
		zoneToRemove = null;
		if (zone !== null) return removeZone(zone);
	}}
	oncancel={() => (zoneToRemove = null)}
	danger
/>

<style>
	.inline-empty {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-md);
		background: var(--color-bg-tertiary);
		border-radius: var(--radius-md);
		margin-bottom: var(--space-md);
	}
	.inline-empty .material-symbols {
		font-family: 'Material Symbols Outlined';
		font-size: 1.4rem;
		color: var(--color-text-tertiary);
		flex-shrink: 0;
	}
	.inline-empty p {
		margin: 0;
		font-size: 0.88rem;
		color: var(--color-text-secondary);
		line-height: 1.4;
	}
	.link-row { font-size: 0.9rem; margin-inline-start: 1.75rem; }
	.nearby-area { margin-top: var(--space-sm); }
	.nearby-area .hint { margin: 0 0 var(--space-xs); }
	.nearby-area-row { display: flex; flex-wrap: wrap; gap: var(--space-sm); align-items: center; }
	.nearby-area-row input { flex: 1 1 14rem; width: auto; }
	.zone-list { list-style: none; padding: 0; margin: 0 0 var(--space-md) 0; display: flex; flex-direction: column; gap: var(--space-sm); }
	.zone-row { display: flex; align-items: center; justify-content: space-between; gap: var(--space-md); padding: var(--space-sm) var(--space-md); background: var(--color-bg-tertiary); border-radius: var(--radius-md); }
	.zone-coords { font-variant-numeric: tabular-nums; font-weight: 600; }
	.zone-radius { font-size: 0.85rem; color: var(--color-text-secondary); }
</style>
