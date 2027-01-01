<script lang="ts">
	import { onMount } from 'svelte';
	import { page } from '$app/state';
	import { goto } from '$app/navigation';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		fetchGymExerciseNames,
		fetchGymRoutineDetail,
		fetchGymSessionDraft,
		closeGymDraft,
		type GymRoutineDetail,
		type GymWorkout,
	} from '#lib/core/data.ts';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import RoutineEditor from '#lib/components/RoutineEditor.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import { draftLoggedCount } from '#lib/gym/gym_session_draft.ts';
	import { gymRoutineEditEnabled } from '#lib/gym/routine_edit_flag.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';

	const routineId = $derived(page.params.id ?? '');
	const detailHref = $derived(`/gym/routines/${routineId}`);

	let detail = $state<GymRoutineDetail | null>(null);
	let suggestions = $state<string[]>([]);
	/// An unfinished session of this routine that has reached the server. This
	/// app version resumes it on its own steps, but a phone still on an older one
	/// replays it onto the routine as edited, so it is offered as it stands first.
	let unfinished = $state<GymWorkout | null>(null);
	let savingDraft = $state(false);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	const isOwner = $derived(!!detail && !!auth.user && detail.routine.author_id === auth.user.id);

	async function load() {
		loading = true;
		loadError = null;
		try {
			const routine = await fetchGymRoutineDetail(routineId);
			// Read before the form opens: the warning has to come before the edit.
			unfinished =
				routine && routine.routine.author_id === auth.user?.id
					? await fetchGymSessionDraft(routineId)
					: null;
			detail = routine;
		} catch (e) {
			loadError = errorCopy(e, t, 'gym/routines/[id]/edit: loadError');
			detail = null;
		} finally {
			loading = false;
		}
	}

	async function saveUnfinishedAsIs() {
		if (!unfinished || savingDraft) return;
		savingDraft = true;
		try {
			await closeGymDraft(unfinished);
			unfinished = null;
			showToast(t('gym.session.saved'), 'success');
		} catch (e) {
			console.error('gym draft save-as-is failed', e);
			showToast(t('gym.session.saveFailed'), 'error');
		} finally {
			savingDraft = false;
		}
	}

	onMount(async () => {
		if (!gymRoutineEditEnabled()) {
			await goto(detailHref, { replaceState: true });
			return;
		}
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
		<div class="live-region" role="status">
			{#if unfinished && detail && isOwner && !loading && loadError === null}
				<div class="unfinished" data-testid="routine-edit-unfinished">
					<p>
						{t('gym.routine.editor.unfinished', {
							sets: draftLoggedCount(unfinished.metadata),
						})}
					</p>
					<button
						class="btn btn-secondary"
						onclick={handsFocus(saveUnfinishedAsIs)}
						aria-disabled={savingDraft}
						data-testid="routine-edit-save-as-is"
					>
						{t('gym.draft.saveAsIs')}
					</button>
				</div>
			{/if}
		</div>
		{#if loading}
			<div class="form-placeholder" aria-hidden="true">
				<SkeletonBlock height="2.4rem" width="100%" />
				<SkeletonBlock height="14rem" width="100%" />
				<SkeletonBlock height="14rem" width="100%" />
			</div>
			<p class="visually-hidden" role="status">{t('shell.loading')}</p>
		{:else if loadError !== null}
			<div class="load-error" role="alert" data-testid="routine-edit-load-error">
				<p>{t('gym.routine.detailLoadError')}</p>
				<button class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="routine-edit-load-error"] button', '#main-content h1'])}>{t('gym.routine.retry')}</button>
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
	.unfinished {
		display: flex;
		flex-direction: column;
		align-items: flex-start;
		gap: var(--space-md);
		padding: var(--space-md);
		margin-bottom: var(--space-lg);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-bg-secondary);
	}
	.unfinished p {
		margin: 0;
	}
	.empty {
		color: var(--color-text-secondary);
	}
</style>
