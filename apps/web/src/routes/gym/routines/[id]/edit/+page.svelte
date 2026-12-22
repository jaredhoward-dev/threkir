<script lang="ts">
	import { onMount } from 'svelte';
	import { page } from '$app/state';
	import { goto } from '$app/navigation';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		fetchGymExerciseNames,
		fetchGymRoutineDetail,
		type GymRoutineDetail,
	} from '#lib/core/data.ts';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import RoutineEditor from '#lib/components/RoutineEditor.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';

	const routineId = $derived(page.params.id ?? '');
	const detailHref = $derived(`/gym/routines/${routineId}`);

	let detail = $state<GymRoutineDetail | null>(null);
	let suggestions = $state<string[]>([]);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	const isOwner = $derived(!!detail && !!auth.user && detail.routine.author_id === auth.user.id);

	async function load() {
		loading = true;
		loadError = null;
		try {
			detail = await fetchGymRoutineDetail(routineId);
		} catch (e) {
			loadError = errorCopy(e, t, 'gym/routines/[id]/edit: loadError');
			detail = null;
		} finally {
			loading = false;
		}
	}

	onMount(async () => {
		await auth.ready();
		if (!auth.user) return;
		await load();
		// The names only feed autocomplete, so the form does not wait for them.
		suggestions = await fetchGymExerciseNames().catch(() => []);
	});
</script>

<svelte:head><title>{t('gym.routine.editor.editTitle')} — Threkir</title></svelte:head>

<div class="page">
	<PageHeader
		back={{ href: detailHref, label: detail?.routine.title ?? t('gym.routine.back') }}
		title={t('gym.routine.editor.editTitle')}
	/>

	<div class="editor-wrap">
		{#if loading}
			<div class="form-placeholder" aria-hidden="true">
				<SkeletonBlock height="2.4rem" width="100%" />
				<SkeletonBlock height="14rem" width="100%" />
				<SkeletonBlock height="14rem" width="100%" />
			</div>
			<p class="visually-hidden" role="status">{t('shell.loading')}</p>
		{:else if loadError !== null}
			<div class="load-error" role="alert" data-testid="routine-edit-load-error">
				<p>{t('gym.routine.loadError')}</p>
				<button class="btn btn-outline" onclick={load}>{t('gym.routine.retry')}</button>
			</div>
		{:else if !detail}
			<p class="empty">{t('gym.routine.notFound')}</p>
		{:else if !isOwner}
			<p class="empty" data-testid="routine-edit-not-yours">{t('gym.routine.editor.notYours')}</p>
		{:else}
			<RoutineEditor
				existing={detail}
				{suggestions}
				onupdated={() => goto(detailHref)}
				oncreated={(id) => goto(`/gym/routines/${id}`)}
				oncancel={() => goto(detailHref)}
			/>
		{/if}
	</div>
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		max-width: 48rem;
	}
	.editor-wrap {
		margin-top: var(--space-md);
	}
	.form-placeholder {
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	.load-error {
		display: flex;
		flex-direction: column;
		align-items: flex-start;
		gap: var(--space-md);
	}
	.empty {
		color: var(--color-text-secondary);
	}
</style>
