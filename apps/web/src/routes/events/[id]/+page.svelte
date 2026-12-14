<script lang="ts">
	import { onMount } from 'svelte';
	import { goto } from '$app/navigation';
	import { PUBLIC_SITE_URL } from '$app/env/public';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import { fetchEventClubRef } from '#lib/core/data.ts';
	import { siteOrigin } from '#lib/core/site_url.ts';
	import { buildEventShareCanonical } from '#lib/share/share_event_meta.ts';
	import GroupRunView from './GroupRunView.svelte';

	let { data } = $props();
	let phase = $state<'resolving' | 'run' | 'missing' | 'failed'>('resolving');
	let failure = $state('');

	// Stable-id event URL. A club event's canonical page is nested under its
	// club's slug, but the notification worker's row projection carries only
	// event_id (no join), so /events/{id} is the address every email + push CTA
	// can build — and it survives a club rename, which the nested URL does not.
	// Emails and push payloads already sent carry this shape too, so the route
	// has to keep resolving indefinitely. A runner's posted group run (its club
	// is a hidden host club, decisions § 2982) has no club page: this is its
	// page.
	async function resolve() {
		phase = 'resolving';
		try {
			const ref = await fetchEventClubRef(data.id);
			if (ref?.kind === 'club') {
				await goto(`/clubs/${ref.slug}/events/${data.id}`, { replace: true });
				return;
			}
			phase = ref ? 'run' : 'missing';
		} catch (e) {
			failure = errorCopy(e, m, 'events/[id]: resolve', 'clubEvent.loadError');
			phase = 'failed';
		}
	}

	onMount(resolve);
</script>

<svelte:head>
	{#if phase !== 'run'}
		<title>{phase === 'resolving' ? m('shell.redirecting') : m('clubEvent.notFoundTitle')}</title>
	{/if}
	<link rel="canonical" href={buildEventShareCanonical(siteOrigin(PUBLIC_SITE_URL), data.id)} />
</svelte:head>

{#if phase === 'run'}
	<GroupRunView id={data.id} />
{:else}
	<div class="page">
		{#if phase === 'resolving'}
			<p class="muted">{m('shell.loading')}</p>
		{:else if phase === 'failed'}
			<div class="error-banner" role="alert" data-testid="event-resolve-error">
				<span class="material-symbols" aria-hidden="true">error</span>
				<div>
					<strong>{m('clubEvent.loadError')}</strong>
					{#if failure}<span class="error-detail">{failure}</span>{/if}
				</div>
				<button class="btn btn-outline" onclick={resolve}>{m('clubEvent.retry')}</button>
			</div>
		{:else}
			<EmptyState icon="event_busy" title={m('clubEvent.notFoundTitle')} text={m('clubEvent.notFoundBody')}>
				{#snippet actions()}
					<a href="/clubs" class="btn btn-primary">{m('clubJoin.browseClubs')}</a>
				{/snippet}
			</EmptyState>
		{/if}
	</div>
{/if}

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}
	.muted {
		color: var(--color-text-tertiary);
	}
	.error-banner {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-md);
		border-radius: var(--radius-md);
		background: var(--color-danger-light);
		color: var(--color-danger-text);
	}
	.error-banner div {
		display: flex;
		flex-direction: column;
		flex: 1;
	}
	.error-detail {
		font-size: 0.85rem;
	}
</style>
