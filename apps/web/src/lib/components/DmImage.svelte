<script lang="ts">
	import { onDestroy } from 'svelte';
	import { m as tr } from '#lib/i18n/store.svelte.ts';
	import { fetchDmImage, type DmImageView } from '#lib/core/data.ts';
	import {
		DM_IMAGE_FAST_CHECKS,
		DM_IMAGE_SIGNED_URL_REFRESH_LEAD_SECONDS,
		DM_IMAGE_SIGNED_URL_SECONDS,
		dmImageRecheckMs,
	} from '#lib/social/dm_image.ts';
	import { thrownMessage } from '#lib/core/supabase_error.ts';

	let { imageId }: { imageId: string } = $props();
	// The thread's poll hands this component a fresh row object every few
	// seconds. Read through a derived, the effect below re-runs only when the
	// id itself changes, not on every poll.
	const id = $derived(imageId);

	let view = $state<DmImageView | null>(null);
	// The URL the <img> draws from. Each signing is a new URL the browser
	// would download again, and replacing it aborts a download in flight, so
	// it is kept from the first signing and changes only after it failed to
	// load. Only the link takes the renewed URL.
	let src = $state('');
	let srcBad = '';
	let srcRetried = false;
	let painted = false;
	let failed = $state(false);
	let timer: ReturnType<typeof setTimeout> | null = null;
	let checks = 0;
	// Empty once the component is destroyed, so a read still in flight then
	// is dropped instead of starting the timers again.
	let current = '';

	const RENEW_MS = (DM_IMAGE_SIGNED_URL_SECONDS - DM_IMAGE_SIGNED_URL_REFRESH_LEAD_SECONDS) * 1000;

	function stop() {
		if (timer) clearTimeout(timer);
		timer = null;
	}

	function schedule(ms: number, id: string) {
		stop();
		timer = setTimeout(() => void load(id), ms);
	}

	/// A ready photo is signed again only while the tab is in front; coming
	/// back signs at once.
	function scheduleReady(ms: number, id: string) {
		if (document.visibilityState === 'visible') schedule(ms, id);
	}

	/// Counts this check and says when the next one is due.
	function nextCheck(): number {
		return dmImageRecheckMs(++checks);
	}

	async function load(id: string) {
		try {
			const v = await fetchDmImage(id);
			if (id !== current) return;
			failed = v === null;
			view = v;
			if (v?.status === 'pending') schedule(nextCheck(), id);
			if (v?.status !== 'ready' || !v.url) return;
			if (src && src === srcBad && v.url === src) {
				// Signed within the same second, the URL can come back unchanged
				// and the <img> would not try it again.
				scheduleReady(nextCheck(), id);
				return;
			}
			if (!src || src === srcBad) src = v.url;
			if (painted) checks = 0;
			scheduleReady(RENEW_MS, id);
		} catch (e) {
			if (id !== current) return;
			console.error('dm image read failed', thrownMessage(e));
			const next = nextCheck();
			// After the fast phase a photo that never loaded says so, and the
			// slow checks carry on in case the read comes back.
			if (checks >= DM_IMAGE_FAST_CHECKS && view?.status !== 'ready') failed = true;
			if (view?.status === 'ready') scheduleReady(next, id);
			else schedule(next, id);
		}
	}

	// The bytes could not be read from this URL (it lapsed before a lazy
	// image was scrolled to, or the network dropped): sign again at once,
	// then on the recheck cadence if the fresh URL fails too.
	function srcFailed() {
		if (!current) return;
		painted = false;
		srcBad = src;
		if (srcRetried) {
			scheduleReady(nextCheck(), current);
			return;
		}
		srcRetried = true;
		void load(current);
	}

	function srcPainted() {
		painted = true;
		srcBad = '';
		srcRetried = false;
		checks = 0;
	}

	$effect(() => {
		current = id;
		checks = 0;
		view = null;
		src = '';
		srcBad = '';
		srcRetried = false;
		painted = false;
		failed = false;
		void load(id);
	});

	$effect(() => {
		const onVisibility = () => {
			if (view?.status !== 'ready') return;
			if (document.visibilityState === 'visible') void load(current);
			else stop();
		};
		document.addEventListener('visibilitychange', onVisibility);
		return () => document.removeEventListener('visibilitychange', onVisibility);
	});

	onDestroy(() => {
		current = '';
		stop();
	});
</script>

{#if view?.status === 'ready' && view.url && src}
	<a class="photo" href={view.url} target="_blank" rel="noopener noreferrer" data-testid="dm-photo">
		<img
			{src}
			alt={tr('messages.photoAlt')}
			width={view.width ?? undefined}
			height={view.height ?? undefined}
			loading="lazy"
			referrerpolicy="no-referrer"
			onload={srcPainted}
			onerror={srcFailed}
		/>
	</a>
{:else if view?.status === 'rejected'}
	<span class="photo-note" data-testid="dm-photo-rejected">{tr('messages.photoRejected')}</span>
{:else if failed}
	<span class="photo-note" data-testid="dm-photo-unavailable">{tr('messages.photoUnavailableToView')}</span>
{:else}
	<span class="photo-note pending" data-testid="dm-photo-pending">
		<span class="material-symbols" aria-hidden="true">hourglass_empty</span>{tr('messages.photoProcessing')}
	</span>
{/if}

<style>
	.photo {
		display: block;
		max-width: min(100%, 20rem);
	}
	.photo img {
		display: block;
		max-width: 100%;
		height: auto;
		border-radius: var(--radius-md, 0.5rem);
	}
	.photo-note {
		display: inline-flex;
		align-items: center;
		gap: 0.25rem;
		font-size: 0.85rem;
		opacity: 0.8;
	}
</style>
