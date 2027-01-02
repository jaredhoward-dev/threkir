<script lang="ts">
	import { charLimit, refuseTooLong } from '#lib/util/char_limit.svelte.ts';
	import { onMount, untrack } from 'svelte';
	import { DbError } from '#lib/core/supabase_error.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import {
		markWorkoutCompleted,
		markWorkoutSkipped,
		movePlanWorkout,
		updatePlanWorkout
	} from '#lib/core/data.ts';
	import {
		isWorkoutCompleted,
		isWorkoutSkipped,
		parseISO,
		type WorkoutKind
	} from '#lib/training/training.ts';
	import {
		formShowsSteps,
		saveClearsSteps,
		saveCutsSteps,
		structureForm,
		structureToSave,
		type StepSizeField,
		type StructureForm
	} from '#lib/training/workout_structure_form.ts';
	import { workoutKindLabel } from '#lib/training/workout_labels.ts';
	import { RACE_GOAL_MAX_HOURS, RACE_PRIORITIES, type RacePriority } from '#lib/training/plan_races.ts';
	import { raceGoalInputSeconds } from '#lib/training/race_goal_input.ts';
	import {
		parseTargetRange,
		RPE_BOUNDS,
		TARGET_HR_BOUNDS,
		type ParsedRange,
		type RangeBounds
	} from '#lib/training/workout_prescription.ts';
	import { hrPrescriptionEnabled } from '#lib/training/hr_prescription_gate.ts';
	import type { WorkoutMoveDay } from '#lib/training/plan_move.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import { getUnit } from '#lib/format/units.svelte.ts';
	import {
		paceParts,
		paceToleranceFromUnit,
		paceToleranceToUnit
	} from '#lib/format/pace_format.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import type { PlanWorkout } from '#lib/types.ts';
	import type { JsonObject } from '#lib/types.ts';
	import Modal from './Modal.svelte';
	import UnsavedChangesGuard from './UnsavedChangesGuard.svelte';
	import { trackDirty } from '#lib/core/form_dirty.ts';

	const RACE_NAME_MAX = 120;
	const PACE_ZONE_MAX = 16;
	const WORKOUT_NOTES_MAX = 500;

	interface Props {
		workout: PlanWorkout;
		/// Days this workout may move to (plan_move.ts); none hides the field.
		moveDays?: WorkoutMoveDay<PlanWorkout>[];
		onClose: () => void;
		onSaved: () => void;
	}
	let { workout, moveDays = [], onClose, onSaved }: Props = $props();
	const uid = $props.id();

	// All inputs are rendered + stored in the user's preferred unit so
	// the form matches the rest of the app. Conversion to the canonical
	// metric storage shape (metres + sec/km) happens at save time only.
	const METRES_PER_MILE = 1609.344;
	const unit = getUnit();
	const distanceDivisor = unit === 'mi' ? METRES_PER_MILE : 1000;
	const paceFactor = unit === 'mi' ? METRES_PER_MILE / 1000 : 1;

	function paceFromCanonical(sec: number): number {
		return sec * paceFactor;
	}

	// Local form state. Initialised from the workout row and only pushed to
	// the server when the user hits Save, so cancelling restores cleanly.
	// Each initialiser runs inside `untrack` because we want a one-time
	// snapshot of the prop — without it, Svelte 5 (correctly) warns that
	// reading the reactive `workout` prop here captures only its initial
	// value and won't track later changes. That's the intended behaviour:
	// the form holds its own state until Save / Cancel.
	let kind = $state<WorkoutKind>(untrack(() => workout.kind as WorkoutKind));
	let distance = $state<number | null>(untrack(() =>
		workout.target_distance_m != null
			? +(workout.target_distance_m / distanceDivisor).toFixed(2)
			: null
	));
	let paceMin = $state<number | null>(untrack(() =>
		workout.target_pace_sec_per_km != null
			? paceParts(paceFromCanonical(workout.target_pace_sec_per_km)).minutes
			: null
	));
	let paceSec = $state<number | null>(untrack(() =>
		workout.target_pace_sec_per_km != null
			? paceParts(paceFromCanonical(workout.target_pace_sec_per_km)).seconds
			: null
	));
	let paceEndMin = $state<number | null>(untrack(() =>
		workout.target_pace_end_sec_per_km != null
			? paceParts(paceFromCanonical(workout.target_pace_end_sec_per_km)).minutes
			: null
	));
	let paceEndSec = $state<number | null>(untrack(() =>
		workout.target_pace_end_sec_per_km != null
			? paceParts(paceFromCanonical(workout.target_pace_end_sec_per_km)).seconds
			: null
	));
	let toleranceSec = $state<number | null>(
		untrack(() =>
			workout.target_pace_tolerance_sec != null
				? paceToleranceToUnit(workout.target_pace_tolerance_sec, unit)
				: null
		)
	);
	let zone = $state<string>(untrack(() => workout.pace_zone ?? ''));
	let notes = $state<string>(untrack(() => workout.notes ?? ''));
	let raceName = $state<string>(untrack(() => workout.race_name ?? ''));
	let racePriority = $state<string>(untrack(() => workout.race_priority ?? ''));
	const initialGoal = untrack(() =>
		workout.kind === 'race' ? (workout.target_duration_seconds ?? null) : null
	);
	let goalHours = $state<number | null>(initialGoal != null ? Math.floor(initialGoal / 3600) : null);
	let goalMin = $state<number | null>(
		initialGoal != null ? Math.floor((initialGoal % 3600) / 60) : null
	);
	let goalSec = $state<number | null>(initialGoal != null ? initialGoal % 60 : null);
	let rpeMin = $state<number | null>(untrack(() => workout.target_rpe_min ?? null));
	let rpeMax = $state<number | null>(untrack(() => workout.target_rpe_max ?? null));
	let hrPrescription = $state(false);
	onMount(() => {
		void hrPrescriptionEnabled().then((on) => (hrPrescription = on));
	});
	let hrMin = $state<number | null>(untrack(() => workout.target_hr_min_bpm ?? null));
	let hrMax = $state<number | null>(untrack(() => workout.target_hr_max_bpm ?? null));

	const initialForm = untrack(() => structureForm(workout.structure, workout.kind, unit));
	let form = $state<StructureForm>(structuredClone(initialForm));

	let busy = $state(false);
	let error = $state<string | null>(null);
	/// The day to move to; '' keeps the workout where it is.
	let moveTo = $state('');

	function dayLabel(iso: string): string {
		return parseISO(iso).toLocaleDateString(activeFormatLocale(), {
			weekday: 'short',
			day: 'numeric',
			month: 'short'
		});
	}

	const dirty = trackDirty(() => ({
		moveTo,
		kind,
		distance,
		paceMin,
		paceSec,
		paceEndMin,
		paceEndSec,
		toleranceSec,
		zone,
		notes,
		raceName,
		racePriority,
		goalHours,
		goalMin,
		goalSec,
		rpeMin,
		rpeMax,
		hrMin,
		hrMax,
		form: $state.snapshot(form),
	}));

	// Workouts can be completed two ways: (1) auto-matched from a tracked
	// run via /runs (sets completed_run_id), or (2) the user taps
	// "Mark as done" here when they ran without recording — sets the
	// manually_completed flag instead. The two are mutually compatible:
	// linking a real run later overrides the manual flag without losing
	// the timestamp. These are read-only views of `workout`, so they
	// derive (re-evaluate when the prop changes) rather than capture once.
	const wasCompleted = $derived(isWorkoutCompleted(workout));
	const wasSkipped = $derived(isWorkoutSkipped(workout));
	const hasLinkedRun = $derived(workout.completed_run_id != null);
	const showStructure = $derived(formShowsSteps(kind, workout.kind, workout.structure));

	// The distance and pace as typed, or as stored while their fields are as
	// they opened: the fields round for display, and reading that back would
	// look like an edit and move steps nobody meant to touch.
	const openedTargets = untrack(() => ({ distance, paceMin, paceSec }));
	function typedTargets(): { distanceM: number | null; paceSecPerKm: number | null } {
		const distanceM =
			distance === openedTargets.distance
				? (workout.target_distance_m ?? null)
				: distance != null
					? distance * distanceDivisor
					: null;
		const paceUnit = paceMin != null ? paceMin * 60 + (paceSec ?? 0) : null;
		const paceSecPerKm =
			paceMin === openedTargets.paceMin && paceSec === openedTargets.paceSec
				? (workout.target_pace_sec_per_km ?? null)
				: paceUnit != null
					? Math.round(paceUnit / paceFactor)
					: null;
		return { distanceM, paceSecPerKm };
	}
	function stepsArgs() {
		return {
			form: $state.snapshot(form) as StructureForm,
			initial: initialForm,
			stored: workout.structure,
			kind,
			storedKind: workout.kind,
			unit,
			from: {
				distanceM: workout.target_distance_m ?? null,
				paceSecPerKm: workout.target_pace_sec_per_km ?? null
			},
			to: typedTargets()
		};
	}
	const clearsSteps = $derived(saveClearsSteps(stepsArgs()));
	const cutsSteps = $derived(saveCutsSteps(stepsArgs()));

	const kindOptions: WorkoutKind[] = [
		'easy', 'long', 'recovery', 'tempo', 'interval', 'marathon_pace', 'race', 'rest',
		...untrack(() => (workout.kind === 'walk_run' ? (['walk_run'] as const) : []))
	];

	/// Edits saved on the way to Mark done / Skip whose toggle then failed: the
	/// parent has to reload even if the runner closes the editor next.
	let editsSaved = false;

	function close() {
		if (editsSaved) onSaved();
		else onClose();
	}

	/// Mark done and Skip close the editor, so any unsaved edits are saved
	/// first rather than dropped. False when that save was refused, and the
	/// toggle must not run.
	async function saveEditsFirst(): Promise<boolean> {
		if (!dirty.isDirty()) return true;
		if (!(await persist())) return false;
		dirty.rebaseline();
		editsSaved = true;
		return true;
	}

	async function toggleCompleted() {
		if (busy) return;
		error = null;
		if (!(await saveEditsFirst())) return;
		busy = true;
		try {
			if (wasCompleted) {
				// Both paths clear via runId=null. The unlink confirm flow on
				// the workout-detail page handles linked-run unlinking with
				// a dialog; here we keep it one-tap because the user is in
				// an editor context.
				await markWorkoutCompleted(workout.id, null);
			} else {
				await markWorkoutCompleted(workout.id, null, { manual: true });
			}
			dirty.rebaseline();
			onSaved();
		} catch (e: unknown) {
			const key = wasCompleted ? 'workoutEditor.markNotDoneFailed' : 'workoutEditor.markDoneFailed';
			error = t(key, { error: errorCopy(e, t, key) });
		} finally {
			busy = false;
		}
	}

	async function toggleSkipped() {
		if (busy) return;
		error = null;
		if (!(await saveEditsFirst())) return;
		busy = true;
		try {
			// Skipping clears any manual completion server-side; un-skipping
			// just drops the flag and leaves the workout as a plain to-do.
			await markWorkoutSkipped(workout.id, !wasSkipped);
			dirty.rebaseline();
			onSaved();
		} catch (e: unknown) {
			const key = wasSkipped ? 'workoutEditor.unskipFailed' : 'workoutEditor.skipFailed';
			error = t(key, { error: errorCopy(e, t, key) });
		} finally {
			busy = false;
		}
	}

	function rangeError(range: ParsedRange, bounds: RangeBounds): string | null {
		if (range.ok) return null;
		if (range.reason === 'reversed') return t('workoutEditor.targetRangeReversed');
		return t('workoutEditor.targetRangeOutOfBounds', { min: bounds.min, max: bounds.max });
	}

	async function save() {
		if (busy) return;
		error = null;
		if (!(await persist())) return;
		dirty.rebaseline();
		onSaved();
	}

	/// Validate and write the form. Sets `error` and answers false on any
	/// refusal; the caller decides what a success closes.
	async function persist(): Promise<boolean> {
		if (refuseTooLong([kind === 'race' ? raceName : null, RACE_NAME_MAX], [kind === 'rest' ? null : zone, PACE_ZONE_MAX], [notes, WORKOUT_NOTES_MAX])) return false;
		const goal = raceGoalInputSeconds(goalHours, goalMin, goalSec);
		if (kind === 'race' && !goal.ok) {
			error = t('workoutEditor.raceGoalInvalid', { max: RACE_GOAL_MAX_HOURS });
			return false;
		}
		const isRestKind = kind === 'rest';
		const rpe = isRestKind
			? ({ ok: true, min: null, max: null } as const)
			: parseTargetRange(rpeMin, rpeMax, RPE_BOUNDS);
		const hr = isRestKind
			? ({ ok: true, min: null, max: null } as const)
			: parseTargetRange(hrMin, hrMax, TARGET_HR_BOUNDS);
		if (!rpe.ok) {
			error = rangeError(rpe, RPE_BOUNDS);
			return false;
		}
		if (hrPrescription && !hr.ok) {
			error = rangeError(hr, TARGET_HR_BOUNDS);
			return false;
		}
		busy = true;
		try {
			// Move first: it is the step the server may refuse (the day was
			// taken by a completed workout since the page loaded), and a
			// refusal then leaves the rest of the form unsaved with it.
			if (moveTo) await movePlanWorkout(workout.id, moveTo);
			const paceStartUnit =
				paceMin != null ? paceMin * 60 + (paceSec ?? 0) : null;
			const paceEndUnit =
				paceEndMin != null ? paceEndMin * 60 + (paceEndSec ?? 0) : null;
			// The pace columns are whole seconds per km, and a /mi pace
			// converts to a fraction of one: unrounded, PostgREST refused the
			// write ("invalid input syntax for type integer") and every save of
			// a paced workout by a mile runner failed.
			const paceStart =
				paceStartUnit != null ? Math.round(paceStartUnit / paceFactor) : null;
			const paceEnd =
				paceEndUnit != null ? Math.round(paceEndUnit / paceFactor) : null;
			const isRest = kind === 'rest';
			const nextStructure = structureToSave(stepsArgs());
			const isRace = kind === 'race';
			const raceFields = isRace
				? {
						race_name: raceName.trim() || null,
						race_priority: (RACE_PRIORITIES as readonly string[]).includes(racePriority)
							? (racePriority as RacePriority)
							: null,
						target_duration_seconds: goal.ok ? goal.seconds : null
					}
				: {
						race_name: null,
						race_priority: null,
						...(workout.kind === 'race' ? { target_duration_seconds: null } : {})
					};
			await updatePlanWorkout(workout.id, {
				...raceFields,
				kind,
				target_distance_m: isRest
					? null
					: distance != null
						? distance * distanceDivisor
						: null,
				target_pace_sec_per_km: isRest ? null : paceStart,
				target_pace_end_sec_per_km: isRest ? null : paceEnd,
				target_pace_tolerance_sec:
					isRest || toleranceSec == null ? null : paceToleranceFromUnit(toleranceSec, unit),
				pace_zone: isRest ? null : zone.trim() || null,
				notes: notes.trim() || null,
				structure: nextStructure as unknown as JsonObject | null,
				target_rpe_min: rpe.min,
				target_rpe_max: rpe.max,
				...(hrPrescription && hr.ok
					? { target_hr_min_bpm: hr.min, target_hr_max_bpm: hr.max }
					: isRestKind
						? { target_hr_min_bpm: null, target_hr_max_bpm: null }
						: {})
			});
			return true;
		} catch (e: unknown) {
			error =
				e instanceof DbError && e.code === '42501' && (hrMin != null || hrMax != null)
					? t('workoutEditor.hrTargetNeedsConsent')
					: t('workoutEditor.saveFailedDetail', {
							error: errorCopy(e, t, 'workoutEditor.saveFailedDetail'),
						});
			return false;
		} finally {
			busy = false;
		}
	}
</script>

<UnsavedChangesGuard isDirty={dirty.isDirty} />

{#snippet stepSize(field: StepSizeField, name: string, cls: string, step: string, measure: string)}
	{#if field.by === 'distance'}
		<label class={cls}>
			<span>{name} <span class="hint">{unit}</span></span>
			<input
				type="number"
				min="0"
				{step}
				bind:value={field.distance}
				aria-describedby="wo-measure-hint"
			/>
		</label>
	{:else}
		<div class="timed {cls}" role="group" aria-label={name} aria-describedby="wo-measure-hint">
			<span class="field-label" aria-hidden="true">{name}</span>
			<div class="pace-row">
				<input
					type="number"
					min="0"
					bind:value={field.minutes}
					placeholder={t('workoutEditor.min')}
					aria-label={t('workoutEditor.stepMinutes', { step: name })}
					aria-describedby="wo-measure-hint"
				/>
				<span>:</span>
				<input
					type="number"
					min="0"
					max="59"
					bind:value={field.seconds}
					placeholder={t('workoutEditor.sec')}
					aria-label={t('workoutEditor.stepSeconds', { step: name })}
					aria-describedby="wo-measure-hint"
				/>
			</div>
		</div>
	{/if}
	<label class="measure">
		<span>{t('workoutEditor.measuredBy', { step: name })}</span>
		<select bind:value={field.by} aria-describedby="wo-measure-hint" data-testid={measure}>
			<option value="distance">{t('workoutEditor.byDistance')}</option>
			<option value="time">{t('workoutEditor.byTime')}</option>
		</select>
	</label>
{/snippet}

<Modal
	open={true}
	title={t('workoutEditor.title', { date: workout.scheduled_date ?? '' })}
	onclose={close}
>
	<div class="editor-form">
		{#if moveDays.length > 0}
			<div class="field">
				<label class="field-label" for="{uid}-move">{t('workoutEditor.moveDay')}</label>
				<select
					id="{uid}-move"
					bind:value={moveTo}
					aria-describedby="wo-move-hint"
					data-testid="workout-move-day"
				>
					<option value="">{dayLabel(workout.scheduled_date)}</option>
					{#each moveDays as d (d.date)}
						<option value={d.date}>
							{d.occupant
								? t('workoutEditor.moveDaySwap', {
										day: dayLabel(d.date),
										kind: workoutKindLabel(d.occupant.kind)
									})
								: dayLabel(d.date)}
						</option>
					{/each}
				</select>
				<span class="hint" id="wo-move-hint">{t('workoutEditor.moveDayHint')}</span>
			</div>
		{/if}

		<div class="field">
			<label class="field-label" for="{uid}-kind">{t('workoutEditor.kind')}</label>
			<select id="{uid}-kind" bind:value={kind} aria-describedby="wo-kind-hint">
				{#each kindOptions as k}
					<option value={k}>{workoutKindLabel(k)}</option>
				{/each}
			</select>
			<span class="hint" id="wo-kind-hint">{t('workoutEditor.kindHint')}</span>
		</div>

		{#if kind === 'race'}
			<div class="field">
				<label class="field-label" for="{uid}-race-name">{t('workoutEditor.raceName')}</label>
				<input
					id="{uid}-race-name"
					type="text"
					bind:value={raceName}
					{@attach charLimit(RACE_NAME_MAX, () => raceName)}
					aria-describedby="wo-race-name-hint"
				/>
				<span class="hint" id="wo-race-name-hint">{t('workoutEditor.raceNameHint')}</span>
			</div>

			<div class="field">
				<label class="field-label" for="{uid}-race-priority"
					>{t('workoutEditor.racePriority')}</label
				>
				<select
					id="{uid}-race-priority"
					bind:value={racePriority}
					aria-describedby="wo-race-priority-hint"
				>
					<option value="">{t('workoutEditor.racePriorityAuto')}</option>
					<option value="A">{t('workoutEditor.racePriorityA')}</option>
					<option value="B">{t('workoutEditor.racePriorityB')}</option>
					<option value="C">{t('workoutEditor.racePriorityC')}</option>
				</select>
				<span class="hint" id="wo-race-priority-hint">{t('workoutEditor.racePriorityHint')}</span>
			</div>

			<fieldset>
				<legend>{t('workoutEditor.raceGoalTime')}</legend>
				<div class="pace-row">
					<input
						type="number"
						min="0"
						max={RACE_GOAL_MAX_HOURS}
						bind:value={goalHours}
						placeholder={t('workoutEditor.hours')}
						aria-label={t('workoutEditor.raceGoalHours')}
						aria-describedby="wo-race-goal-hint"
					/>
					<span>:</span>
					<input
						type="number"
						min="0"
						max="59"
						bind:value={goalMin}
						placeholder={t('workoutEditor.min')}
						aria-label={t('workoutEditor.raceGoalMinutes')}
						aria-describedby="wo-race-goal-hint"
					/>
					<span>:</span>
					<input
						type="number"
						min="0"
						max="59"
						bind:value={goalSec}
						placeholder={t('workoutEditor.sec')}
						aria-label={t('workoutEditor.raceGoalSeconds')}
						aria-describedby="wo-race-goal-hint"
					/>
				</div>
				<p class="hint" id="wo-race-goal-hint">{t('workoutEditor.raceGoalHint')}</p>
			</fieldset>
		{/if}

		{#if kind !== 'rest'}
			<div class="field">
				<label>
					<span>{t('workoutEditor.distance')} <span class="hint">{unit}</span></span>
					<input
						type="number"
						min="0"
						step="0.1"
						bind:value={distance}
						aria-describedby="wo-distance-hint"
					/>
				</label>
				<span class="hint" id="wo-distance-hint">{t('workoutEditor.distanceHint')}</span>
			</div>

			<fieldset>
				<legend>{t('workoutEditor.targetPace')} <span class="hint">{t('workoutEditor.perUnit', { unit })}</span></legend>
				<div class="pace-row">
					<input
						type="number"
						min="0"
						max="59"
						bind:value={paceMin}
						placeholder={t('workoutEditor.min')}
						aria-label={t('workoutEditor.paceFromMinutes')}
						aria-describedby="wo-pace-hint wo-pace-end-hint"
					/>
					<span>:</span>
					<input
						type="number"
						min="0"
						max="59"
						bind:value={paceSec}
						placeholder={t('workoutEditor.sec')}
						aria-label={t('workoutEditor.paceFromSeconds')}
						aria-describedby="wo-pace-hint wo-pace-end-hint"
					/>
					<span class="arrow">→</span>
					<input
						type="number"
						min="0"
						max="59"
						bind:value={paceEndMin}
						placeholder={t('workoutEditor.min')}
						aria-label={t('workoutEditor.paceToMinutes')}
						aria-describedby="wo-pace-hint wo-pace-end-hint"
					/>
					<span>:</span>
					<input
						type="number"
						min="0"
						max="59"
						bind:value={paceEndSec}
						placeholder={t('workoutEditor.sec')}
						aria-label={t('workoutEditor.paceToSeconds')}
						aria-describedby="wo-pace-hint wo-pace-end-hint"
					/>
				</div>
				<p class="hint" id="wo-pace-hint">{t('workoutEditor.targetPaceHint')}</p>
				<p class="hint" id="wo-pace-end-hint">
					{t('workoutEditor.paceEndHint')}
				</p>
			</fieldset>

			<div class="field">
				<label>
					<span
						>{t('workoutEditor.paceTolerance')}
						<span class="hint">{t('workoutEditor.plusMinusSeconds', { unit })}</span></span
					>
					<input
						type="number"
						min="0"
						max="60"
						bind:value={toleranceSec}
						aria-describedby="wo-tolerance-hint"
					/>
				</label>
				<span class="hint" id="wo-tolerance-hint">{t('workoutEditor.paceToleranceHint')}</span>
			</div>

			<div class="field">
				<label>
					<span
						>{t('workoutEditor.zoneLabel')}
						<span class="hint">{t('workoutEditor.zoneHint')}</span></span
					>
					<input type="text" bind:value={zone} {@attach charLimit(PACE_ZONE_MAX, () => zone)} aria-describedby="wo-zone-hint" />
				</label>
				<span class="hint" id="wo-zone-hint">{t('workoutEditor.zoneMeaningHint')}</span>
			</div>

			<fieldset data-testid="workout-rpe-target">
				<legend>{t('workoutEditor.rpeTarget')}</legend>
				<div class="pace-row">
					<input
						type="number"
						inputmode="numeric"
						min={RPE_BOUNDS.min}
						max={RPE_BOUNDS.max}
						step="1"
						bind:value={rpeMin}
						placeholder={t('workoutEditor.rangeFrom')}
						aria-label={t('workoutEditor.rpeTargetFrom')}
						aria-describedby="wo-rpe-hint"
					/>
					<span class="arrow">–</span>
					<input
						type="number"
						inputmode="numeric"
						min={RPE_BOUNDS.min}
						max={RPE_BOUNDS.max}
						step="1"
						bind:value={rpeMax}
						placeholder={t('workoutEditor.rangeTo')}
						aria-label={t('workoutEditor.rpeTargetTo')}
						aria-describedby="wo-rpe-hint"
					/>
				</div>
				<p class="hint" id="wo-rpe-hint">{t('workoutEditor.rpeTargetHint')}</p>
			</fieldset>

			{#if hrPrescription}
				<fieldset data-testid="workout-hr-target">
					<legend>{t('workoutEditor.hrTarget')}</legend>
					<div class="pace-row">
						<input
							type="number"
							inputmode="numeric"
							min={TARGET_HR_BOUNDS.min}
							max={TARGET_HR_BOUNDS.max}
							step="1"
							bind:value={hrMin}
							placeholder={t('workoutEditor.rangeFrom')}
							aria-label={t('workoutEditor.hrTargetFrom')}
							aria-describedby="wo-hr-hint"
						/>
						<span class="arrow">–</span>
						<input
							type="number"
							inputmode="numeric"
							min={TARGET_HR_BOUNDS.min}
							max={TARGET_HR_BOUNDS.max}
							step="1"
							bind:value={hrMax}
							placeholder={t('workoutEditor.rangeTo')}
							aria-label={t('workoutEditor.hrTargetTo')}
							aria-describedby="wo-hr-hint"
						/>
					</div>
					<p class="hint" id="wo-hr-hint">{t('workoutEditor.hrTargetHint')}</p>
				</fieldset>
			{/if}
		{/if}

		<div class="live-region" role="status">
			{#if clearsSteps}
				<p class="hint" data-testid="workout-clears-steps">{t('workoutEditor.clearsSteps')}</p>
			{:else if cutsSteps}
				<p class="hint" data-testid="workout-cuts-steps">{t('workoutEditor.cutsSteps')}</p>
			{/if}
		</div>

		{#if showStructure}
			<fieldset class="structure">
				<legend>{t('workoutEditor.structure')}</legend>
				<p class="hint" id="wo-structure-hint">{t('workoutEditor.structureHint')}</p>

				<p class="hint" id="wo-measure-hint">{t('workoutEditor.measureHint')}</p>

				{@render stepSize(form.warmup, t('workoutEditor.warmup'), 'warmup', '0.1', 'measure-warmup')}

				<div
					class="mode-toggle"
					role="radiogroup"
					aria-label={t('workoutEditor.bodyOfWorkout')}
					aria-describedby="wo-mode-hint"
				>
					<label class="mode-opt">
						<input
							type="radio"
							name="structure-mode"
							value="repeats"
							checked={form.mode === 'repeats'}
							onchange={() => (form.mode = 'repeats')}
							aria-describedby="wo-mode-hint"
						/>
						<span>{t('workoutEditor.repeats')}</span>
					</label>
					<label class="mode-opt">
						<input
							type="radio"
							name="structure-mode"
							value="steady"
							checked={form.mode === 'steady'}
							onchange={() => (form.mode = 'steady')}
							aria-describedby="wo-mode-hint"
						/>
						<span>{t('workoutEditor.steady')}</span>
					</label>
				</div>
				<p class="hint" id="wo-mode-hint">{t('workoutEditor.modeHint')}</p>

				{#if form.mode === 'repeats'}
					<fieldset class="repeats">
						<legend>{t('workoutEditor.repeats')}</legend>
						<label>
							<span>{t('workoutEditor.count')}</span>
							<input
								type="number"
								min="1"
								max="40"
								step="1"
								bind:value={form.count}
								aria-describedby="wo-repeats-hint"
							/>
						</label>
						{@render stepSize(form.rep, t('workoutEditor.repSize'), 'rep', '0.1', 'measure-rep')}
						<fieldset>
							<legend>{t('workoutEditor.repPace')} <span class="hint">{t('workoutEditor.perUnit', { unit })}</span></legend>
							<div class="pace-row">
								<input
									type="number"
									min="0"
									max="59"
									bind:value={form.repPace.minutes}
									placeholder={t('workoutEditor.min')}
									aria-label={t('workoutEditor.repPaceMinutes')}
									aria-describedby="wo-repeats-hint"
								/>
								<span>:</span>
								<input
									type="number"
									min="0"
									max="59"
									bind:value={form.repPace.seconds}
									placeholder={t('workoutEditor.sec')}
									aria-label={t('workoutEditor.repPaceSeconds')}
									aria-describedby="wo-repeats-hint"
								/>
							</div>
						</fieldset>
						<p class="hint" id="wo-repeats-hint">{t('workoutEditor.repeatsHint')}</p>
						{@render stepSize(form.recovery, t('workoutEditor.recovery'), 'recovery', '0.05', 'measure-recovery')}
						<label>
							<span>{t('workoutEditor.recoveryPace')}</span>
							<select bind:value={form.recoveryPace} aria-describedby="wo-recovery-hint">
								<option value="jog">{t('workoutEditor.jog')}</option>
								<option value="easy">{t('workoutEditor.easy')}</option>
								<option value="walk">{t('workoutDetail.effortWalk')}</option>
							</select>
						</label>
						<p class="hint" id="wo-recovery-hint">{t('workoutEditor.recoveryHint')}</p>
					</fieldset>
				{:else}
					<fieldset class="steady">
						<legend>{t('workoutEditor.steady')}</legend>
						{@render stepSize(form.steady, t('workoutEditor.steadySize'), 'steady-size', '0.1', 'measure-steady')}
						<fieldset>
							<legend>{t('workoutEditor.pace')} <span class="hint">{t('workoutEditor.perUnit', { unit })}</span></legend>
							<div class="pace-row">
								<input
									type="number"
									min="0"
									max="59"
									bind:value={form.steadyPace.minutes}
									placeholder={t('workoutEditor.min')}
									aria-label={t('workoutEditor.steadyPaceMinutes')}
									aria-describedby="wo-steady-hint"
								/>
								<span>:</span>
								<input
									type="number"
									min="0"
									max="59"
									bind:value={form.steadyPace.seconds}
									placeholder={t('workoutEditor.sec')}
									aria-label={t('workoutEditor.steadyPaceSeconds')}
									aria-describedby="wo-steady-hint"
								/>
							</div>
						</fieldset>
						<p class="hint" id="wo-steady-hint">{t('workoutEditor.steadyHint')}</p>
					</fieldset>
				{/if}

				{@render stepSize(form.cooldown, t('workoutEditor.cooldown'), 'cooldown', '0.1', 'measure-cooldown')}
			</fieldset>
		{/if}

		<label>
			<span>{t('workoutEditor.notes')}</span>
			<textarea rows="3" bind:value={notes} {@attach charLimit(WORKOUT_NOTES_MAX, () => notes)}></textarea>
		</label>

		{#if error}
			<p class="error" role="alert">{error}</p>
		{/if}

		<div class="actions">
			<button class="btn btn-secondary" onclick={close} disabled={busy}>{t('workoutEditor.cancel')}</button>
			<button
				class="btn btn-outline"
				onclick={toggleCompleted}
				disabled={hasLinkedRun}
				aria-disabled={busy}
				title={hasLinkedRun
					? t('workoutEditor.linkedRunTitle')
					: wasCompleted
						? t('workoutEditor.clearManualTitle')
						: t('workoutEditor.markDoneTitle')}
			>
				{wasCompleted ? t('workoutEditor.markNotDone') : t('workoutEditor.markAsDone')}
			</button>
			<button
				class="btn btn-outline"
				onclick={toggleSkipped}
				disabled={hasLinkedRun}
				aria-disabled={busy}
				title={hasLinkedRun
					? t('workoutEditor.skipLinkedRunTitle')
					: wasSkipped
						? t('workoutEditor.unskipTitle')
						: t('workoutEditor.skipTitle')}
			>
				{wasSkipped ? t('workoutEditor.unskip') : t('workoutEditor.skip')}
			</button>
			<button class="btn btn-primary" onclick={save} aria-disabled={busy}>
				{busy ? t('workoutEditor.saving') : t('workoutEditor.save')}
			</button>
		</div>
	</div>
</Modal>

<style>
	/* The shared .editor-form layer (app.css) supplies the field chrome,
	   label / legend text, fieldset card, focus ring, actions row and error
	   banner. The layer styles fieldsets as cards but not as flex columns,
	   so the column layout for the bare fieldsets stays here. */
	.editor-form fieldset {
		display: flex;
		flex-direction: column;
		gap: 0.3rem;
	}
	.pace-row {
		display: flex;
		align-items: center;
		gap: 0.3rem;
	}
	.pace-row input {
		width: 3.5rem;
	}
	.pace-row .arrow {
		color: var(--color-text-tertiary);
	}
	fieldset.structure {
		display: flex;
		flex-direction: column;
		gap: 0.55rem;
	}
	fieldset.repeats,
	fieldset.steady {
		display: grid;
		grid-template-columns: repeat(2, minmax(0, 1fr));
		gap: 0.55rem 0.85rem;
	}
	fieldset.repeats > fieldset,
	fieldset.steady > fieldset {
		grid-column: 1 / -1;
	}
	.timed {
		display: flex;
		flex-direction: column;
		gap: 0.3rem;
	}
	.mode-toggle {
		display: flex;
		gap: 0.55rem;
	}
	.mode-opt {
		display: inline-flex;
		flex-direction: row;
		align-items: center;
		gap: 0.3rem;
		font-weight: 500;
		font-size: 0.88rem;
	}
</style>
