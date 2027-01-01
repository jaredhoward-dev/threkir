<script lang="ts">
	import { onDestroy, untrack } from 'svelte';
	import { m as tr } from '#lib/i18n/store.svelte.ts';
	import { fetchDmImage, type DmImageView } from '#lib/core/data.ts';
	import {
		DM_IMAGE_FAST_CHECKS,
		DM_IMAGE_SIGNED_URL_REFRESH_LEAD_SECONDS,
		DM_IMAGE_SIGNED_URL_SECONDS,
		dmImageRecheckMs,
	} from '#lib/social/dm_image.ts';
	import { DM_IMAGE_NEAR_MARGIN, dmImageDraw, dmImageSignRetry } from '#lib/social/dm_image_draw.ts';
	import { thrownMessage } from '#lib/core/supabase_error.ts';

	let { imageId }: { imageId: string } = $props();
	// The thread's poll hands this component a fresh row object every few
	// seconds. Read through a derived, the effect below re-runs only when the
	// id itself changes, not on every poll.
	const id = $derived(imageId);

	let view = $state<DmImageView | null>(null);
	// The URL the <img> draws from. Each signing is a new URL the browser
	// would download again, and replacing it aborts a download in flight, so
	// it is kept from the first one drawn and changes only after it failed to
	// load. Only the link takes the renewed URL. It is empty until the photo
	// nears the screen, so the first request never goes to a lapsed URL.
	let src = $state('');
	let near = false;
	let signedAt = 0;
	let srcBad = '';
	let srcRetried = false;
	let painted = false;
	let failed = $state(false);
	// A photo on screen that must be signed before it can draw says so, and
	// one whose signing keeps failing says it is unavailable.
	let signing = $state(false);
	let signFails = 0;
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
			const asked = Date.now();
			const v = await fetchDmImage(id);
			if (id !== current) return;
			failed = v === null;
			view = v;
			if (v?.status === 'pending') schedule(nextCheck(), id);
			if (v?.status !== 'ready' || !v.url) return;
			signedAt = asked;
			if (!near) {
				scheduleReady(RENEW_MS, id);
				return;
			}
			if (src && src === srcBad && v.url === src) {
				// Signed within the same second, the URL can come back unchanged
				// and the <img> would not try it again.
				scheduleReady(nextCheck(), id);
				return;
			}
			if (!src || src === srcBad) src = v.url;
			signing = false;
			signFails = 0;
			if (painted) checks = 0;
			scheduleReady(RENEW_MS, id);
		} catch (e) {
			if (id !== current) return;
			console.error('dm image read failed', thrownMessage(e));
			if (view?.status === 'ready' && near && !src) {
				const again = dmImageSignRetry(++signFails);
				failed = again.unavailable;
				scheduleReady(again.againMs, id);
				return;
			}
			const next = nextCheck();
			// After the fast phase a photo that never loaded says so, and the
			// slow checks carry on in case the read comes back.
			if (checks >= DM_IMAGE_FAST_CHECKS && view?.status !== 'ready') failed = true;
			if (view?.status === 'ready') scheduleReady(next, id);
			else schedule(next, id);
		}
	}

	// The bytes could not be read from this URL (the network dropped, or the
	// photo was taken away): sign again at once, then on the recheck cadence
	// if the fresh URL fails too.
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

	function arrive() {
		near = true;
		if (!current || src || view?.status !== 'ready' || !view.url) return;
		if (dmImageDraw(near, signedAt, Date.now()) === 'use_url') {
			src = view.url;
			return;
		}
		signing = true;
		void load(current);
	}

	function whenNear(node: HTMLElement) {
		if (typeof IntersectionObserver === 'undefined') {
			untrack(arrive);
			return;
		}
		// `scrollMargin` reaches a photo inside the thread's own scroller,
		// where `rootMargin` alone does not; a browser without it gives the
		// URL when the photo's box is first seen.
		const options: IntersectionObserverInit & { scrollMargin?: string } = {
			rootMargin: DM_IMAGE_NEAR_MARGIN,
			scrollMargin: DM_IMAGE_NEAR_MARGIN,
		};
		const observer = new IntersectionObserver((entries) => {
			if (!entries.some((entry) => entry.isIntersecting)) return;
			observer.disconnect();
			arrive();
		}, options);
		observer.observe(node);
		return () => observer.disconnect();
	}

	$effect(() => {
		current = id;
		checks = 0;
		view = null;
		src = '';
		near = false;
		signedAt = 0;
		srcBad = '';
		srcRetried = false;
		painted = false;
		failed = false;
		signing = false;
		signFails = 0;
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

	// A photo never brought near the screen has drawn nothing; printing the
	// thread gives each one its URL first.
	$effect(() => {
		window.addEventListener('beforeprint', arrive);
		return () => window.removeEventListener('beforeprint', arrive);
	});

	onDestroy(() => {
		current = '';
		stop();
	});
</script>

{#if view?.status === 'ready' && view.url && !(failed && !src)}
	<a
		class="photo"
		href={view.url}
		target="_blank"
		rel="noopener noreferrer"
		aria-label={src ? undefined : tr('messages.photoAlt')}
		style:aspect-ratio={!src && view.width && view.height ? `${view.width} / ${view.height}` : undefined}
		style:width={!src && view.width ? `${view.width}px` : undefined}
		data-testid="dm-photo"
		{@attach whenNear}
	>
		{#if src}
			<img
				{src}
				alt={tr('messages.photoAlt')}
				width={view.width ?? undefined}
				height={view.height ?? undefined}
				referrerpolicy="no-referrer"
				onload={srcPainted}
				onerror={srcFailed}
			/>
		{:else if signing}
			<span class="photo-note pending" data-testid="dm-photo-signing">
				<span class="material-symbols" aria-hidden="true">hourglass_empty</span>{tr('messages.photoProcessing')}
			</span>
		{/if}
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
