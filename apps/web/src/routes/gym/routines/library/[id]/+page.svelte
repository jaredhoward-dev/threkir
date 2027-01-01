<script lang="ts">
	import OfficialBadge from '#lib/components/OfficialBadge.svelte';
	import ExerciseDemoLink from '#lib/components/ExerciseDemoLink.svelte';
	import { exerciseDemoLibrary } from '#lib/exercise_demos/use_library.svelte.ts';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import OrganiserDisputeAction from '#lib/components/OrganiserDisputeAction.svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import type { ClubWithMeta } from '#lib/types.ts';
	import MyClubsRead from '#lib/components/MyClubsRead.svelte';
	import { organiserClubsOf } from '#lib/integrations/race_course_access.ts';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import { organiserDisputeMenuItems } from '#lib/social/organiser_dispute.ts';
	import { onMount } from 'svelte';
	import { page } from '$app/state';
	import { goto } from '$app/navigation';
	import { componentLifetime } from '#lib/core/component_lifetime.ts';
	import {
		fetchGymRoutineDetail,
		fetchPublicGymRoutineLibrary,
		cloneGymRoutineTemplate,
		type GymRoutineDetail,
	} from '#lib/core/data.ts';
	import { formatWeight } from '#lib/format/units.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';

	const lifetime = componentLifetime();

	const routineId = $derived(page.params.id ?? '');

	const demos = exerciseDemoLibrary();

	let detail = $state<GymRoutineDetail | null>(null);
	let authorHandle = $state<string | null>(null);
	let isOfficial = $state(false);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let notFound = $state(false);
	let adopting = $state(false);
	let dispute = $state<ReturnType<typeof OrganiserDisputeAction> | null>(null);
	let disputeAvailable = $state(false);
	let myClubs = $state<ClubWithMeta[] | null>(null);
	const organiserClubs = $derived(organiserClubsOf(myClubs ?? []));
	const pageActions = $derived(organiserDisputeMenuItems(disputeAvailable, t, () => dispute?.open()));

	async function load() {
		loading = true;
		loadError = null;
		notFound = false;
		let res: GymRoutineDetail | null;
		try {
			res = await fetchGymRoutineDetail(routineId);
		} catch (e) {
			// The loadError banner below was previously unreachable — nothing
			// ever assigned it, so a failed read showed "Routine not found".
			loadError = errorCopy(e, t, 'gym/routines/library/[id]: loadError');
			loading = false;
			return;
		}
		// fetchGymRoutineDetail honours RLS: a routine the viewer can't see
		// returns null. Confirm it's actually a public template so a viewer's
		// own private / club routine id can't masquerade as a library entry.
		if (!res || !res.routine.is_public_template) {
			notFound = true;
			loading = false;
			return;
		}
		detail = res;
		const lib = await fetchPublicGymRoutineLibrary('');
		// The library read carries its own error field, which was being
		// discarded — a failure silently rendered the author as "Anonymous".
		loadError = lib.error ? errorCopy(lib.error, t, 'gym/routines/library/[id]: loadError') : null;
		const entry = lib.routines.find((r) => r.id === routineId);
		authorHandle = entry?.author_handle ?? null;
		isOfficial = entry?.is_official ?? false;
		loading = false;
	}

	async function adopt() {
		if (!detail || adopting) return;
		adopting = true;
		try {
			const newId = await cloneGymRoutineTemplate(detail.routine.id);
			showToast(t('gymLibrary.adoptSuccess'));
			if (!lifetime.aborted) await goto(`/gym/routines/${newId}`);
		} catch (e) {
			console.error('adopt public gym routine failed', e);
			showToast(t('gymLibrary.adoptFailed'), 'error');
		} finally {
			adopting = false;
		}
	}

	function repLabel(s: { target_reps_min: number | null; target_reps_max: number | null }): string {
		if (s.target_reps_min == null) return '—';
		if (s.target_reps_max != null && s.target_reps_max !== s.target_reps_min) {
			return `${s.target_reps_min}–${s.target_reps_max}`;
		}
		return String(s.target_reps_min);
	}

	function targetLabel(
		modality: string,
		s: {
			target_reps_min: number | null;
			target_reps_max: number | null;
			target_weight_kg: number | null;
			target_percent_1rm: number | null;
			target_duration_s: number | null;
			target_distance_m: number | null;
		},
	): string {
		if (modality === 'time') {
			return s.target_duration_s == null ? '—' : t('gym.durationValue', { seconds: s.target_duration_s });
		}
		if (modality === 'distance') {
			return s.target_distance_m == null ? '—' : `${s.target_distance_m} m`;
		}
		const reps = repLabel(s);
		if (modality === 'bodyweight_reps') return reps;
		const weight =
			s.target_weight_kg != null
				? formatWeight(s.target_weight_kg)
				: s.target_percent_1rm != null
					? t('gym.percentOfMax', { percent: s.target_percent_1rm })
					: '—';
		return `${reps} × ${weight}`;
	}

	onMount(load);
</script>

<svelte:head>
	<title>{detail ? detail.routine.title : t('gymLibrary.heading')}</title>
</svelte:head>

<div class="preview">
	<a class="back" href="/gym/routines/library">{t('gymLibrary.backToLibrary')}</a>

	<div class="live-region" role="status">
		{#if loading}
			<p class="state">{t('gymLibrary.loading')}</p>
		{/if}
	</div>
	{#if loading}
		<!-- Said in the live region above. -->
	{:else if loadError !== null}
		<div class="state error" role="alert">
			<p>{t('gym.routine.detailLoadError')}</p>
			<button class="btn btn-outline" type="button" onclick={handsFocus(load, ['.state.error button', '#main-content h1'])}>{t('gymLibrary.retry')}</button>
		</div>
	{:else if notFound || !detail}
		<p class="state" data-testid="gym-library-not-found">{t('gymLibrary.notFound')}</p>
	{:else}
		{#snippet headerActions()}
			<ActionMenu items={pageActions} label={t('session.menu')} icon="more_horiz" testid="gym-library-actions" />
		{/snippet}
		<PageHeader
			flush
			actions={pageActions.length > 0 ? headerActions : undefined}
			title={detail.routine.title}
			subtitle={t('gymLibrary.byAuthor', {
				author: authorHandle ?? t('gymLibrary.anonymousAuthor'),
			})}
		>
			{#snippet badge()}{#if isOfficial}<OfficialBadge size={18} />{/if}{/snippet}
			<div class="chips">
				<span class="chip">{t('gymLibrary.exercisesLabel', { count: detail.routine.exercise_count })}</span>
			</div>
			{#if detail.routine.notes}
				<p class="notes">{detail.routine.notes}</p>
			{/if}
		</PageHeader>

		<section class="adopt-row">
			<button
				class="btn btn-primary"
				type="button"
				aria-disabled={adopting}
				onclick={adopt}
				data-testid="gym-library-adopt"
			>
				{adopting ? t('gymLibrary.adopting') : t('gymLibrary.adopt')}
			</button>
			<OrganiserDisputeAction
				bind:this={dispute}
				bind:available={disputeAvailable}
				menuRow
				targetKind="gym_routine"
				targetId={detail.routine.id}
				targetLabel={detail.routine.title}
				targetClubId={detail.routine.club_id ?? null}
				ownerId={detail.routine.author_id ?? null}
				{organiserClubs}
			/>
		</section>

		<MyClubsRead bind:clubs={myClubs} wanted={auth.loggedIn && auth.user?.id !== detail.routine.author_id} />

		<section class="exercises">
			<h2>{t('gymLibrary.previewExercises')}</h2>
			<ul class="exercise-list">
				{#each detail.exercises as ex (ex.id)}
					<li class="exercise-card">
						<span class="exercise-name">{ex.exercise_name}</span>
						<ExerciseDemoLink library={demos.current} name={ex.exercise_name} />
						<table class="set-table">
							<thead>
								<tr>
									<th class="section-label">{t('gym.routine.setType')}</th>
									<th class="section-label">{t('gym.routine.targetReps')}</th>
								</tr>
							</thead>
							<tbody>
								{#each ex.sets as s (s.set_index)}
									<tr>
										<td>{t(`gym.routine.setType.${s.set_type}`)}</td>
										<td>{targetLabel(ex.modality, s)}</td>
									</tr>
								{/each}
							</tbody>
						</table>
					</li>
				{/each}
			</ul>
		</section>
	{/if}
</div>

<style>
	.preview {
		max-width: 720px;
		margin: 0 auto;
		padding: 1rem;
	}
	.back {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		text-decoration: none;
	}
	.state {
		text-align: center;
		color: var(--color-text-secondary);
		padding: 2rem 0;
	}
	.state.error {
		display: flex;
		flex-direction: column;
		gap: 0.75rem;
		align-items: center;
	}
	.chips {
		display: flex;
		flex-wrap: wrap;
		gap: 0.35rem;
	}
	.chip {
		font-size: 0.75rem;
		padding: 0.15rem 0.5rem;
		border-radius: 1rem;
		background: var(--chip-bg);
		color: var(--chip-fg);
	}
	.notes {
		margin: 0;
	}
	.adopt-row {
		display: flex;
		gap: 0.75rem;
		margin: 1.25rem 0;
		flex-wrap: wrap;
	}
	.exercise-list {
		list-style: none;
		padding: 0;
		margin: 0;
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
	}
	.exercise-card {
		padding: 0.75rem;
		border: 1px solid var(--color-border);
		border-radius: 0.5rem;
		display: flex;
		flex-direction: column;
		gap: 0.35rem;
	}
	.exercise-name {
		font-weight: 600;
	}
	.exercise-card :global(.demo-link) {
		align-self: flex-start;
	}
	.set-table {
		border-collapse: collapse;
		width: 100%;
		max-width: 24rem;
	}
	.set-table th {
		text-align: start;
		padding-inline-end: 1rem;
	}
	.set-table td {
		padding-inline-end: 1rem;
	}
</style>
