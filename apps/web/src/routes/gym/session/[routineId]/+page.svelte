<script lang="ts">
	import { dbError } from '#lib/core/supabase_error.ts';
	import { onMount } from 'svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import { page } from '$app/state';
	import { goto } from '$app/navigation';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		fetchGymRoutineDetail,
		fetchGymSessionDraft,
		fetchGymWorkoutWithSets,
		closeGymDraft,
		createGymWorkout,
		gymEditServer,
		fetchExerciseSetHistoryBatch,
		type GymRoutineDetail,
		type GymWorkout,
	} from '#lib/core/data.ts';
	import { expandRoutineSteps, type RoutineStep, type PlannedRoutine } from '#lib/gym/gym_routine.ts';
	import { nextPrescription } from '#lib/gym/gym_progression.ts';
	import { lastSessionSets, progressionParamsWithStreak } from '#lib/gym/progression_prefill.ts';
	import {
		draftFitsSteps,
		draftLoggedCount,
		draftSteps,
		resumedStartedAt,
		routineChangedSince,
	} from '#lib/gym/gym_session_draft.ts';
	import { dropFirstSave, keepFirstSave, keptFirstSave, type PendingFirstSave } from '#lib/gym/pending_first_save.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { normaliseExerciseName } from '#lib/gym/gym_prs.ts';
	import GymSessionRunner from '#lib/components/GymSessionRunner.svelte';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';

	const routineId = $derived(page.params.routineId ?? '');

	let routine = $state<{ id: string; title: string } | null>(null);
	let steps = $state<RoutineStep[]>([]);
	let draft = $state<GymWorkout | null>(null);
	/// Read once a load: this tab's session whose first save had no answer yet.
	let pending = $state.raw<PendingFirstSave | null>(null);
	/// A draft logged against the routine as it was before an edit. Resuming it
	/// would move its sets to other exercises, so it is offered as it stands.
	let outdatedDraft = $state<GymWorkout | null>(null);
	let savingDraft = $state(false);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	/// The earlier sets a progression scheme reads could not be loaded, so
	/// `steps` hold the routine's own targets. Said before the first set, while
	/// a retry can still change them.
	let historyFailed = $state(false);

	/// Null too when it was discarded or finished in another tab or on another
	/// device since. With no answer it is taken up: its sets are only here.
	async function keptSession(userId: string): Promise<PendingFirstSave | null> {
		const kept = keptFirstSave(userId, routineId);
		if (!kept) return null;
		try {
			const { takeUpFirstSave } = await import('#lib/gym/gym_workout_save.ts');
			const open = await takeUpFirstSave(
				gymEditServer,
				kept,
				({ row, sets, at, saveId }) =>
					createGymWorkout({
						id: kept.id,
						save_id: saveId,
						title: row.title,
						started_at: resumedStartedAt(kept.duration_s, Date.now()),
						last_modified_at: at,
						duration_s: row.duration_s,
						metadata: row.metadata,
						sets: [...sets],
					}),
				(noted) => keepFirstSave(userId, routineId, noted),
			);
			if (!open) dropFirstSave(userId, routineId);
			return open;
		} catch (e) {
			console.error('gym session: could not ask about the kept session', e);
			return keptFirstSave(userId, routineId);
		}
	}

	async function load() {
		loading = true;
		loadError = null;
		historyFailed = false;
		routine = null;
		draft = null;
		pending = null;
		outdatedDraft = null;
		try {
			// Before the account's drafts: this session may be one of them by now,
			// and this tab has what was logged in it since.
			const kept = auth.user ? await keptSession(auth.user.id) : null;
			const keptSteps = kept ? draftSteps(kept.metadata) : null;
			if (kept && keptSteps) {
				steps = keptSteps;
				pending = kept;
				routine = { id: routineId, title: kept.title ?? '' };
				return;
			}
			// A refresh lands back on this URL, so an in-flight draft for this
			// routine is resumed rather than started over, which also stops a
			// second draft row forking off the first (decisions.md § 483). It runs
			// the steps it was started with, whatever happened to the routine since.
			const found = await fetchGymSessionDraft(routineId);
			const own = found ? draftSteps(found.metadata) : null;
			if (found && own) {
				steps = own;
				draft = found;
				routine = { id: routineId, title: found.title ?? '' };
				return;
			}
			const detail = await fetchGymRoutineDetail(routineId);
			if (!detail) return;
			const planned: PlannedRoutine = {
				title: detail.routine.title,
				exercises: detail.exercises.map((e) => ({
					exerciseName: e.exercise_name,
					position: e.position,
					supersetGroup: e.superset_group,
					supersetOrder: e.superset_order,
					sets: e.sets.map((s) => ({
						setIndex: s.set_index,
						setType: s.set_type,
						targetRepsMin: s.target_reps_min,
						targetRepsMax: s.target_reps_max,
						targetWeightKg: s.target_weight_kg,
						targetPercent1rm: s.target_percent_1rm,
						targetRpe: s.target_rpe,
						restS: s.rest_s,
						targetDurationS: s.target_duration_s,
						targetDistanceM: s.target_distance_m,
					})),
				})),
			};
			const expanded = expandRoutineSteps(planned).steps;
			steps = await prefillFromProgression(expanded, detail).catch((e) => {
				console.error('gym session: progression prefill failed', e);
				historyFailed = true;
				return expanded;
			});
			if (found) {
				// Resuming unchecked could rewrite the logged sets, and starting
				// over would fork a second draft, so a failed read here is an error.
				const logged = await fetchGymWorkoutWithSets(found.id);
				if (!logged) throw new Error('draft sets unavailable');
				const changed = routineChangedSince(detail.routine.last_modified_at, found.started_at);
				if (draftFitsSteps(found.metadata, logged.sets, steps, changed)) draft = found;
				else outdatedDraft = found;
			}
			routine = detail.routine;
		} catch (e) {
			// Starting a session against a half-read routine would log sets
			// against a prescription that isn't the real one.
			loadError = errorCopy(e, t, 'gym/session/[routineId]: loadError');
		} finally {
			loading = false;
		}
	}

	async function saveOutdatedDraft() {
		if (!outdatedDraft || savingDraft) return;
		savingDraft = true;
		try {
			await closeGymDraft(outdatedDraft);
			await goto(`/gym/${outdatedDraft.id}`);
		} catch (e) {
			console.error('gym draft save-as-is failed', e);
			showToast(t('gym.session.saveFailed'), 'error');
		} finally {
			savingDraft = false;
		}
	}

	// P4: for each exercise carrying a progression scheme, suggest the next
	// targets from its logged history and prefill them onto the expanded steps —
	// still editable in the band (the band seeds from the step targets). The
	// prescriber only suggests; the runner never auto-logs.
	async function prefillFromProgression(
		expanded: RoutineStep[],
		d: GymRoutineDetail,
	): Promise<RoutineStep[]> {
		const schemed = d.exercises.filter((e) => e.progression !== 'none');
		if (schemed.length === 0) return expanded;

		const byKey = new Map<string, (typeof d.exercises)[number]>();
		for (const e of schemed) byKey.set(normaliseExerciseName(e.exercise_name), e);

		const suggestions = new Map<
			string,
			{ weightKg: number | null; repsMin: number | null; repsMax: number | null }
		>();
		// One batched RPC for every schemed exercise (lastSessionSets filters the
		// flat result by normalised key) instead of a round-trip per exercise.
		const { sets: history, error } = await fetchExerciseSetHistoryBatch(
			[...byKey.values()].map((e) => e.exercise_name),
		);
		if (error) throw dbError(error);
		for (const [key, ex] of byKey) {
			const last = lastSessionSets(history, ex.exercise_name);
			if (!last) continue;
			const firstSet = ex.sets[0];
			const sug = nextPrescription({
				scheme: ex.progression,
				lastSets: last,
				targetRepsMin: firstSet?.target_reps_min ?? null,
				targetRepsMax: firstSet?.target_reps_max ?? null,
				// The 5×5 deload reads a miss count no authored params bag carries;
				// the same history batch already in hand supplies it.
				params: progressionParamsWithStreak({
					scheme: ex.progression,
					params: ex.progression_params,
					targetRepsMin: firstSet?.target_reps_min ?? null,
					targetRepsMax: firstSet?.target_reps_max ?? null,
					history,
					exerciseName: ex.exercise_name,
				}),
			});
			if (sug.reason === 'none') continue;
			suggestions.set(key, {
				weightKg: sug.suggestedWeightKg,
				repsMin: sug.suggestedRepsMin,
				repsMax: sug.suggestedRepsMax,
			});
		}
		if (suggestions.size === 0) return expanded;

		return expanded.map((step) => {
			const sug = suggestions.get(step.exerciseKey);
			if (!sug) return step;
			return {
				...step,
				targetWeightKg: sug.weightKg ?? step.targetWeightKg,
				targetRepsMin: sug.repsMin ?? step.targetRepsMin,
				targetRepsMax: sug.repsMax ?? step.targetRepsMax,
			};
		});
	}

	onMount(async () => {
		await auth.ready();
		if (!auth.user) return;
		await load();
	});

	function onfinish(workoutId: string) {
		goto(`/gym/${workoutId}`);
	}

	function oncancel() {
		goto(`/gym/routines/${routineId}`);
	}

	const AFTER_LOAD = [
		'[data-testid="session-load-error"] button',
		'[data-testid="session-history-error"] button',
		'#main-content h1',
		'#main-content .not-found',
	];
</script>

<svelte:head>
	<title>{routine?.title ?? t('gym.session.title')} — Threkir</title>
</svelte:head>

<div class="page">
	<a class="back-link" href={`/gym/routines/${routineId}`}>
		<span class="material-symbols" aria-hidden="true">arrow_back</span>
		{t('gym.routine.back')}
	</a>

	{#if loading}
		<p class="sr-only" role="status">{t('shell.loading')}</p>
	{:else if loadError !== null}
		<div class="not-found" role="alert" data-testid="session-load-error">
			<p>{t('gym.routine.loadError')}</p>
			<button class="btn btn-outline" onclick={handsFocus(load, AFTER_LOAD)}>{t('gym.routine.retry')}</button>
		</div>
	{:else if !routine}
		<p class="not-found">{t('gym.routine.notFound')}</p>
	{:else if outdatedDraft}
		<div class="not-found" role="alert" data-testid="session-draft-outdated">
			<p><strong>{t('gym.draft.routineChangedTitle')}</strong></p>
			<p>
				{t('gym.draft.body', {
					title: routine.title,
					sets: draftLoggedCount(outdatedDraft.metadata),
				})}
				{t('gym.draft.routineChangedBody')}
			</p>
			<button
				class="btn btn-primary"
				onclick={saveOutdatedDraft}
				aria-disabled={savingDraft}
				data-testid="session-draft-save-as-is"
			>
				{t('gym.draft.saveAsIs')}
			</button>
		</div>
	{:else if steps.length === 0}
		<p class="not-found">{t('gym.review.empty')}</p>
	{:else if historyFailed}
		<div class="not-found" role="alert" data-testid="session-history-error">
			<p>{t('gym.historyLoadFailed')}</p>
			<button class="btn btn-primary" onclick={handsFocus(load, AFTER_LOAD)}>{t('gym.routine.retry')}</button>
			<button
				class="btn btn-outline"
				onclick={() => (historyFailed = false)}
				data-testid="session-start-without-history">{t('gym.session.start')}</button
			>
		</div>
	{:else}
		<PageHeader kicker={t('gym.session.title')} title={routine.title} />
		<GymSessionRunner {routine} {steps} {draft} {pending} {onfinish} {oncancel} />
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		max-width: 48rem;
	}
	.back-link {
		display: inline-flex;
		align-items: center;
		gap: var(--space-2xs);
		color: var(--color-text-secondary);
		font-size: 0.9rem;
		text-decoration: none;
	}
	.back-link:hover {
		color: var(--color-primary);
	}
	.not-found {
		color: var(--color-text-secondary);
	}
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
</style>
