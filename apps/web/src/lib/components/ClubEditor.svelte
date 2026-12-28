<script lang="ts">
	import { charLimit } from '#lib/util/char_limit.svelte.ts';
	import { clubLacksPoint, createClub, updateClub } from '#lib/core/data.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { geocodePlace } from '#lib/routes/geocoding.ts';
	import type { Club, JoinPolicy } from '#lib/types.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { joinPolicyLabel } from '#lib/i18n/enum_labels.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { onDestroy, untrack } from 'svelte';
	import { trackDirty } from '#lib/core/form_dirty.ts';
	import { TEXT_LIMITS } from '#lib/core/text_limits.ts';
	import { clubNameNamesSomething } from '#lib/social/club_slug.ts';
	import { clubPlaceFields } from '#lib/social/club_place.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import UnsavedChangesGuard from './UnsavedChangesGuard.svelte';

	interface Props {
		/// When set, the editor edits this club instead of creating a new one.
		existing?: Club;
		initialName?: string;
		initialLocation?: string;
		oncreated?: (club: { slug: string; id: string }) => void;
		onsaved?: () => void;
		oncancel?: () => void;
	}
	let { existing, initialName, initialLocation, oncreated, onsaved, oncancel }: Props = $props();

	let name = $state(untrack(() => existing?.name ?? initialName ?? ''));
	let description = $state(untrack(() => existing?.description ?? ''));
	let location = $state(untrack(() => existing?.location_label ?? initialLocation ?? ''));
	let visibility = $state<'public' | 'private'>(
		untrack(() => (existing && !existing.is_public ? 'private' : 'public'))
	);
	let joinPolicy = $state<JoinPolicy>(untrack(() => existing?.join_policy ?? 'open'));
	let requireWaiver = $state(untrack(() => existing?.requires_activity_waiver ?? false));
	let websiteUrl = $state(untrack(() => existing?.website_url ?? ''));
	let instagramUrl = $state(untrack(() => existing?.instagram_url ?? ''));
	let stravaUrl = $state(untrack(() => existing?.strava_url ?? ''));
	let facebookUrl = $state(untrack(() => existing?.facebook_url ?? ''));
	let busy = $state(false);
	// The location could not be looked up, so the organiser is asked whether to
	// try again or save the club off the map.
	let placeOutage = $state(false);

	// Closing the form during the lookup must not save it afterwards.
	let closed = false;
	onDestroy(() => (closed = true));

	const dirty = trackDirty(() => ({
		name,
		description,
		location,
		visibility,
		joinPolicy,
		requireWaiver,
		websiteUrl,
		instagramUrl,
		stravaUrl,
		facebookUrl,
	}));

	$effect(() => {
		// Private clubs don't appear in Browse; 'request' makes no sense
		// without discoverability, so invite is the only sensible pairing.
		if (visibility === 'private' && joinPolicy !== 'invite') {
			joinPolicy = 'invite';
		}
		if (visibility === 'public' && joinPolicy === 'invite') {
			joinPolicy = 'open';
		}
	});

	// A map service that never answers must not hold the save. The phone's is
	// `kGeocodingTimeout`.
	const PLACE_LOOKUP_MS = 5_000;
	const AFTER_PLACE = ['[data-testid="club-place-retry"]', '.editor-form button[type="submit"]'];

	async function submit(e?: Event, withoutPlace = false) {
		e?.preventDefault();
		if (!name.trim() || busy) return;
		// A name has to name something. Without this a club called `!!!` was
		// creatable here and refused on the phone, and it landed under the
		// `CLUB_SLUG_FALLBACK` slug — a permanent public URL of `club` for a club
		// whose name spells nothing (decisions § 1338). The predicate is the
		// pair's, not this component's, so the two clients cannot disagree.
		if (!clubNameNamesSomething(name)) {
			showToast(m('clubEditor.errNameNeedsCharacter'), 'error');
			return;
		}
		busy = true;
		placeOutage = false;
		try {
			// The location goes to the geocoder so the club is searchable by
			// region (see `searchClubs` + migration 20260905_001).
			const place = await clubPlaceFields({
				typed: location,
				saved: existing?.location_label,
				withoutPlace,
				lacksPoint: async () =>
					!!existing?.location_label && clubLacksPoint(existing.id, existing.location_label),
				lookup: (label) => geocodePlace(label, AbortSignal.timeout(PLACE_LOOKUP_MS))
			});
			if (closed) return;
			if (place === 'unavailable') {
				placeOutage = true;
				return;
			}
			if (existing) {
				await updateClub(existing.id, {
					name: name.trim(),
					description: description.trim() || null,
					...place,
					is_public: visibility === 'public',
					website_url: websiteUrl,
					instagram_url: instagramUrl,
					strava_url: stravaUrl,
					facebook_url: facebookUrl
				});
				dirty.rebaseline();
				onsaved?.();
				return;
			}
			const club = await createClub({
				name: name.trim(),
				description: description.trim() || undefined,
				...place,
				is_public: visibility === 'public',
				join_policy: joinPolicy,
				requires_activity_waiver: requireWaiver,
				website_url: websiteUrl,
				instagram_url: instagramUrl,
				strava_url: stravaUrl,
				facebook_url: facebookUrl
			});
			dirty.rebaseline();
			oncreated?.(club);
		} catch (e: unknown) {
			showToast(errorCopy(e, m, 'clubEditor.createFailed', 'clubEditor.createFailed'), 'error');
		} finally {
			busy = false;
		}
	}
</script>

<UnsavedChangesGuard isDirty={dirty.isDirty} />

<form onsubmit={submit} class="editor-form">
	{#if existing?.is_verified}
		<p class="field-hint verified-lock" role="note" data-testid="club-editor-verified-lock">
			{m('clubEditor.verifiedLockWarning')}
		</p>
	{/if}
	<div class="field">
		<label>
			<span>{m('clubEditor.name')}</span>
			<input
				type="text"
				bind:value={name}
				placeholder={m('clubEditor.namePlaceholder')}
				required
				{@attach charLimit(TEXT_LIMITS.clubName, () => name)}
				aria-describedby="club-name-hint"
			/>
		</label>
		<span class="field-hint" id="club-name-hint">{m('clubEditor.nameHint')}</span>
	</div>

	<label>
		<span>{m('clubEditor.description')} <span class="optional">{m('clubEditor.optional')}</span></span>
		<textarea
			bind:value={description}
			placeholder={m('clubEditor.descriptionPlaceholder')}
			rows="4"
			{@attach charLimit(TEXT_LIMITS.clubDescription, () => description)}
		></textarea>
	</label>

	<div class="field">
		<label>
			<span>{m('clubEditor.location')} <span class="optional">{m('clubEditor.optional')}</span></span>
			<input
				type="text"
				bind:value={location}
				oninput={() => (placeOutage = false)}
				placeholder={m('clubEditor.locationPlaceholder')}
				{@attach charLimit(TEXT_LIMITS.clubLocationLabel, () => location)}
				aria-describedby="club-location-hint"
			/>
		</label>
		<span class="field-hint" id="club-location-hint">{m('clubEditor.locationHint')}</span>
	</div>

	<fieldset>
		<legend>{m('clubEditor.links')} <span class="optional">{m('clubEditor.optional')}</span></legend>
		<label class="link-field">
			<span>{m('clubEditor.website')}</span>
			<input
				type="url"
				bind:value={websiteUrl}
				placeholder="https://example.com"
				{@attach charLimit(500, () => websiteUrl)}
				inputmode="url"
				aria-describedby="club-links-hint"
			/>
		</label>
		<label class="link-field">
			<span>{m('clubEditor.instagram')}</span>
			<input
				type="url"
				bind:value={instagramUrl}
				placeholder="https://instagram.com/yourclub"
				{@attach charLimit(500, () => instagramUrl)}
				inputmode="url"
				aria-describedby="club-links-hint"
			/>
		</label>
		<label class="link-field">
			<span>{m('clubEditor.strava')}</span>
			<input
				type="url"
				bind:value={stravaUrl}
				placeholder="https://strava.com/clubs/yourclub"
				{@attach charLimit(500, () => stravaUrl)}
				inputmode="url"
				aria-describedby="club-links-hint"
			/>
		</label>
		<label class="link-field">
			<span>{m('clubEditor.facebook')}</span>
			<input
				type="url"
				bind:value={facebookUrl}
				placeholder="https://facebook.com/yourclub"
				{@attach charLimit(500, () => facebookUrl)}
				inputmode="url"
				aria-describedby="club-links-hint"
			/>
		</label>
		<span class="hint" id="club-links-hint">{m('clubEditor.linksHint')}</span>
	</fieldset>

	<fieldset>
		<legend>{m('clubEditor.visibility')}</legend>
		<div class="radio-field">
			<label class="radio">
				<input
					type="radio"
					name="vis"
					checked={visibility === 'public'}
					onchange={() => (visibility = 'public')}
					aria-describedby="club-vis-public-hint"
				/>
				<span><strong>{m('clubEditor.public')}</strong></span>
			</label>
			<span class="hint" id="club-vis-public-hint">{m('clubEditor.publicHint')}</span>
		</div>
		<div class="radio-field">
			<label class="radio">
				<input
					type="radio"
					name="vis"
					checked={visibility === 'private'}
					onchange={() => (visibility = 'private')}
					aria-describedby="club-vis-private-hint"
				/>
				<span><strong>{m('clubEditor.private')}</strong></span>
			</label>
			<span class="hint" id="club-vis-private-hint">{m('clubEditor.privateHint')}</span>
		</div>
	</fieldset>

	{#if visibility === 'public' && !existing}
		<fieldset>
			<legend>{m('clubEditor.whoCanJoin')}</legend>
			<div class="radio-field">
				<label class="radio">
					<input
						type="radio"
						name="policy"
						checked={joinPolicy === 'open'}
						onchange={() => (joinPolicy = 'open')}
						aria-describedby="club-policy-open-hint"
					/>
					<span><strong>{joinPolicyLabel('open')}</strong></span>
				</label>
				<span class="hint" id="club-policy-open-hint">{m('clubEditor.anyoneHint')}</span>
			</div>
			<div class="radio-field">
				<label class="radio">
					<input
						type="radio"
						name="policy"
						checked={joinPolicy === 'request'}
						onchange={() => (joinPolicy = 'request')}
						aria-describedby="club-policy-request-hint"
					/>
					<span><strong>{joinPolicyLabel('request')}</strong></span>
				</label>
				<span class="hint" id="club-policy-request-hint">{m('clubEditor.approvalRequiredHint')}</span>
			</div>
		</fieldset>
	{/if}

	{#if !existing}
		<label class="toggle-row">
			<input type="checkbox" bind:checked={requireWaiver} />
			<span>
				<strong>{m('clubEditor.waiverLabel')}</strong>
				<span class="hint">{m('clubEditor.waiverHint')}</span>
			</span>
		</label>
	{/if}

	{#if placeOutage}
		<div class="place-outage" role="alert" data-testid="club-place-outage">
			<p>{m(existing ? 'clubEditor.placeUnavailableEdit' : 'clubEditor.placeUnavailable')}</p>
			<div class="place-outage-actions">
				<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(() => submit(), AFTER_PLACE)} data-testid="club-place-retry">
					{m('placeSearch.retry')}
				</button>
				<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(() => submit(undefined, true), AFTER_PLACE)} data-testid="club-place-skip">
					{m(existing ? 'clubEditor.saveAnyway' : 'clubEditor.createAnyway')}
				</button>
			</div>
		</div>
	{/if}

	<div class="actions">
		{#if oncancel}
			<button type="button" class="btn btn-secondary" onclick={() => oncancel?.()}>{m('clubEditor.cancel')}</button>
		{/if}
		<button type="submit" class="btn btn-primary" disabled={!name.trim()} aria-disabled={busy}>
			{#if existing}
				{busy ? m('clubEditor.saving') : m('clubEditor.saveChanges')}
			{:else}
				{busy ? m('clubEditor.creating') : m('clubEditor.createClub')}
			{/if}
		</button>
	</div>
</form>

<style>
	.place-outage {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		font-size: 0.85rem;
	}
	.place-outage p {
		margin: 0;
		color: var(--color-danger-text);
	}
	.place-outage-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
</style>
