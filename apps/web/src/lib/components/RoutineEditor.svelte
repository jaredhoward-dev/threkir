<script lang="ts">
	import { charLimit, refuseTooLong } from '#lib/util/char_limit.svelte.ts';
	import { tick, untrack } from 'svelte';
	import {
		createGymRoutine,
		fetchGymRoutineDetail,
		updateGymRoutine,
		type GymRoutineDetail,
		type GymRoutineInput,
	} from '#lib/core/data.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import MetricLabel from '#lib/components/MetricLabel.svelte';
	import ExerciseDemoLink from '#lib/components/ExerciseDemoLink.svelte';
	import { exerciseDemoLibrary } from '#lib/exercise_demos/use_library.svelte.ts';
	import { metricName } from '#lib/metrics/metric_name.ts';
	import { handsFocus, handsFocusToNext } from '#lib/util/focus_handoff.ts';
	import { getWeightUnit, parseWeight, weightInputValue, weightUnitLabel } from '#lib/format/units.svelte.ts';
	import type { PrefillExercise } from '#lib/gym/gym_routine.ts';
	import {
		buildRoutineExercises,
		editExercisesFrom,
		emptyExercise,
		emptySet,
		exercisesSnapshot,
		moveExercise,
		percentTarget,
		reshowWeights,
		routineProblem,
		type EditExercise,
		type WeightFormat,
	} from '#lib/gym/routine_edit.ts';
	import type { GymExerciseModality, GymProgressionScheme, GymSetType } from '#lib/types.ts';
	import { trackDirty } from '#lib/core/form_dirty.ts';
	import UnsavedChangesGuard from './UnsavedChangesGuard.svelte';

	const ROUTINE_TITLE_MAX = 120;
	const ROUTINE_NOTES_MAX = 1000;
	const EXERCISE_NAME_MAX = 120;

	interface Props {
		/// The saved routine to edit; absent, the form creates one. Only its author
		/// may save it, so the caller checks that before mounting the form.
		existing?: GymRoutineDetail | null;
		/// Optional in-memory blocks to seed the editor with (e.g. the output of
		/// routineFromWorkout for a "Save as routine" promotion). When absent the
		/// editor opens with one empty block.
		seedExercises?: PrefillExercise[] | null;
		seedTitle?: string;
		/// Distinct exercise names from the user's history, for autocomplete.
		suggestions?: string[];
		oncreated?: (id: string) => void;
		onupdated?: () => void;
		oncancel: () => void;
	}

	let {
		existing = null,
		seedExercises = null,
		seedTitle = '',
		suggestions = [],
		oncreated,
		onupdated,
		oncancel,
	}: Props = $props();
	const uid = $props.id();
	const demos = exerciseDemoLibrary();

	const SET_TYPES: GymSetType[] = ['warmup', 'working', 'dropset', 'amrap', 'failure', 'backoff'];
	const MODALITIES: GymExerciseModality[] = ['weight_reps', 'time', 'distance', 'bodyweight_reps'];
	const SCHEMES: GymProgressionScheme[] = [
		'none',
		'linear',
		'double_progression',
		'five_by_five',
		'percent_cycle',
		'rpe_autoreg',
	];

	const weightFormat: WeightFormat = { show: weightInputValue, parse: parseWeight };

	function fromSeed(src: PrefillExercise[] | null): EditExercise[] {
		if (!src || src.length === 0) return [emptyExercise()];
		return src.map((ex) => ({
			...emptyExercise(),
			name: ex.name,
			sets:
				ex.sets.length === 0
					? [emptySet()]
					: ex.sets.map((s) => ({ ...emptySet(), reps: s.reps, weight: weightInputValue(s.weightKg) })),
		}));
	}

	function formFrom(detail: GymRoutineDetail) {
		return {
			title: detail.routine.title,
			notes: detail.routine.notes ?? '',
			exercises: editExercisesFrom(detail.exercises, weightFormat),
		};
	}

	const initial = untrack(() =>
		existing
			? formFrom(existing)
			: { title: seedTitle, notes: '', exercises: fromSeed(seedExercises) },
	);
	let title = $state(initial.title);
	let exercises = $state<EditExercise[]>(initial.exercises);
	let notes = $state(initial.notes);
	let saving = $state(false);
	let error = $state('');

	/// The version this form was filled from, which a save has to still find.
	let baseModifiedAt = untrack(() => existing?.routine.last_modified_at ?? null);
	/// A save found the routine changed or deleted meanwhile. Nothing was written
	/// and the form keeps everything typed until the reader picks a way out.
	let conflict = $state<{ kind: 'changed'; lastModifiedAt: string } | { kind: 'gone' } | null>(null);
	let moveNotice = $state('');
	let form = $state<HTMLElement | null>(null);

	const dirty = trackDirty(() => ({ title, notes, exercises: exercisesSnapshot(exercises) }));

	$effect(() => {
		getWeightUnit();
		untrack(() => reshowWeights(exercises, weightFormat));
	});

	async function move(from: number, by: -1 | 1) {
		const to = from + by;
		if (to < 0 || to >= exercises.length) return;
		exercises = moveExercise(exercises, from, to);
		moveNotice = t('gym.routine.editor.moved', { position: to + 1, total: exercises.length });
		await tick();
		// The rows are drawn by index, so the focus has to follow the exercise; at
		// either end the button just used is disabled and would drop it.
		const row = form?.querySelectorAll('[data-testid="routine-exercise"]')[to];
		const buttons = [...(row?.querySelectorAll<HTMLButtonElement>('[data-move]') ?? [])];
		(buttons.find((b) => b.dataset.move === String(by) && !b.disabled) ??
			buttons.find((b) => !b.disabled))?.focus();
	}

	function addExercise() {
		exercises = [...exercises, emptyExercise()];
	}
	function removeExercise(i: number) {
		exercises = exercises.filter((_, idx) => idx !== i);
		if (exercises.length === 0) exercises = [emptyExercise()];
	}
	function addSet(ei: number) {
		exercises[ei].sets = [...exercises[ei].sets, emptySet()];
	}
	function removeSet(ei: number, si: number) {
		exercises[ei].sets = exercises[ei].sets.filter((_, idx) => idx !== si);
		if (exercises[ei].sets.length === 0) exercises[ei].sets = [emptySet()];
	}

	function setTypeLabel(s: GymSetType): string {
		return t(`gym.routine.setType.${s}`);
	}
	function modalityLabel(m: GymExerciseModality): string {
		return t(`gym.routine.modality.${m}`);
	}
	function schemeLabel(s: GymProgressionScheme): string {
		return t(`gym.routine.progression.${s}`);
	}

	/// The buttons a save, a conflict and its answers swap between.
	const SAVE_ROW = ['[data-testid="routine-load-latest"]', '[data-testid="routine-save"]'];

	async function keepMine() {
		if (saving) return;
		if (conflict?.kind !== 'changed') return;
		baseModifiedAt = conflict.lastModifiedAt;
		await save();
	}

	async function loadLatest() {
		if (!existing || saving) return;
		saving = true;
		try {
			const latest = await fetchGymRoutineDetail(existing.routine.id);
			if (!latest) {
				conflict = { kind: 'gone' };
				return;
			}
			({ title, notes, exercises } = formFrom(latest));
			baseModifiedAt = latest.routine.last_modified_at;
			conflict = null;
			error = '';
			dirty.rebaseline();
		} catch (e) {
			console.error('routine reload failed', e);
			showToast(t('session.loadLatestFailed'), 'error');
		} finally {
			saving = false;
		}
	}

	async function save() {
		if (refuseTooLong([title, ROUTINE_TITLE_MAX], [notes, ROUTINE_NOTES_MAX], ...exercises.map((x): [string, number] => [x.name, EXERCISE_NAME_MAX]))) return;
		if (saving) return;
		if (title.trim() === '') {
			error = t('gym.routine.editor.needTitle');
			return;
		}
		const problem = routineProblem(exercises);
		if (problem) {
			error = t(`gym.routine.editor.${problem}`);
			return;
		}
		error = '';
		// Writing an untouched form would move the routine's version under every
		// other open copy for no change.
		if (existing && conflict === null && !dirty.isDirty()) {
			onupdated?.();
			return;
		}
		const input: GymRoutineInput = {
			title: title.trim(),
			notes: notes.trim() || null,
			exercises: buildRoutineExercises(exercises, weightFormat),
		};
		saving = true;
		// Run once `saving` is cleared: the guard holds any navigation until then.
		let leave: (() => void) | undefined;
		try {
			if (existing && baseModifiedAt !== null && conflict?.kind !== 'gone') {
				const result = await updateGymRoutine(existing.routine.id, baseModifiedAt, input);
				if (result.status === 'changed') {
					conflict = { kind: 'changed', lastModifiedAt: result.lastModifiedAt };
					return;
				}
				if (result.status === 'gone') {
					conflict = { kind: 'gone' };
					return;
				}
				conflict = null;
				showToast(t('gym.routine.created'));
				dirty.rebaseline();
				leave = onupdated;
			} else {
				const routine = await createGymRoutine(input);
				showToast(t('gym.routine.created'));
				dirty.rebaseline();
				leave = () => oncreated?.(routine.id);
			}
		} catch (e) {
			console.error('routine save failed', e);
			error = t('gym.routine.saveFailed');
		} finally {
			saving = false;
		}
		leave?.();
	}
</script>

<datalist id="routine-exercise-names">
	{#each suggestions as name (name)}
		<option value={name}></option>
	{/each}
</datalist>

<UnsavedChangesGuard isDirty={dirty.isDirty} isBusy={() => saving} />

<div class="editor-form routine-editor" bind:this={form} aria-busy={saving}>
	<!-- Disabled whole while a save or a reload is out: whatever is typed then
	     would be marked saved, or replaced, without having been sent. -->
	<fieldset class="fields" disabled={saving}>
		{#if existing}
			<p class="edit-note" data-testid="routine-edit-note">
				{t('gym.routine.editor.loggedKept')}
				{#if existing.routine.club_id || existing.routine.is_public_template}
					{t('gym.routine.editor.sharedNote')}
				{/if}
			</p>
		{/if}
		<p class="visually-hidden" role="status">{moveNotice}</p>
		<div class="field">
			<label>
				<span class="section-label">{t('gym.routine.editor.titleLabel')}</span>
				<input
					class="text-input"
					type="text"
					bind:value={title}
					{@attach charLimit(ROUTINE_TITLE_MAX, () => title)}
					placeholder={t('gym.routine.editor.titlePlaceholder')}
					data-testid="routine-title"
					aria-describedby="{uid}-title-hint"
				/>
			</label>
			<span class="field-hint" id="{uid}-title-hint">{t('gym.routine.editor.titleHint')}</span>
		</div>

		{#each exercises as ex, ei (ei)}
			<div class="exercise-block item-card" data-testid="routine-exercise">
				<div class="field">
					<label for="{uid}-exercise-{ei}">
						<span class="section-label">{t('gym.editor.exerciseLabel')}</span>
					</label>
					<div class="exercise-head">
						<input
							id="{uid}-exercise-{ei}"
							class="text-input"
							type="text"
							list="routine-exercise-names"
							{@attach charLimit(EXERCISE_NAME_MAX, () => exercises[ei]?.name)}
							bind:value={exercises[ei].name}
							placeholder={t('gym.editor.exercisePlaceholder')}
							data-testid="routine-exercise-name"
							aria-describedby="{uid}-exercise-hint"
						/>
						<button
							class="icon-btn"
							type="button"
							data-move="-1"
							onclick={() => move(ei, -1)}
							disabled={ei === 0}
							aria-label={t('gym.routine.editor.moveUp')}
							data-testid="routine-move-up"
						>
							<span class="material-symbols" aria-hidden="true">arrow_upward</span>
						</button>
						<button
							class="icon-btn"
							type="button"
							data-move="1"
							onclick={() => move(ei, 1)}
							disabled={ei === exercises.length - 1}
							aria-label={t('gym.routine.editor.moveDown')}
							data-testid="routine-move-down"
						>
							<span class="material-symbols" aria-hidden="true">arrow_downward</span>
						</button>
						<button
							class="icon-btn"
							type="button"
							data-remove="exercise"
							onclick={handsFocusToNext(() => removeExercise(ei), '[data-remove="exercise"]')}
							aria-label={t('gym.editor.removeExercise')}
						>
							<span class="material-symbols" aria-hidden="true">close</span>
						</button>
					</div>
					<ExerciseDemoLink library={demos.current} name={ex.name} />
					{#if ei === 0}
						<span class="field-hint" id="{uid}-exercise-hint">{t('gym.routine.exerciseNameHint')}</span>
					{/if}
				</div>

				<div class="field inline-field">
					<label>
						<span class="section-label">{t('gym.routine.modality')}</span>
						<select
							class="text-input"
							bind:value={exercises[ei].modality}
							data-testid="routine-modality"
							aria-describedby="{uid}-modality-hint"
						>
							{#each MODALITIES as md (md)}
								<option value={md}>{modalityLabel(md)}</option>
							{/each}
						</select>
					</label>
					{#if ei === 0}
						<span class="field-hint" id="{uid}-modality-hint">{t('gym.routine.modalityHint')}</span>
					{/if}
				</div>

				<div class="set-scroll">
					<div class={['set-head', { wr: ex.modality === 'weight_reps' }]}>
						<span class="section-label set-cap">{t('gym.routine.setType')}</span>
						{#if ex.modality === 'weight_reps' || ex.modality === 'bodyweight_reps'}
							<span class="section-label set-cap">{t('gym.routine.targetReps')}</span>
						{:else if ex.modality === 'time'}
							<span class="section-label set-cap">{t('gym.routine.targetDuration')}</span>
						{:else}
							<span class="section-label set-cap">{t('gym.routine.targetDistance')}</span>
						{/if}
						{#if ex.modality === 'weight_reps'}
							<span class="section-label set-cap"
								>{t('gym.routine.targetWeight', { unit: weightUnitLabel() })}</span
							>
						{/if}
						<span class="section-label set-cap">{t('gym.routine.restLabel')}</span>
						<span class="section-label set-cap"><MetricLabel metric="rpe" /></span>
						<span></span>
					</div>

					{#each ex.sets as set, si (si)}
						<div class={['set-row', { wr: ex.modality === 'weight_reps' }]}>
							<select
								class="text-input"
								bind:value={exercises[ei].sets[si].setType}
								aria-label={t('gym.routine.setType')}
								data-testid="routine-set-type"
								aria-describedby="{uid}-set-hint"
							>
								{#each SET_TYPES as st (st)}
									<option value={st}>{setTypeLabel(st)}</option>
								{/each}
							</select>

							{#if ex.modality === 'weight_reps' || ex.modality === 'bodyweight_reps'}
								<span class="rep-range">
									<input
										class="text-input"
										type="number"
										inputmode="numeric"
										min="0"
										bind:value={exercises[ei].sets[si].reps}
										aria-label={t('gym.routine.targetReps')}
										data-testid="routine-set-reps"
										aria-describedby="{uid}-set-hint"
									/>
									<span class="range-sep">{t('gym.routine.targetRepsMax')}</span>
									<input
										class="text-input"
										type="number"
										inputmode="numeric"
										min="0"
										bind:value={exercises[ei].sets[si].repsMax}
										aria-label={t('gym.routine.targetRepsMax')}
										data-testid="routine-set-reps-max"
										aria-describedby="{uid}-set-hint"
									/>
								</span>
							{:else if ex.modality === 'time'}
								<input
									class="text-input"
									type="number"
									inputmode="numeric"
									min="0"
									bind:value={exercises[ei].sets[si].duration}
									aria-label={t('gym.routine.targetDuration')}
									data-testid="routine-set-duration"
									aria-describedby="{uid}-set-hint"
								/>
							{:else}
								<input
									class="text-input"
									type="number"
									inputmode="decimal"
									min="0"
									bind:value={exercises[ei].sets[si].distance}
									aria-label={t('gym.routine.targetDistance')}
									data-testid="routine-set-distance"
									aria-describedby="{uid}-set-hint"
								/>
							{/if}

							{#if ex.modality === 'weight_reps'}
								<input
									class="text-input"
									type="number"
									inputmode="decimal"
									min="0"
									step="0.5"
									bind:value={exercises[ei].sets[si].weight}
									placeholder={percentTarget(set) == null ? '' : `${percentTarget(set)}%`}
									aria-label={t('gym.routine.targetWeight', { unit: weightUnitLabel() })}
									data-testid="routine-set-weight"
									aria-describedby="{uid}-set-hint"
								/>
							{/if}

							<input
								class="text-input"
								type="number"
								inputmode="numeric"
								min="0"
								max="3600"
								bind:value={exercises[ei].sets[si].rest}
								aria-label={t('gym.routine.restLabel')}
								data-testid="routine-set-rest"
								aria-describedby="{uid}-set-hint"
							/>

							<input
								class="text-input"
								type="number"
								inputmode="decimal"
								min="0"
								max="10"
								step="0.5"
								bind:value={exercises[ei].sets[si].rpe}
								aria-label={metricName('rpe')}
								data-testid="routine-set-rpe"
								aria-describedby="{uid}-set-hint"
							/>

							<button
								class="icon-btn"
								type="button"
								data-remove="set-{ei}"
								onclick={handsFocusToNext(() => removeSet(ei, si), `[data-remove="set-${ei}"]`)}
								aria-label={t('gym.editor.removeSet')}
							>
								<span class="material-symbols" aria-hidden="true">remove</span>
							</button>
						</div>
					{/each}
				</div>

				{#if ei === 0}
					<span class="field-hint" id="{uid}-set-hint">{t('gym.routine.setHint')}</span>
				{/if}

				<button class="btn btn-sm btn-outline" type="button" onclick={() => addSet(ei)}>
					<span class="material-symbols" aria-hidden="true">add</span>
					{t('gym.editor.addSet')}
				</button>

				<label class={['checkbox-card', { disabled: ei === exercises.length - 1 }]}>
					<input
						type="checkbox"
						bind:checked={exercises[ei].supersetWithNext}
						disabled={ei === exercises.length - 1}
						data-testid="routine-superset-toggle"
					/>
					<span class="checkbox-text">
						<strong>{t('gym.routine.supersetToggle')}</strong>
						<span class="hint">{t('gym.routine.supersetHint')}</span>
					</span>
				</label>

				<details bind:open={exercises[ei].advancedOpen} class="advanced">
					<summary>{t('gym.routine.advanced')}</summary>
					<div class="advanced-body">
						<div class="field">
							<label>
								<span class="section-label">{t('gym.routine.progression')}</span>
								<select
									class="text-input"
									bind:value={exercises[ei].progression}
									data-testid="routine-progression"
									aria-describedby="{uid}-progression-hint-{ei}"
								>
									{#each SCHEMES as sc (sc)}
										<option value={sc}>{schemeLabel(sc)}</option>
									{/each}
								</select>
							</label>
							<span class="field-hint" id="{uid}-progression-hint-{ei}">
								{t('gym.routine.progressionHint')}
							</span>
						</div>

						{#if ex.progression === 'linear' || ex.progression === 'double_progression' || ex.progression === 'five_by_five' || ex.progression === 'rpe_autoreg'}
							<div class="field">
								<label>
									<span class="section-label"
										>{t('gym.routine.progression.incrementLabel', { unit: weightUnitLabel() })}</span
									>
									<input
										class="text-input"
										type="number"
										inputmode="decimal"
										min="0"
										step="0.5"
										bind:value={exercises[ei].incrementKg}
										data-testid="routine-progression-increment"
										aria-describedby="{uid}-increment-hint-{ei}"
									/>
								</label>
								<span class="field-hint" id="{uid}-increment-hint-{ei}">
									{t('gym.routine.incrementHint')}
								</span>
							</div>
						{/if}

						{#if ex.progression === 'percent_cycle'}
							<div class="field">
								<span class="section-label"
									><MetricLabel metric="e1rm" variant="percent" labelFor="{uid}-pct-{ei}" /></span
								>
								<input
									id="{uid}-pct-{ei}"
									class="text-input"
									type="number"
									inputmode="decimal"
									min="0"
									max="200"
									bind:value={exercises[ei].percent}
									data-testid="routine-progression-percent"
									aria-describedby="{uid}-percent-cycle-hint-{ei}"
								/>
							</div>
							<div class="field">
								<span class="section-label"
									><MetricLabel
										metric="e1rm"
										variant="oneRm"
										params={{ unit: weightUnitLabel() }}
										labelFor="{uid}-onerm-{ei}"
										plain
									/></span
								>
								<input
									id="{uid}-onerm-{ei}"
									class="text-input"
									type="number"
									inputmode="decimal"
									min="0"
									bind:value={exercises[ei].oneRm}
									data-testid="routine-progression-onerm"
									aria-describedby="{uid}-percent-cycle-hint-{ei}"
								/>
							</div>
							<span class="field-hint" id="{uid}-percent-cycle-hint-{ei}">
								{t('gym.routine.percentCycleHint')}
							</span>
						{/if}

						{#if ex.progression === 'rpe_autoreg'}
							<div class="field">
								<span class="section-label"
									><MetricLabel metric="rpe" variant="target" labelFor="{uid}-target-rpe-{ei}" plain /></span
								>
								<input
									id="{uid}-target-rpe-{ei}"
									class="text-input"
									type="number"
									inputmode="decimal"
									min="0"
									max="10"
									step="0.5"
									bind:value={exercises[ei].targetRpe}
									data-testid="routine-progression-rpe"
									aria-describedby="{uid}-target-rpe-hint-{ei}"
								/>
							</div>
							<span class="field-hint" id="{uid}-target-rpe-hint-{ei}">
								{t('gym.routine.targetRpeHint')}
							</span>
						{/if}
					</div>
				</details>
			</div>
		{/each}

		<button
			class="btn btn-secondary"
			type="button"
			onclick={addExercise}
			data-testid="routine-add-exercise"
		>
			<span class="material-symbols" aria-hidden="true">add</span>
			{t('gym.editor.addExercise')}
		</button>

		<label class="field">
			<span class="section-label">{t('gym.routine.editor.notesLabel')}</span>
			<textarea
				class="text-input"
				rows="2"
				{@attach charLimit(ROUTINE_NOTES_MAX, () => notes)}
				bind:value={notes}
				data-testid="routine-notes"
			></textarea>
		</label>

		{#if error}
			<p class="form-error" role="alert">{error}</p>
		{/if}

	</fieldset>
		{#if conflict}
			<div class="conflict" role="alert" data-testid="routine-conflict">
				<strong>
					{conflict.kind === 'changed'
						? t('gym.routine.editor.changedTitle')
						: t('gym.routine.editor.goneTitle')}
				</strong>
				<p>
					{conflict.kind === 'changed'
						? t('gym.routine.editor.changedBody')
						: t('gym.routine.editor.goneBody')}
				</p>
			</div>
		{/if}

		<div class="actions">
			<button class="btn btn-outline" type="button" onclick={oncancel} disabled={saving}>
				{t('gym.routine.editor.cancel')}
			</button>
			{#if conflict?.kind === 'changed'}
				<button
					class="btn btn-outline"
					type="button"
					onclick={handsFocus(loadLatest, SAVE_ROW)}
					aria-disabled={saving}
					data-testid="routine-load-latest"
				>
					{t('session.loadLatest')}
				</button>
				<button
					class="btn btn-primary"
					type="button"
					onclick={handsFocus(keepMine, SAVE_ROW)}
					aria-disabled={saving}
					data-testid="routine-keep-mine"
				>
					{t('session.keepMine')}
				</button>
			{:else}
				<button
					class="btn btn-primary"
					type="button"
					onclick={handsFocus(save, SAVE_ROW)}
					aria-disabled={saving}
					data-testid="routine-save"
				>
					{conflict ? t('gym.routine.editor.saveAsNew') : t('gym.routine.editor.save')}
				</button>
			{/if}
		</div>
</div>

<style>
	.fields {
		display: contents;
	}

	.routine-editor {
		gap: var(--space-lg);
	}

	/* The shared layer supplies field chrome; the set grid needs a shared
	   control height + tabular numerals on top. */
	.routine-editor input[type='text'],
	.routine-editor input[type='number'],
	.routine-editor select {
		min-height: 2.4rem;
		transition: border-color var(--transition-fast);
	}
	.routine-editor input[type='number'] {
		font-variant-numeric: tabular-nums;
	}

	.field {
		flex: 1;
		min-width: 0;
	}
	.inline-field {
		max-width: 16rem;
		flex: none;
	}

	.exercise-block {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-bg-secondary);
	}
	.exercise-head {
		display: flex;
		gap: var(--space-sm);
		align-items: center;
	}
	.exercise-head input[type='text'] {
		flex: 1;
	}

	/* Set type / reps / weight / rest share one grid so the columns line up
	   across every set in an exercise; the header row uses the same template.
	   Six labelled numeric columns can't reflow into a 320px screen without
	   losing a field, so the group scrolls as one block (WCAG 1.4.10) and
	   every row is pinned to the same min-width — otherwise each row would
	   size to its own content inside the scroller and the columns would
	   stop lining up. Keep the min-width sums in step with the templates. */
	.set-scroll {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
		max-width: 100%;
		overflow-x: auto;
	}
	.set-head,
	.set-row {
		display: grid;
		grid-template-columns: 8rem minmax(7rem, 1fr) 6rem 5rem 2.25rem;
		gap: var(--space-sm);
		align-items: center;
		min-width: calc(28.25rem + 4 * var(--space-sm));
	}
	.set-head.wr,
	.set-row.wr {
		grid-template-columns: 8rem minmax(7rem, 1fr) 6rem 6rem 5rem 2.25rem;
		min-width: calc(34.25rem + 5 * var(--space-sm));
	}
	.set-head {
		gap: var(--space-sm);
	}
	.set-cap {
		margin: 0;
	}
	.rep-range {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
	}
	.range-sep {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		flex-shrink: 0;
	}

	.editor-form .checkbox-card {
		flex-direction: row;
		align-items: flex-start;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		cursor: pointer;
	}
	.checkbox-card.disabled {
		opacity: 0.5;
		cursor: not-allowed;
	}
	.checkbox-card input {
		width: auto;
		accent-color: var(--color-primary);
	}
	.checkbox-text {
		font-size: 0.9rem;
		color: var(--color-text);
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
	}
	.checkbox-text .hint {
		font-size: 0.85rem;
		font-weight: 400;
		color: var(--color-text-secondary);
	}

	.advanced {
		border-top: 1px solid var(--color-border);
		padding-top: var(--space-sm);
	}
	.advanced summary {
		cursor: pointer;
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-text-secondary);
	}
	.advanced-body {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
		padding-top: var(--space-md);
	}
	.advanced-body .field {
		max-width: 16rem;
	}

	.icon-btn {
		background: none;
		border: none;
		cursor: pointer;
		color: var(--color-text-tertiary);
		padding: var(--space-2xs);
		border-radius: var(--radius-sm);
		display: inline-flex;
		align-items: center;
		justify-content: center;
		flex-shrink: 0;
	}
	.icon-btn:hover {
		color: var(--color-danger-text);
		background: var(--color-danger-light);
	}
	.icon-btn:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 1px;
	}

	.icon-btn:disabled {
		opacity: 0.4;
		cursor: not-allowed;
	}

	.edit-note {
		margin: 0;
		font-size: 0.9rem;
		color: var(--color-text-secondary);
	}
	.conflict {
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-bg-secondary);
	}
	.conflict p {
		margin: var(--space-xs) 0 0;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}

	.actions {
		flex-wrap: wrap;
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
	}
	.form-error {
		color: var(--color-danger-text);
		margin: 0;
	}

	@media (max-width: 17rem) {
		.exercise-head {
			flex-wrap: wrap;
		}
		.exercise-head input[type='text'] {
			flex-basis: 100%;
		}
	}
</style>
