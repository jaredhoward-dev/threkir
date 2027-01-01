<script lang="ts">
	import { onMount, untrack } from 'svelte';
	import { beforeNavigate, goto } from '$app/navigation';
	import type { RoutineStep } from '#lib/gym/gym_routine.ts';
	import type { GymRoutineSummary, GymWorkout } from '#lib/core/data.ts';
	import {
		createGymWorkout,
		discardGymSession,
		gymEditServer,
		removeLiveGymWorkout,
		type GymSetInput,
	} from '#lib/core/data.ts';
	import {
		computeRoutineAdherence,
		refKey,
		type PlannedSetRef,
		type ActualSetRef,
	} from '#lib/gym/gym_adherence.ts';
	import GymExecutionBand from './GymExecutionBand.svelte';
	import type { EnteredSet, StepOutcome } from '#lib/gym/gym_session_types.ts';
	import {
		draftMetadata,
		hasSessionDraft,
		restoreSessionDraft,
		resumedStartedAt,
		serialWrites,
		sessionRow,
		type WriteTurn,
	} from '#lib/gym/gym_session_draft.ts';
	import RestTimer from './RestTimer.svelte';
	import { exerciseDemoLibrary } from '#lib/exercise_demos/use_library.svelte.ts';
	import Modal from './Modal.svelte';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { toastMovedToTrash } from '#lib/settings/moved_to_trash_toast.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import type { GymWorkoutCopy } from '#lib/gym/gym_workout_merge.ts';
	import type { GymTrail, StoredGymWorkout } from '#lib/gym/gym_workout_save.ts';
	import {
		dropFirstSave,
		keepFirstSave,
		type PendingFirstSave,
	} from '#lib/gym/pending_first_save.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';

	interface Props {
		routine: Pick<GymRoutineSummary, 'id' | 'title'>;
		steps: RoutineStep[];
		/// An in-flight draft row for this routine, if one exists — the runner
		/// replays its snapshot instead of starting fresh, and every later
		/// durable save lands on that same row rather than forking a second one.
		draft?: GymWorkout | null;
		/// The session this tab was reloaded in before its first save was
		/// answered. It goes on under the same id, as one that may be stored.
		pending?: PendingFirstSave | null;
		onfinish: (workoutId: string) => void;
		oncancel: () => void;
	}

	let { routine, steps, draft = null, pending = null, onfinish, oncancel }: Props = $props();

	const resumed = untrack(() => draft ?? pending);
	const restored = untrack(() =>
		resumed ? restoreSessionDraft(resumed.metadata, steps.length) : null,
	);
	const userId = auth.user?.id ?? null;

	const demos = exerciseDemoLibrary();

	let currentIndex = $state(restored?.currentIndex ?? 0);
	// Sparse per-step record of what the runner entered (or skipped). Indexed by
	// step position so a rewind can re-surface a prior edit.
	let outcomes = $state<(StepOutcome | undefined)[]>(
		untrack(() => restored?.outcomes ?? steps.map(() => undefined)),
	);
	let resting = $state(false);
	let restSeconds = $state(0);
	let leavePrompt = $state(false);
	let saving = $state(false);
	let saveFailed = $state(false);
	let leaveSaveFailed = $state(false);
	let leaveSaving = $state(false);
	type SessionFields = {
		duration_s: number;
		metadata: NonNullable<Parameters<typeof createGymWorkout>[0]['metadata']>;
		sets: GymSetInput[];
	};
	const row = sessionRow<SessionFields>(
		resumed?.id ?? null,
		{
			create: async (id, fields) => {
				// One sent before may be stored, and what was logged since is then laid
				// over it. With no signal this read fails, so no other is sent.
				if (trail.created.length > 0) {
					keepForReload();
					if (await onAccount(id)) return;
					if (takenUp) {
						if (!(await wanted(takenUp, fields))) return;
						const { resendFirstSave } = await import('#lib/gym/gym_workout_save.ts');
						return resendFirstSave(trail, (made) => sendCreate(id, made, made.saveId), keepForReload);
					}
				}
				const at = new Date().toISOString();
				const made = { ...asCopy(fields), at };
				if (trail.created.length === 0) lastWritten = made;
				const { sendGymCreate } = await import('#lib/gym/gym_workout_save.ts');
				try {
					await sendGymCreate(
						trail,
						made,
						(saveId) => sendCreate(id, made, saveId),
						keepForReload,
					);
				} catch (e) {
					// No row came back: an earlier save landed and was deleted
					// elsewhere. The update that follows brings it back.
					if ((e as { code?: unknown }).code !== 'PGRST116') throw e;
				}
			},
			update: writeOver,
		},
		untrack(() => !draft && !!pending),
	);

	const sendCreate = (id: string, { row: made, sets, at }: GymWorkoutCopy & { at: string }, saveId: string | null = null) =>
		createGymWorkout({
			id,
			save_id: saveId,
			title: made.title,
			started_at: startedAt,
			last_modified_at: at,
			duration_s: made.duration_s,
			metadata: made.metadata,
			sets: [...sets],
		});

	// Until its first save is answered, nothing but this tab knows the session.
	function keepForReload() {
		if (!userId || abandoned || auth.user?.id !== userId) return;
		keepFirstSave(userId, routine.id, {
			id: row.id,
			title: routine.title,
			duration_s: durationS(),
			metadata: draftMetadata(routine.id, steps, outcomes, currentIndex, new Date().toISOString()),
			created: trail.created,
		});
	}

	/// One taken up after a reload may have been deleted meanwhile, which is said
	/// before anything is written.
	async function onAccount(id: string): Promise<boolean> {
		const there = (await gymEditServer.save(id, null, {}, null)).status !== 'gone';
		if (takenUp) missing = !there;
		return there;
	}

	/// Whether a session the account does not have is to be stored: a set was
	/// logged here since, it was finished, or the runner chose to keep it.
	async function wanted(up: GymWorkoutCopy, fields: SessionFields): Promise<boolean> {
		const { sessionStillWanted } = await import('#lib/gym/gym_workout_save.ts');
		return !abandoned && (leaveSaving || sessionStillWanted(up, asCopy(fields)));
	}

	function forgetFirstSave() {
		if (userId) dropFirstSave(userId, routine.id);
	}

	async function saveRow(fields: SessionFields) {
		await row.save(fields);
		if (!takenUp) forgetFirstSave();
	}

	function asCopy(
		fields: (Omit<SessionFields, 'metadata' | 'duration_s'> & Pick<GymWorkout, 'metadata' | 'duration_s'>) | null,
	): GymWorkoutCopy {
		return {
			row: {
				title: draft ? draft.title : routine.title,
				notes: draft?.notes ?? null,
				is_public: draft?.is_public ?? false,
				duration_s: fields?.duration_s ?? null,
				metadata: fields?.metadata ?? {},
			},
			sets: fields?.sets ?? [],
		};
	}

	async function writeOver(id: string, fields: SessionFields) {
		const { saveGymEdit, sessionStillWanted } = await import('#lib/gym/gym_workout_save.ts');
		const local = asCopy(fields);
		if (takenUp) keepForReload();
		const from = lastWritten;
		const saved = await saveGymEdit(gymEditServer, id, {
			from,
			local,
			seen,
			trail,
			startedAt: draft?.started_at ?? startedAt,
			bringBack: () => (bringingBack = !abandoned && (leaveSaving || sessionStillWanted(takenUp ?? from, local))),
		});
		missing = !saved;
		if (!saved) return;
		broughtBack ||= bringingBack;
		seen = saved.stored;
		takenUp = null;
		lastWritten = local;
		if (saved.keptBoth) showToast(t('gym.keptBoth'));
		if (hasSessionDraft(fields.metadata) && !hasSessionDraft(saved.stored.row.metadata)) {
			finishedElsewhere = !finishedWrite;
		}
	}

	let leaveTarget: string | null = null;
	let abandoned = false;
	let departing = false;
	// The autosave, the discard and the finish all write one row. Each waits
	// for the one before, so none acts on a row an earlier write is still
	// creating (decisions § 3245).
	const inTurn = serialWrites();
	let finishedWrite: SessionFields | null = null;
	/// Discarded with no copy in Recently deleted to keep.
	let discardedForGood = false;
	let discardedToTrash = false;

	// Resuming continues from the last durable save rather than billing the time
	// the tab was gone, matching resumeSession's elapsed semantics on the run side.
	let startedAt = untrack(() =>
		resumed ? resumedStartedAt(resumed.duration_s, Date.now()) : new Date().toISOString(),
	);

	// Another device can have added to the row since this session last wrote
	// it: only what changed here is laid over it (decisions § 3420).
	let lastWritten: GymWorkoutCopy = untrack(
		() => pending?.created[0] ?? asCopy(draft ? { ...draft, sets: buildSets() } : null),
	);
	/// What a reload took up, until a save of it is stored. Only a set logged
	/// after it makes a session deleted elsewhere wanted again, not one the
	/// first saves lacked.
	let takenUp: GymWorkoutCopy | null = untrack(() =>
		pending ? asCopy({ ...pending, sets: buildSets() }) : null,
	);
	let seen: StoredGymWorkout | null = null;
	const trail: GymTrail = { out: null, created: untrack(() => [...(pending?.created ?? [])]) };
	let finishedElsewhere = $state(false);
	/// The account did not have this session when it was looked for.
	let missing = $state(false);
	/// It was deleted elsewhere and a save from here stored it again.
	let broughtBack = $state(false);
	/// Outlives a save that fails after the session is back but before its answer.
	let bringingBack = false;

	const currentStep = $derived(steps[currentIndex] as RoutineStep | undefined);
	const finished = $derived(currentIndex >= steps.length);

	function enteredFor(i: number): EnteredSet {
		const o = outcomes[i];
		if (o && o.kind === 'logged') return o.entered;
		return { reps: null, weightKg: null, rpe: null, durationS: null, distanceM: null };
	}

	function enteredSomething(e: EnteredSet): boolean {
		return e.reps != null || e.weightKg != null || e.durationS != null || e.distanceM != null;
	}

	// Count every set the runner actually logged a value for, including a
	// distance-only set (which carries no gym_sets column, so buildSets — the
	// gym_sets writer — legitimately drops it, but it is still a completed set).
	const loggedCount = $derived(
		outcomes.filter((o) => o?.kind === 'logged' && enteredSomething(o.entered)).length,
	);

	function advance() {
		const step = steps[currentIndex];
		if (step && step.restS != null && step.restS > 0 && currentIndex + 1 < steps.length) {
			restSeconds = step.restS;
			resting = true;
			return;
		}
		currentIndex += 1;
	}

	function onComplete(e: EnteredSet) {
		outcomes[currentIndex] = { kind: 'logged', entered: e };
		advance();
	}

	function onSkip() {
		outcomes[currentIndex] = { kind: 'skipped' };
		// A skipped set isn't performed, so its trailing rest doesn't apply —
		// go straight to the next step rather than through advance()'s rest timer.
		currentIndex += 1;
	}

	function onRewind() {
		if (currentIndex > 0) currentIndex -= 1;
	}

	function onRestDone() {
		resting = false;
		currentIndex += 1;
	}

	function onRestSkip() {
		resting = false;
		currentIndex += 1;
	}

	// Build the logged sets + the metadata trio, then persist. Adherence is by
	// (exerciseKey, setIndex) — never name spelling. Weights stay canonical kg.
	function buildSets(): GymSetInput[] {
		const out: GymSetInput[] = [];
		steps.forEach((step, i) => {
			const o = outcomes[i];
			if (!o || o.kind !== 'logged') return;
			const e = o.entered;
			if (e.reps == null && e.weightKg == null && e.durationS == null) return;
			// distance has no gym_sets column — a distance-only set is graded via
			// the metadata step-results below, not persisted as a flat set row.
			out.push({
				exercise_name: step.exerciseName,
				reps: e.reps,
				weight_kg: e.weightKg,
				rpe: e.rpe,
				duration_s: e.durationS,
			});
		});
		return out;
	}

	function buildMetadata() {
		const planned: PlannedSetRef[] = steps.map((step, i) => ({
			exerciseKey: step.exerciseKey,
			stepIndex: i,
			setIndex: step.setIndex,
			setType: step.setType,
			targetRepsMin: step.targetRepsMin,
			targetRepsMax: step.targetRepsMax,
			targetWeightKg: step.targetWeightKg,
			targetDurationS: step.targetDurationS,
			targetDistanceM: step.targetDistanceM,
		}));
		const actual: ActualSetRef[] = [];
		steps.forEach((step, i) => {
			const o = outcomes[i];
			if (!o || o.kind !== 'logged') return;
			const e = o.entered;
			actual.push({
				exerciseKey: step.exerciseKey,
				stepIndex: i,
				setIndex: step.setIndex,
				reps: e.reps,
				weightKg: e.weightKg,
				durationS: e.durationS,
				distanceM: e.distanceM,
			});
		});
		const adherence = computeRoutineAdherence(planned, actual);
		const actualByKey = new Map(actual.map((a) => [refKey(a.exerciseKey, a.stepIndex), a]));
		const plannedByKey = new Map(planned.map((p) => [refKey(p.exerciseKey, p.stepIndex), p]));
		const stepResults = adherence.sets.map((s) => {
			const key = refKey(s.exerciseKey, s.stepIndex);
			const p = plannedByKey.get(key);
			const a = actualByKey.get(key);
			return {
				exercise_key: s.exerciseKey,
				step_index: s.stepIndex,
				set_index: s.setIndex,
				status: s.status,
				reps_delta: s.repsDelta,
				weight_delta_kg: s.weightDeltaKg,
				target_reps_min: p?.targetRepsMin ?? null,
				target_reps_max: p?.targetRepsMax ?? null,
				target_weight_kg: p?.targetWeightKg ?? null,
				target_duration_s: p?.targetDurationS ?? null,
				target_distance_m: p?.targetDistanceM ?? null,
				actual_reps: a?.reps ?? null,
				actual_weight_kg: a?.weightKg ?? null,
				actual_duration_s: a?.durationS ?? null,
				actual_distance_m: a?.distanceM ?? null,
			};
		});
		return {
			routine_id: routine.id,
			gym_step_results: stepResults,
			gym_adherence: adherence.verdict,
		};
	}

	function durationS(): number {
		return Math.max(1, Math.round((Date.now() - new Date(startedAt).getTime()) / 1000));
	}

	// Persist the session so far onto one draft row. Best-effort (L4) for the
	// periodic tick: a failed write leaves the in-memory state intact for the
	// next one and never interrupts the runner. The snapshot rides the row's
	// metadata rather than a second store, so a force-kill is as resumable as
	// a graceful leave.
	//
	// Returns whether the write landed, because the L4 swallow is only correct
	// for the autosave. When the runner has explicitly ASKED to keep the draft
	// and walk away, a swallowed failure loses the whole session silently — so
	// that caller checks the result.
	function durableSave(): Promise<boolean> {
		if (abandoned || saving) return Promise.resolve(true);
		return inTurn(writeDraft);
	}

	async function writeDraft(turn: WriteTurn): Promise<boolean> {
		if (abandoned || saving) return true;
		const sets = buildSets();
		if (sets.length === 0 && !row.sent()) return true;
		const metadata = draftMetadata(routine.id, steps, outcomes, currentIndex, new Date().toISOString());
		const fields = { duration_s: durationS(), metadata, sets };
		const creating = !row.sent();
		let created = false;
		try {
			try {
				// Taken up after a reload, and not on the account: nothing is written
				// until it is wanted, and this tab keeps it.
				if (takenUp && !(await wanted(takenUp, fields)) && !(await onAccount(row.id))) {
					keepForReload();
					return true;
				}
				await saveRow(fields);
				created = creating;
			} finally {
				if (turn.overtaken()) void settleLateSave(created);
			}
			return true;
		} catch (e) {
			console.error('gym session durable save failed', e);
			return false;
		}
	}

	// A draft save that was passed while stalled can reach the server after
	// the Finish or the Discard that went ahead of it. The Finish is written
	// once more behind it; a session that was discarded goes again. One the
	// runner can restore keeps that copy, and only a row this save created is
	// taken out: a late update may have reached the session they restored.
	function settleLateSave(created: boolean): Promise<void> {
		return inTurn(async () => {
			try {
				if (finishedWrite) await saveRow(finishedWrite);
				else if (discardedForGood) await discardGymSession(row.id, 'for_good');
				else if (discardedToTrash && created) await removeLiveGymWorkout(row.id);
			} catch (e) {
				console.error('gym session late save could not be put right', e);
			}
		});
	}

	onMount(() => {
		if (takenUp) void durableSave();
		const timer = setInterval(() => void durableSave(), 10_000);
		return () => clearInterval(timer);
	});

	// The session's leave outcome is ternary and non-destructive, so it takes
	// its own three-way prompt rather than the binary UnsavedChangesGuard —
	// the same split decisions.md § 483 made on mobile against DiscardGuard.
	beforeNavigate((nav) => {
		if (abandoned || departing || saving || leaveTarget !== null) return;
		if (buildSets().length === 0 && !row.sent()) return;
		nav.cancel();
		// A 'leave' navigation is the browser's own beforeunload; the tab may go
		// anyway, so persist first and let the native prompt carry the choice.
		if (nav.type === 'leave') {
			void durableSave();
			return;
		}
		leaveTarget = nav.to?.url.href ?? null;
		leavePrompt = true;
	});

	function dismissLeave() {
		leavePrompt = false;
		leaveTarget = null;
		leaveSaveFailed = false;
	}

	async function departTo(href: string | null): Promise<void> {
		leavePrompt = false;
		const target = href;
		leaveTarget = null;
		// The departure is itself a navigation, so the guard has to stand down
		// or it would re-prompt against the choice just made.
		departing = true;
		if (target) await goto(target);
		else oncancel();
	}

	async function leaveKeepingDraft() {
		if (leaveSaving) return;
		const target = leaveTarget;
		leaveSaveFailed = false;
		leaveSaving = true;
		const ok = await durableSave();
		leaveSaving = false;
		// Departing on a failed write is how a whole session disappears: the
		// runner asked to KEEP the draft, so staying put with the sets still in
		// memory is the only answer that doesn't throw their work away. They can
		// retry, keep going, or discard on purpose.
		if (!ok) {
			leaveSaveFailed = true;
			return;
		}
		await departTo(target);
	}

	async function discardSession() {
		if (leaveSaving || abandoned) return;
		const target = leaveTarget;
		abandoned = true;
		forgetFirstSave();
		await inTurn(async () => {
			if (!row.sent()) return;
			try {
				const held = await gymEditServer.save(row.id, null, {}, null);
				if (held.status !== 'gone' && !hasSessionDraft(held.copy.row.metadata)) {
					showToast(t('gym.session.finishedElsewhere'));
					return;
				}
				if ((await discardGymSession(row.id)) === 'trashed') {
					discardedToTrash = true;
					toastMovedToTrash('gym_workout', routine.title);
				} else discardedForGood = true;
			} catch (e) {
				console.error('gym session draft discard failed', e);
				// A first save that was never answered may have stored the session,
				// so this is said even though there may be nothing to delete.
				showToast(t('gym.deleteFailed'), 'error');
				if (!row.stored()) discardedForGood = true;
			}
		});
		await departTo(target);
	}

	async function finish() {
		if (saving || abandoned) return;
		saving = true;
		saveFailed = false;
		try {
			// Finish replaces the whole bag with the execution trio, which is what
			// clears the draft marker — the row stops being resumable because it
			// is no longer in flight.
			const fields = { duration_s: durationS(), metadata: buildMetadata(), sets: buildSets() };
			await inTurn(() => saveRow(fields));
			finishedWrite = fields;
			abandoned = true;
			onfinish(row.id);
		} catch (e) {
			console.error('save guided session failed', e);
			saveFailed = true;
		} finally {
			saving = false;
		}
	}
</script>

<div class="runner" data-testid="gym-session-runner">
	<div class="live-region" role="status">
		{#if finishedElsewhere}
			<p class="leave-message" data-testid="gym-finished-elsewhere">
				{t('gym.session.finishedElsewhere')}
			</p>
		{:else if missing}
			<p class="leave-message" data-testid="gym-session-missing">
				{t('gym.session.missing')}
			</p>
		{:else if broughtBack}
			<p class="leave-message" data-testid="gym-session-brought-back">
				{t('gym.broughtBack')}
			</p>
		{/if}
	</div>
	{#if resting}
		<RestTimer seconds={restSeconds} ondone={onRestDone} onskip={onRestSkip} />
	{:else if !finished && currentStep}
		<GymExecutionBand
			step={currentStep}
			index={currentIndex}
			total={steps.length}
			entered={enteredFor(currentIndex)}
			{onComplete}
			{onSkip}
			{onRewind}
			onAbandon={() => (leavePrompt = true)}
			demoLibrary={demos.current}
		/>
	{:else}
		<div class="finish" data-testid="gym-session-finish">
			<span class="material-symbols finish-icon" aria-hidden="true">flag</span>
			<p class="finish-text">{t('gym.session.setProgress', { done: loggedCount, total: steps.length })}</p>
			{#if saveFailed}
				<p class="save-failed" role="alert" data-testid="gym-session-save-failed">
					{t('gym.session.saveFailed')}
				</p>
			{/if}
			<div class="finish-actions">
				<button
					type="button"
					class="btn btn-secondary"
					onclick={() => (leavePrompt = true)}
					disabled={saving}
				>
					{t('gym.session.abandon')}
				</button>
				<button
					type="button"
					class="btn btn-primary"
					onclick={finish}
					aria-disabled={saving}
					data-testid="gym-session-finish-save"
				>
					{t('gym.session.finish')}
				</button>
			</div>
		</div>
	{/if}
</div>

<Modal
	open={leavePrompt}
	narrow
	data-testid="gym-leave-dialog"
	title={t('gym.session.leaveTitle')}
	onclose={dismissLeave}
	bodyClass="leave-body"
>
	<p class="leave-message">{t(finishedElsewhere ? 'gym.session.finishedElsewhereLeaveBody' : 'gym.session.leaveBody')}</p>
	{#if leaveSaveFailed}
		<p class="leave-save-failed" role="alert" data-testid="gym-leave-save-failed">
			{t('gym.session.leaveSaveFailed')}
		</p>
	{/if}
	<div class="leave-actions">
		<button type="button" class="btn btn-primary" onclick={dismissLeave} disabled={leaveSaving}>
			{t('gym.session.leaveKeepGoing')}
		</button>
		<button
			type="button"
			class="btn btn-secondary"
			onclick={leaveKeepingDraft}
			aria-disabled={leaveSaving}
			data-testid="gym-leave-keep-draft"
		>
			{leaveSaveFailed
				? t('gym.session.leaveRetry')
				: t(finishedElsewhere ? 'gym.session.leaveFinished' : 'gym.session.leaveKeepDraft')}
		</button>
		{#if !finishedElsewhere}
			<button
				type="button"
				class="btn btn-danger"
				onclick={discardSession}
				aria-disabled={leaveSaving}
				data-testid="gym-leave-discard"
			>
				{t('gym.session.discardConfirm')}
			</button>
		{/if}
	</div>
</Modal>

<style>
	.runner {
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	.finish {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-xl) var(--space-lg);
		text-align: center;
	}
	.finish-icon {
		font-size: 2.5rem;
		color: var(--color-primary);
	}
	.finish-text {
		margin: 0;
		font-size: 1.1rem;
		font-weight: 600;
		font-variant-numeric: tabular-nums;
	}
	.save-failed,
	.leave-save-failed {
		margin: 0;
		color: var(--color-danger-text);
		font-size: 0.9rem;
	}
	.finish-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.leave-message {
		margin: 0 0 var(--space-md);
		font-size: 0.88rem;
		color: var(--color-text-secondary);
		line-height: 1.5;
	}
	.leave-actions {
		display: flex;
		flex-wrap: wrap;
		justify-content: flex-end;
		gap: var(--space-sm);
	}
</style>
