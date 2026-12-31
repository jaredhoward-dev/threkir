<script lang="ts">
	import { siteOrigin } from '#lib/core/site_url.ts';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import ExerciseDemoLink from '#lib/components/ExerciseDemoLink.svelte';
	import { exerciseDemoLibrary } from '#lib/exercise_demos/use_library.svelte.ts';
	import { onMount, tick } from 'svelte';
	import { page } from '$app/state';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		fetchSessionPlan,
		deleteSessionPlan,
		setSessionPlanPublic,
		publishSessionAsTemplate,
		createGymWorkout,
		fetchHealthDataConsented,
		fetchLastSessionCheckin,
		type SessionPlanWithItems
	} from '#lib/core/data.ts';
	import type { ClubWithMeta } from '#lib/types.ts';
	import {
		computeSessionAdherence,
		expandSessionSteps,
		type SessionPlanInput,
		type SessionStepResult,
		type SessionAdherence
	} from '#lib/social/session_steps.ts';
	import { workoutDraftFromSession } from '#lib/social/event_gym_template.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import type { ActionMenuItem } from '#lib/util/action_menu.ts';
	import Modal from '#lib/components/Modal.svelte';
	import OfficialBadge from '#lib/components/OfficialBadge.svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import DeleteItemDialog from '#lib/components/DeleteItemDialog.svelte';
	import MyClubsRead from '#lib/components/MyClubsRead.svelte';
	import SessionPlanEditor from '#lib/components/SessionPlanEditor.svelte';
	import SessionRunner, {
		type RunnerProgress,
		type RunnerResume
	} from '#lib/components/SessionRunner.svelte';
	import {
		hasCompletedMovement,
		measuredDurationS,
		recordCatchUp,
		SESSION_RESUME_TTL_MS,
		resolveResume,
		resumeResults,
		sessionHadEnded,
		type ResumePlan,
		type SessionResumeRecord
	} from '#lib/social/session_resume.ts';
	import { loadSessionResume, saveSessionResume } from '#lib/social/session_resume_store.ts';
	import { clearSessionResume } from '#lib/social/session_resume_key.ts';
	import { deferDestructive } from '#lib/stores/undo.svelte.ts';
	import SessionCheckinPrompt from '#lib/components/SessionCheckinPrompt.svelte';
	import {
		sessionCheckinLabel,
		shouldAskSessionCheckin,
		type SessionCheckin
	} from '#lib/social/session_checkin.ts';
	import { goto } from '$app/navigation';
	import { smartBack } from '#lib/util/smart_back.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { sessionAmount, sessionBlockMeta } from '#lib/social/session_step_label.ts';
	import { outlineSession } from '#lib/social/session_outline.ts';
	import { sessionRepeatLine } from '#lib/social/session_plan_items.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { PUBLIC_SITE_URL } from '$app/env/public';
	import { buildSessionShareCanonical } from '#lib/share/share_session_meta.ts';
	import { withShareRef } from '#lib/share/share_ref.ts';
	import { ownShareRef } from '#lib/share/share_attribution.ts';

	const demos = exerciseDemoLibrary();

	let plan = $state<SessionPlanWithItems | null>(null);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let showEdit = $state(false);
	let confirmDelete = $state(false);
	let confirmShare = $state(false);
	let running = $state(false);
	let checkinPrompt = $state<{ label: string; lastScore: number | null } | null>(null);
	let checkin = $state<SessionCheckin | null>(null);
	/// The end summary may show the score: consent is on record now, not only
	/// when the question was asked.
	let checkinShown = $state(false);
	let startBusy = $state(false);
	let visibilityBusy = $state(false);
	let shareBusy = $state(false);
	let myClubs = $state<ClubWithMeta[] | null>(null);
	const adminClubs = $derived(
		(myClubs ?? []).filter((c) => c.viewer_role === 'owner' || c.viewer_role === 'admin')
	);
	let publishingTo = $state('');
	let publishBusy = $state(false);
	let failedFinish = $state<{
		results: SessionStepResult[];
		verdict: SessionAdherence['verdict'];
		durationS: number | null;
		startedAtMs: number;
		endedEarly: boolean;
	} | null>(null);
	// The id this run's gym workout is logged under, chosen when it starts and
	// kept in the in-progress record, so a retried save cannot log it twice.
	let workoutId = $state<string | null>(null);
	let resumeOffer = $state<{ record: SessionResumeRecord; resolved: ResumePlan } | null>(null);
	let resumeFrom = $state<RunnerResume | null>(null);
	let savingFinish = $state(false);

	const back = smartBack();
	const planId = $derived(page.params.id ?? '');
	const isOwner = $derived(!!plan && !!auth.user && plan.author_id === auth.user.id);
	const canonicalUrl = $derived(
		buildSessionShareCanonical(siteOrigin(PUBLIC_SITE_URL), planId)
	);

	// fetchSessionPlan rethrows the Postgres error, and `loading` used to be
	// cleared only on the success path — so a failure left the page spinning
	// forever. The error is held apart from `plan === null` because the two
	// mean different things: one is "this plan does not exist", the other is
	// "we could not find out", and showing not-found for a failed fetch tells
	// the owner their session was deleted.
	async function load() {
		loading = true;
		loadError = null;
		try {
			plan = await fetchSessionPlan(planId);
		} catch (e) {
			loadError = errorCopy(e, t, 'sessions/[id]: loadError');
			return;
		} finally {
			loading = false;
		}
		offerResume();
	}

	async function publishToClub() {
		if (!plan || !publishingTo || publishBusy) return;
		publishBusy = true;
		try {
			await publishSessionAsTemplate(plan.id, publishingTo);
			showToast(t('session.publishSuccess'), 'success');
			publishingTo = '';
		} catch (e) {
			console.error('publish session template failed', e);
			showToast(t('session.publishFailed'), 'error');
		} finally {
			publishBusy = false;
		}
	}

	onMount(async () => {
		await auth.ready();
		await load();
	});

	const planInput = $derived<SessionPlanInput>({
		blocks: plan?.blocks ?? [],
		items: (plan?.items ?? []).map((it) => ({
			id: it.id,
			block_id: it.block_id,
			position: it.position,
			movement_name: it.movement_name,
			kind: it.kind,
			duration_s: it.duration_s,
			reps: it.reps,
			per_side: it.per_side,
			tempo: it.tempo,
			cue: it.cue,
			repeats: it.repeats,
			rest_s: it.rest_s,
			side_order: it.side_order
		}))
	});
	const expanded = $derived(expandSessionSteps(planInput));
	const outline = $derived(outlineSession(planInput));

	/// What the owner does to the plan, rather than with it.
	const planActions = $derived<ActionMenuItem[]>([
		{
			id: 'edit',
			label: t('session.edit'),
			description: t('session.menu.edit'),
			icon: 'edit',
			onSelect: () => (showEdit = true),
			testid: 'session-edit'
		},
		{
			id: 'share',
			label: t('session.copyShareLink'),
			description: t('session.menu.share'),
			icon: 'share',
			onSelect: startShare,
			testid: 'session-copy-share-link'
		},
		{
			id: 'visibility',
			label: plan?.is_public ? t('session.makePrivate') : t('session.makePublic'),
			description: plan?.is_public ? t('session.menu.makePrivate') : t('session.menu.makePublic'),
			icon: plan?.is_public ? 'lock' : 'public',
			onSelect: () => void toggleVisibility(),
			testid: 'session-toggle-public'
		},
		{
			id: 'delete',
			label: t('session.delete'),
			description: t('session.menu.delete'),
			icon: 'delete',
			destructive: true,
			onSelect: () => (confirmDelete = true),
			testid: 'session-delete'
		}
	]);

	function onUpdated() {
		showEdit = false;
		load();
	}

	// The plan was deleted while its editor was open, and what was typed became
	// a new plan: this page has nothing left to show.
	async function onSavedAsNew(id: string) {
		showEdit = false;
		await goto(`/sessions/${id}`, { replaceState: true });
	}

	// The in-progress record (issue #1655): one per user, rewritten by the
	// runner after every transition and every few seconds, offered back here
	// when the plan is opened again.
	function offerResume() {
		const uid = auth.user?.id;
		if (!plan || !uid || running) return;
		const record = loadSessionResume(uid);
		if (!record || record.planId !== plan.id) return;
		const resolved = resolveResume(record, expanded.steps, plan.updated_at, Date.now());
		if (resolved.mode === 'partial_only' && !hasCompletedMovement(record.results)) {
			// It can't be resumed and nothing in it was done: there is no
			// choice to offer.
			forgetRun();
			return;
		}
		resumeOffer = { record, resolved };
	}

	function onRunnerProgress(progress: RunnerProgress): boolean {
		const uid = auth.user?.id;
		if (!plan || !uid) return false;
		return saveSessionResume(uid, {
			v: 1,
			planId: plan.id,
			planUpdatedAt: plan.updated_at,
			planTitle: plan.title,
			stepIndex: progress.index,
			stepKey: expanded.steps[progress.index]?.key ?? '',
			phase: progress.phase,
			startedAtMs: progress.startedAtMs,
			savedAtMs: Date.now(),
			activeMs: progress.activeMs,
			results: resumeResults(expanded.steps, progress.outcomes),
			checkin,
			workoutId,
			catchUp: recordCatchUp(expanded.steps, progress.catchUp)
		});
	}

	/// Stopped for now: the record already holds the session, so closing the
	/// player and offering it back is all there is to do. A browser that will
	/// not store it keeps the player open instead of losing it.
	async function onRunnerStop(progress: RunnerProgress) {
		if (!onRunnerProgress(progress)) {
			showToast(t('session.run.stopFailed'), 'error');
			return;
		}
		running = false;
		resumeFrom = null;
		offerResume();
		await tick();
		document.querySelector<HTMLElement>('[data-testid="session-resume"]')?.focus();
	}

	function forgetRun() {
		const uid = auth.user?.id;
		if (uid) clearSessionResume(uid);
	}

	// The record is one per user: a cancelled run clears it only when it is
	// this plan's, so a cancel before the first save keeps another plan's.
	function forgetThisPlanRun() {
		const uid = auth.user?.id;
		if (uid && plan && loadSessionResume(uid)?.planId === plan.id) clearSessionResume(uid);
	}

	function startFresh() {
		if (startBusy) return;
		resumeOffer = null;
		resumeFrom = null;
		void startSession();
	}

	function resumeRun() {
		const offer = resumeOffer;
		if (!offer || offer.resolved.mode !== 'resume') return;
		resumeFrom = {
			index: offer.resolved.index,
			outcomes: offer.resolved.outcomes,
			activeMs: offer.record.activeMs,
			startedAtMs: offer.record.startedAtMs,
			catchUp: offer.resolved.catchUp
		};
		checkin = offer.record.checkin;
		workoutId = offer.record.workoutId ?? crypto.randomUUID();
		resumeOffer = null;
		running = true;
		checkinShown = false;
		if (checkin) {
			fetchHealthDataConsented().then(
				(consented) => (checkinShown = consented),
				(e) => console.warn('session check-in: consent read failed', e)
			);
		}
	}

	/// Save as partial, or, for a finished run whose save did not land (a
	/// `done` record, or a catch-up opened from its end), Finish saving with the
	/// verdict the run earned; either way under the record's workout id.
	async function savePartial() {
		const offer = resumeOffer;
		if (!offer || savingFinish) return;
		const finishing = sessionHadEnded(offer.record);
		resumeOffer = null;
		checkin = offer.record.checkin;
		workoutId = offer.record.workoutId ?? crypto.randomUUID();
		const verdict = finishing
			? computeSessionAdherence(expanded.steps, offer.record.results).verdict
			: 'partial';
		await saveSession(
			offer.record.results,
			verdict,
			measuredDurationS(offer.record.activeMs, expanded.totalS),
			offer.record.startedAtMs,
			!finishing
		);
	}

	// Throwing a half-done session away can be undone, so it is held for the
	// undo window rather than confirmed (conventions.md § Destructive actions).
	// The commit only clears the record it was asked to: a session started
	// inside the window has already replaced it.
	function discardRun() {
		const offer = resumeOffer;
		const uid = auth.user?.id;
		if (!offer || !uid) return;
		resumeOffer = null;
		deferDestructive({
			message: t('session.resume.discarded'),
			commit: async () => {
				if (loadSessionResume(uid)?.startedAtMs === offer.record.startedAtMs) {
					clearSessionResume(uid);
				}
			},
			restore: () => {
				if (!running) resumeOffer = offer;
			}
		});
	}

	/// Ended early is partial however much was done: some of the plan was
	/// never reached.
	async function onEndEarly(
		results: SessionStepResult[],
		durationS: number | null,
		startedAtMs: number
	) {
		await saveSession(results, 'partial', durationS, startedAtMs, true);
	}

	function onRunnerCancel() {
		forgetThisPlanRun();
		running = false;
		resumeFrom = null;
	}

	async function onSessionFinish(
		results: SessionStepResult[],
		adherence: SessionAdherence,
		durationS: number | null,
		startedAtMs: number
	) {
		await saveSession(results, adherence.verdict, durationS, startedAtMs, false);
	}

	/// Logs the session. The duration is the time actually spent (start to
	/// finish minus pauses, session_resume.ts), not the plan's estimate, and a
	/// set is logged per step reached: every step for a finished run, the
	/// steps with a result for a partial one.
	async function saveSession(
		results: SessionStepResult[],
		verdict: SessionAdherence['verdict'],
		durationS: number | null,
		startedAtMs: number,
		endedEarly: boolean
	): Promise<boolean> {
		// `failedFinish` only clears on success, so the retry banner stays
		// mounted for the whole in-flight retry: without this guard a second
		// click logs the same session as a second gym workout, which then
		// double-counts into history, exercise calories and training load.
		if (savingFinish) return false;
		if (!plan) {
			running = false;
			return false;
		}
		savingFinish = true;
		const draft = workoutDraftFromSession(expanded, plan.title, plan.discipline);
		const repsByItem = new Map(expanded.steps.map((s) => [s.itemId, s.reps]));
		const sets = endedEarly
			? results
					.filter((r) => r.kind !== 'rest' && r.status === 'completed')
					.map((r) => ({
						exercise_name: r.movementName,
						duration_s: r.targetDurationS,
						reps: repsByItem.get(r.itemId) ?? null
					}))
			: draft.sets;
		try {
			await createGymWorkout({
				id: workoutId ?? undefined,
				title: draft.title,
				started_at: new Date(startedAtMs).toISOString(),
				duration_s: durationS,
				sets: sets.map((s) => ({
					exercise_name: s.exercise_name,
					reps: s.reps,
					duration_s: s.duration_s
				})),
				metadata: {
					session_plan_id: plan.id,
					// snake_case wire shape — must match the Dart writer
					// (session_detail_screen._stepResultJson) + metadata.md.
					session_step_results: results.map((r) => ({
						item_id: r.itemId,
						movement_name: r.movementName,
						kind: r.kind,
						...(r.side ? { side: r.side } : {}),
						target_duration_s: r.targetDurationS,
						actual_duration_s: r.actualDurationS,
						status: r.status,
						round: r.round
					})),
					session_adherence: verdict,
					...(plan.discipline?.trim() ? { session_discipline: plan.discipline.trim() } : {}),
					...(checkin ? { session_checkin: { label: checkin.label, score: checkin.score } } : {})
				}
			});
			failedFinish = null;
			forgetRun();
			showToast(t(endedEarly ? 'session.resume.partialSaved' : 'session.run.saved'), 'success');
			return true;
		} catch (e) {
			// Keep the finished session so the user can retry — never silently
			// drop it. The in-progress record stays too, so a reload before the
			// retry still offers it.
			console.error('session run save failed', e);
			failedFinish = { results, verdict, durationS, startedAtMs, endedEarly };
			showToast(t('session.run.saveFailed'), 'error');
			return false;
		} finally {
			const fromRunner = running;
			savingFinish = false;
			running = false;
			resumeFrom = null;
			// The player gives focus back to Start as it closes, and Start would
			// begin another session.
			if (fromRunner && failedFinish) {
				await tick();
				document.querySelector<HTMLElement>('[data-testid="session-retry-save"]')?.focus();
			}
		}
	}

	/// A plan with a check-in question asks it before the runner opens, but
	/// only of a runner with health-data consent on record (decisions § 3041):
	/// the score is self-reported health data. A failed consent read starts
	/// the session without asking, the fail-closed direction.
	async function startSession() {
		if (!plan || startBusy) return;
		checkin = null;
		workoutId = crypto.randomUUID();
		const label = sessionCheckinLabel(plan);
		if (label === null) {
			running = true;
			return;
		}
		startBusy = true;
		try {
			let consented = false;
			try {
				consented = await fetchHealthDataConsented();
			} catch (e) {
				console.warn('session check-in: consent read failed', e);
			}
			if (!shouldAskSessionCheckin(plan, consented)) {
				running = true;
				return;
			}
			let lastScore: number | null = null;
			try {
				lastScore = (await fetchLastSessionCheckin(plan.id))?.score ?? null;
			} catch (e) {
				console.warn('session check-in: last score read failed', e);
			}
			checkinPrompt = { label, lastScore };
		} finally {
			startBusy = false;
		}
	}

	function onCheckinStart(score: number | null) {
		const label = checkinPrompt?.label;
		checkinPrompt = null;
		checkin = label && score !== null ? { label, score } : null;
		checkinShown = true;
		running = true;
	}

	function retrySessionSave() {
		if (!failedFinish || savingFinish) return;
		return saveSession(
			failedFinish.results,
			failedFinish.verdict,
			failedFinish.durationS,
			failedFinish.startedAtMs,
			failedFinish.endedEarly
		);
	}

	async function toggleVisibility() {
		if (!plan || visibilityBusy) return;
		const next = !plan.is_public;
		visibilityBusy = true;
		try {
			const updated_at = await setSessionPlanPublic(plan.id, next);
			plan = { ...plan, is_public: next, updated_at };
		} catch (e) {
			console.error('toggle session visibility failed', e);
			showToast(t('session.visibilityError'), 'error');
		} finally {
			visibilityBusy = false;
		}
	}

	/// "Copy share link" publishes a private plan, which the label does not
	/// say — so ask first, the same way the gym-workout and run-detail share
	/// flows do. An already-public plan has nothing to consent to.
	function startShare() {
		if (!plan || shareBusy) return;
		if (!plan.is_public) {
			confirmShare = true;
			return;
		}
		void proceedShare();
	}

	async function proceedShare() {
		if (!plan || shareBusy) return;
		shareBusy = true;
		confirmShare = false;
		// Same builder as the canonical, but based on the CURRENT origin: a
		// preview-host user must get a preview link, not a prod one.
		const base = buildSessionShareCanonical(location.origin, plan.id);
		try {
			const url = withShareRef(base, await ownShareRef(plan.author_id));
			if (!plan.is_public) {
				const updated_at = await setSessionPlanPublic(plan.id, true);
				plan = { ...plan, is_public: true, updated_at };
			}
			await navigator.clipboard.writeText(url);
			showToast(t('session.shareLinkCopied'), 'success');
		} catch (e) {
			console.error('copy session share link failed', e);
			showToast(t('session.shareLinkError'), 'error');
		} finally {
			shareBusy = false;
		}
	}
</script>

<svelte:head>
	<title>{plan?.title ?? t('session.title')}</title>
	<link rel="canonical" href={canonicalUrl} />
</svelte:head>

<div class="page">
	<a class="back" href="/sessions" onclick={back.handle}>&larr; {t('session.back')}</a>

	{#if loading}
		<p class="muted">…</p>
	{:else if loadError !== null}
		<div class="error-banner" role="alert" data-testid="session-load-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<div>
				<strong>{t('session.loadError')}</strong>
				{#if loadError}<span class="error-detail">{loadError}</span>{/if}
			</div>
			<button class="btn btn-outline" onclick={handsFocus(load, ['[data-testid="session-load-error"] button', '#main-content h1'])}>{t('session.run.retry')}</button>
		</div>
	{:else if !plan}
		<p data-testid="session-not-found">{t('session.notFound')}</p>
	{:else}
		{#if failedFinish}
			<div class="save-failed" role="alert" data-testid="session-save-failed">
				<span>{t('session.run.saveFailed')}</span>
				<button
					class="btn btn-sm"
					onclick={handsFocus(retrySessionSave)}
					aria-disabled={savingFinish}
					data-testid="session-retry-save"
				>
					{savingFinish ? t('shell.loading') : t('session.run.retry')}
				</button>
			</div>
		{/if}
		{#if resumeOffer}
			{const planName = $derived(resumeOffer.record.planTitle || t('session.untitled'))}
			<div class="resume-offer" role="region" aria-labelledby="session-resume-prompt" data-testid="session-resume-offer">
				<p id="session-resume-prompt">
					{#if resumeOffer.resolved.mode === 'finish'}
						{t('session.resume.finishPrompt', { plan: planName })}
					{:else if resumeOffer.resolved.mode === 'resume'}
						{t('session.resume.prompt', { plan: planName, step: resumeOffer.resolved.index + 1 })}
					{:else if Date.now() - resumeOffer.record.savedAtMs > SESSION_RESUME_TTL_MS}
						{t('session.resume.expiredPrompt', { plan: planName })}
					{:else}
						{t('session.resume.changedPrompt', { plan: planName })}
					{/if}
				</p>
				<div class="resume-actions">
					{#if resumeOffer.resolved.mode === 'resume'}
						<button type="button" class="btn btn-primary" onclick={resumeRun} data-testid="session-resume">
							{t('session.resume.resume')}
						</button>
					{/if}
					{#if resumeOffer.resolved.mode !== 'resume' || hasCompletedMovement(resumeOffer.record.results)}
					<button
						type="button"
						class="btn {resumeOffer.resolved.mode === 'resume' ? 'btn-secondary' : 'btn-primary'}"
						onclick={handsFocus(savePartial, ['[data-testid="session-retry-save"]', '#main-content h1'])}
						aria-disabled={savingFinish}
						data-testid={sessionHadEnded(resumeOffer.record)
							? 'session-resume-finish-saving'
							: 'session-resume-save-partial'}
					>
						{sessionHadEnded(resumeOffer.record)
							? t('session.resume.finishSaving')
							: t('session.resume.savePartial')}
					</button>
					{/if}
					<button type="button" class="btn btn-outline" onclick={discardRun} data-testid="session-resume-discard">
						{t('session.resume.discard')}
					</button>
				</div>
			</div>
		{/if}
		<PageHeader title={plan.title || t('session.untitled')}>
			{#snippet badge()}{#if plan?.is_official}<OfficialBadge size={18} />{/if}{/snippet}
			{#snippet sub()}
				<p>
					{[
						plan?.discipline,
						plan?.equipment,
						expanded.totalS > 0
							? t('session.estDuration', { minutes: Math.round(expanded.totalS / 60) })
							: null
					]
						.filter(Boolean)
						.join(' · ')}
				</p>
			{/snippet}
			{#snippet actions()}
				{#if isOwner}
					<ActionMenu
						items={planActions}
						label={t('session.menu')}
						icon="tune"
						testid="session-actions"
					/>
				{/if}
			{/snippet}
			<ul class="chips">
				<li>
					<span class="material-symbols" aria-hidden="true">timer</span>
					{plan.wait_between_steps ? t('session.optWaits') : t('session.optRunsOn')}
				</li>
				{#if sessionCheckinLabel(plan) !== null}
					<li>
						<span class="material-symbols" aria-hidden="true">favorite</span>{t('session.optCheckin')}
					</li>
				{/if}
				<li class={['visibility-chip', { 'is-public': plan.is_public }]}>
					<span class="material-symbols" aria-hidden="true">{plan.is_public ? 'public' : 'lock'}</span>
					{plan.is_public ? t('session.public') : t('session.private')}
				</li>
			</ul>
		</PageHeader>

		{#if expanded.steps.length > 0}
			<div class="start-bar">
				<button
					type="button"
					class="btn {resumeOffer ? 'btn-outline' : 'btn-primary'}"
					onclick={startFresh}
					aria-disabled={startBusy}
					data-testid="session-start"
				>
					{t('session.run.start')}
				</button>
			</div>
		{/if}

		<div class="blocks" data-testid="session-steps">
			{#each outline as block, bi (block.id ?? 'loose')}
				<section class="block" data-testid="session-block">
					<header class="block-head">
						<div>
							<h2>
								{block.name ??
									(block.id !== null
										? t('session.blockNumber', { n: bi + 1 })
										: t('session.items'))}
							</h2>
							{#if block.id !== null}
								<p class="block-meta">{sessionBlockMeta(t, block)}</p>
							{/if}
						</div>
						{#if block.seconds >= 30}
							<span class="block-meta">
								{t('session.blockMinutes', { minutes: Math.round(block.seconds / 60) })}
							</span>
						{/if}
					</header>
					<ol>
						{#each block.items as item, ii (item.id)}
							<li>
								<span class="number" aria-hidden="true">{ii + 1}</span>
								<span class="movement">
									{item.movement_name || t('session.rest')}
								</span>
								<span class="amount">
									{sessionAmount(t, {
										kind: item.kind,
										durationS: item.duration_s,
										reps: item.reps,
										perSide: item.per_side
									})}
								</span>
								{#if sessionRepeatLine(t, item)}
									<span class="detail" data-testid="session-item-repeats">
										{sessionRepeatLine(t, item)}
									</span>
								{/if}
								{#if item.cue}<span class="detail">{item.cue}</span>{/if}
								{#if item.tempo}<span class="detail">{item.tempo}</span>{/if}
								<ExerciseDemoLink library={demos.current} name={item.movement_name} />
							</li>
						{/each}
					</ol>
					{#if block.rounds > 1}
						<p class="repeat" data-testid="session-repeat">
							<span class="material-symbols" aria-hidden="true">repeat</span>
							{block.restBetweenRoundsS > 0
								? t('session.repeatBlock', {
										rounds: block.rounds,
										seconds: block.restBetweenRoundsS
									})
								: t('session.repeatBlockNoRest', { rounds: block.rounds })}
						</p>
					{/if}
				</section>
			{/each}
		</div>

		{#if isOwner && !plan.club_id && adminClubs.length > 0}
			<section class="publish-row">
				<label class="publish-label" for="session-publish-club">{t('session.publishLabel')}</label>
				<select id="session-publish-club" bind:value={publishingTo}>
					<option value="">{t('session.publishPick')}</option>
					{#each adminClubs as c (c.id)}
						<option value={c.id}>{c.name}</option>
					{/each}
				</select>
				<button
					type="button"
					class="btn btn-secondary"
					onclick={publishToClub}
					aria-disabled={publishBusy || !publishingTo}
					data-testid="session-publish"
				>
					{t('session.publish')}
				</button>
			</section>
		{/if}
		<MyClubsRead
			bind:clubs={myClubs}
			wanted={isOwner && !plan.club_id}
			message={t('myClubs.loadFailed')}
			after="#session-publish-club"
		/>
	{/if}
</div>

{#if checkinPrompt}
	<SessionCheckinPrompt
		label={checkinPrompt.label}
		lastScore={checkinPrompt.lastScore}
		onstart={onCheckinStart}
		oncancel={() => (checkinPrompt = null)}
	/>
{/if}

{#if plan && running}
	<SessionRunner
		{plan}
		steps={expanded.steps}
		{outline}
		checkinScore={checkinShown ? (checkin?.score ?? null) : null}
		{resumeFrom}
		onprogress={onRunnerProgress}
		onfinish={onSessionFinish}
		onendearly={onEndEarly}
		onstop={onRunnerStop}
		oncancel={onRunnerCancel}
	/>
{/if}

{#if plan}
	<Modal open={showEdit} title={t('session.edit')} onclose={() => (showEdit = false)}>
		<SessionPlanEditor
			existing={plan}
			onupdated={onUpdated}
			oncreated={onSavedAsNew}
			oncancel={() => (showEdit = false)}
		/>
	</Modal>
{/if}

<ConfirmDialog
	open={confirmShare}
	title={t('session.shareConfirm.title')}
	message={t('session.shareConfirm.body')}
	confirmLabel={t('session.shareConfirm.action')}
	onconfirm={proceedShare}
	oncancel={() => (confirmShare = false)}
	data-testid="session-share-confirm-dialog"
/>

<DeleteItemDialog
	bind:open={confirmDelete}
	kind="session_plan"
	name={plan?.title}
	title={t('session.delete')}
	message={t('session.deleteConfirm')}
	confirmLabel={t('session.delete')}
	failed={t('session.deleteFailed')}
	remove={(choice) => deleteSessionPlan(planId, choice)}
	ondeleted={() => goto('/sessions')}
	data-testid="session-delete-dialog"
/>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
	}
	.save-failed {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		justify-content: space-between;
		margin-bottom: var(--space-md);
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-danger);
		border-radius: var(--radius-md);
		color: var(--color-danger-text);
	}
	.back {
		display: inline-block;
		margin-bottom: var(--space-md);
		color: var(--color-text-tertiary);
		text-decoration: none;
	}
	.muted {
		color: var(--color-text-tertiary);
	}
	.chips {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
		margin: var(--space-xs) 0 0;
		padding: 0;
		list-style: none;
	}
	.chips li {
		display: inline-flex;
		align-items: center;
		gap: var(--space-xs);
		padding: var(--space-2xs) var(--space-sm);
		border: 1px solid var(--color-border);
		border-radius: 999px;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	.chips .material-symbols {
		font-size: 1.05rem;
	}
	.blocks {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
		max-width: 48rem;
	}
	.block {
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-surface);
		overflow: hidden;
	}
	.block-head {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-md);
		padding: var(--space-sm) var(--space-md);
		background: var(--color-bg-tertiary);
	}
	.block-head h2 {
		margin: 0;
		font-size: 1.05rem;
		font-weight: 700;
		overflow-wrap: anywhere;
	}
	.block-meta {
		margin: 0;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	span.block-meta {
		white-space: nowrap;
	}
	.block ol {
		margin: 0;
		padding: 0;
		list-style: none;
	}
	.block li {
		display: grid;
		grid-template-columns: minmax(1.4rem, auto) minmax(0, 1fr) auto;
		align-content: center;
		align-items: baseline;
		column-gap: var(--space-sm);
		min-height: 3.25rem;
		padding: var(--space-sm) var(--space-md);
		border-top: 1px solid var(--color-bg-tertiary);
	}
	.number {
		color: var(--color-text-tertiary);
		font-size: 0.875rem;
		font-variant-numeric: tabular-nums;
	}
	.movement {
		overflow-wrap: anywhere;
	}
	li :global(.demo-link) {
		grid-column: 2 / -1;
		justify-self: start;
	}
	.detail {
		grid-column: 2 / -1;
		overflow-wrap: anywhere;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	.amount {
		color: var(--color-text-secondary);
		font-size: 0.95rem;
		text-align: end;
	}
	.repeat {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		margin: 0;
		padding: var(--space-sm) var(--space-md);
		border-top: 1px dashed var(--color-border);
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	.repeat .material-symbols {
		font-size: 1.2rem;
	}
	.start-bar {
		margin-bottom: var(--space-lg);
	}
	.start-bar .btn {
		min-height: var(--tap-target-min);
	}
	/* On a phone Start stays at the bottom, in reach however long the plan. */
	@media (max-width: 40rem) {
		.start-bar {
			position: fixed;
			inset: auto 0 0 var(--sidebar-collapsed-width);
			z-index: 5;
			margin: 0;
			padding: var(--space-sm) var(--space-md) calc(var(--space-sm) + var(--safe-area-bottom));
			border-top: 1px solid var(--color-border);
			background: var(--color-bg);
		}
		.start-bar .btn {
			width: 100%;
			min-height: 3.5rem;
			font-size: 1.1rem;
		}
		.page {
			padding-bottom: 6rem;
		}
	}
	.publish-row {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		flex-wrap: wrap;
		margin-top: var(--space-lg);
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
	}
	.publish-label {
		font-size: 0.9rem;
		color: var(--color-text-tertiary);
	}
	.error-banner {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-md) var(--space-lg);
		background: rgba(239, 68, 68, 0.08);
		border: 1px solid rgba(239, 68, 68, 0.3);
		border-radius: var(--radius-md);
		color: var(--color-text);
	}
	.error-banner > div {
		flex: 1;
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
	}
	.error-detail {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.resume-offer {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		padding: var(--space-md);
		margin-bottom: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
	}
	.resume-offer p {
		margin: 0;
		font-weight: 600;
	}
	.resume-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
</style>
