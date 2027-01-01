<script lang="ts">
	import { onMount } from 'svelte';
	import { goto } from '$app/navigation';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import GroupRunForm from '#lib/components/GroupRunForm.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import { fetchClublessGroupRunsEnabled } from '#lib/core/data.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { smartBack } from '#lib/util/smart_back.ts';
	import { leavePage } from '#lib/util/step_back.ts';

	const back = smartBack();

	// "Post a group run" (issue #1623, docs/features/clubless_group_runs.md).
	// Signed-out readers are sent to sign in by the root layout, which keeps
	// this path off its anonymous list. While the flag is off the form is not
	// offered at all: the server would refuse the post anyway.
	let enabled = $state<boolean | null>(null);

	onMount(async () => {
		enabled = await fetchClublessGroupRunsEnabled();
	});

	function cancel(): void {
		if (back.canPop) leavePage();
		else goto('/dashboard');
	}
</script>

<svelte:head>
	<title>{m('groupRun.postTitle')}</title>
</svelte:head>

<div class="page">
	<PageHeader title={m('groupRun.postTitle')} subtitle={m('groupRun.postIntro')} />

	{#if enabled === null}
		<div class="loading" aria-hidden="true">
			<SkeletonBlock height="2.5rem" />
			<SkeletonBlock height="2.5rem" />
			<SkeletonBlock height="12rem" />
		</div>
		<p class="visually-hidden" role="status">{m('shell.loading')}</p>
	{:else if !enabled}
		<EmptyState icon="event_busy" title={m('groupRun.errorDisabled')} text={m('groupRun.disabledBody')}>
			{#snippet actions()}
				<a href="/social?tab=clubs" class="btn btn-primary">{m('clubJoin.browseClubs')}</a>
			{/snippet}
		</EmptyState>
	{:else}
		<GroupRunForm onposted={(id) => goto(`/events/${id}`)} oncancel={cancel} />
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		max-width: 44rem;
	}
	.loading {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
</style>
