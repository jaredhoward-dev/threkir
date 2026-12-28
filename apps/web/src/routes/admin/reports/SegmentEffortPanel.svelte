<script lang="ts">
	// One catalogue effort's state, reason and decision history, with the
	// exclude / hold / restore actions (issue #1455, decisions § 2630). The
	// server checks the admin, logs the decision against them, revokes what an
	// effort leaving the boards alone earned and tells the runner. While the
	// runner's appeal waits, the actions are its answer instead: restore, or
	// keep off with the reason the runner reads (decisions § 2669).
	import { charLimit } from '#lib/util/char_limit.svelte.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import { untrack } from 'svelte';
	import {
		adminDecideSegmentEffortAppeal,
		adminSetSegmentEffortState,
		fetchAdminSegmentEffort,
		fetchAdminSegmentEffortAppeal,
		fetchSegmentEffortHistory,
		type AdminSegmentEffort,
		type AdminSegmentEffortAppeal,
		type SegmentEffortStateLogEntry,
	} from '#lib/core/data.ts';
	import { formatDuration, formatRelativeTime } from '#lib/format/time.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { aroundSlot } from '#lib/i18n/slot_parts.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import type { SegmentEffortDecision } from '#lib/types.ts';
	import {
		EFFORT_REASON_MAX,
		EFFORT_STATE_LABELS,
		effortActions,
		effortNoDecisionNote,
		effortReasonValid,
		trimEffortReason,
		type EffortAction,
	} from './segment_effort.ts';

	interface Props {
		effortId: string;
	}

	let { effortId }: Props = $props();

	let effort = $state<AdminSegmentEffort | null>(null);
	let history = $state<SegmentEffortStateLogEntry[]>([]);
	let appeal = $state<AdminSegmentEffortAppeal | null>(null);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let reason = $state('');
	let busy = $state(false);
	let confirming = $state<EffortAction | null>(null);
	let confirmingAppeal = $state<'restore' | 'keep' | null>(null);

	// Each read counts itself, and only the latest one's answer is shown: the
	// time opened before can answer after the one opened now.
	let loadSeq = 0;
	// Reads still out, the dropped ones included, so a test can tell when a
	// late answer has been handled rather than sleeping on it. Counted
	// untracked: the effect that starts a read must not re-run when it ends.
	let readsOut = $state(0);

	async function load(id: string) {
		const seq = ++loadSeq;
		untrack(() => readsOut++);
		loading = true;
		loadError = null;
		try {
			const next = await fetchAdminSegmentEffort(id);
			const [nextHistory, nextAppeal] = next
				? await Promise.all([fetchSegmentEffortHistory(id), fetchAdminSegmentEffortAppeal(id)])
				: [[], null];
			if (seq !== loadSeq) return;
			effort = next;
			history = nextHistory;
			appeal = nextAppeal;
		} catch (e) {
			if (seq !== loadSeq) return;
			effort = null;
			history = [];
			appeal = null;
			loadError = errorCopy(e, t, 'admin.reports.effort.loadFailed');
		} finally {
			if (seq === loadSeq) loading = false;
			untrack(() => readsOut--);
		}
	}

	// A reason is written about one time: opening another starts it empty,
	// so a decision on the new time never goes out with the old one's words.
	$effect(() => {
		const id = effortId;
		reason = '';
		confirming = null;
		confirmingAppeal = null;
		void load(id);
	});

	async function decideAppeal(restore: boolean) {
		if (!effort || busy || !effortReasonValid(reason)) return;
		busy = true;
		try {
			await adminDecideSegmentEffortAppeal(effort.effort_id, restore, trimEffortReason(reason));
			showToast(t('admin.reports.effort.appealDecided'), 'success');
			reason = '';
			await load(effort.effort_id);
		} catch (e) {
			showToast(t('admin.reports.effort.failed', { error: errorCopy(e, t, 'admin.reports.effort.failed') }), 'error');
		} finally {
			busy = false;
		}
	}

	async function decide(state: SegmentEffortDecision) {
		if (!effort || busy || !effortReasonValid(reason)) return;
		busy = true;
		try {
			const result = await adminSetSegmentEffortState(effort.effort_id, state, trimEffortReason(reason));
			showToast(
				t(result === 'unchanged' ? 'admin.reports.effort.unchanged' : 'admin.reports.effort.saved'),
				'success',
			);
			reason = '';
			await load(effort.effort_id);
		} catch (e) {
			showToast(t('admin.reports.effort.failed', { error: errorCopy(e, t, 'admin.reports.effort.failed') }), 'error');
		} finally {
			busy = false;
		}
	}
</script>

<section class="effort-panel" data-testid="admin-effort-panel" data-reads-out={readsOut}>
	<h3>{t('admin.reports.effort.panelTitle')}</h3>
	{#if loading}
		<p class="muted">…</p>
	{:else if loadError}
		<p class="muted" role="alert" data-testid="admin-effort-error">{loadError}</p>
	{:else if !effort}
		<p class="muted" data-testid="admin-effort-missing">{t('admin.reports.effort.missing')}</p>
	{:else}
		<p>
			<strong>{effort.segment_name}</strong>&nbsp;·&nbsp;{formatDuration(effort.time_seconds)}
			<a href={`/runs/${effort.run_id}`} class="target-link">{t('admin.reports.effort.viewRun')}</a>
		</p>
		<p class="muted">
			{t('admin.reports.effort.runner', { name: effort.display_name ?? effort.user_id })}
			· {formatRelativeTime(effort.started_at)}
		</p>
		<p data-testid="admin-effort-state">
			{#if effort.state_reason}
				{@const reason = effort.state_reason}
				{@const parts = aroundSlot((slot) => t('common.labelValue', { label: slot, value: reason }))}
				{parts.before}<span class="state" data-state={effort.state}>{t(EFFORT_STATE_LABELS[effort.state])}</span>{parts.after}
			{:else}
				<span class="state" data-state={effort.state}>{t(EFFORT_STATE_LABELS[effort.state])}</span>
			{/if}
		</p>
		{@const noDecisionNote = effortNoDecisionNote(effort.state)}
		{#if noDecisionNote}
			<p class="muted" data-testid={`admin-effort-${effort.state}`}>{t(noDecisionNote)}</p>
		{:else}
			{#if appeal}
				<div class="appeal" data-testid="admin-effort-appeal">
					<strong>{t('admin.reports.effort.appealTitle')}</strong>
					<span class="muted">· {formatRelativeTime(appeal.created_at)}</span>
					<p class="notes">{appeal.notes ?? t('admin.reports.effort.appealNoNote')}</p>
				</div>
			{/if}
			<label class="reason">
				<span>{t('admin.reports.effort.reasonLabel')}</span>
				<textarea
					bind:value={reason}
					rows="2"
					{@attach charLimit(EFFORT_REASON_MAX, () => reason)}
					placeholder={t('admin.reports.effort.reasonPlaceholder')}
					data-testid="admin-effort-reason"
				></textarea>
			</label>
			<p class="muted">{t('admin.reports.effort.reasonHint')}</p>
			{#if appeal}
				<div class="actions">
					<button
						type="button"
						class="btn btn-secondary"
						disabled={busy || !effortReasonValid(reason)}
						data-testid="admin-effort-appeal-restore"
						onclick={() => (confirmingAppeal = 'restore')}
					>{t('admin.reports.effort.appealRestore')}</button>
					{#if effort.state !== 'ok'}
						<button
							type="button"
							class="btn btn-danger"
							disabled={busy || !effortReasonValid(reason)}
							data-testid="admin-effort-appeal-keep"
							onclick={() => (confirmingAppeal = 'keep')}
						>{t('admin.reports.effort.appealKeep')}</button>
					{/if}
				</div>
			{:else}
				<div class="actions">
					{#each effortActions(effort.state) as action (action.state)}
						<button
							type="button"
							class={action.destructive ? 'btn btn-danger' : 'btn btn-secondary'}
							disabled={busy || !effortReasonValid(reason)}
							data-testid={`admin-effort-${action.state}`}
							onclick={() => (confirming = action)}
						>{t(action.labelKey)}</button>
					{/each}
				</div>
			{/if}
		{/if}
		{#if history.length > 0}
			<h4>{t('admin.reports.effort.historyTitle')}</h4>
			<ul class="history" data-testid="admin-effort-history">
				{#each history as h (h.id)}
					<li>
						<strong>{t(EFFORT_STATE_LABELS[h.new_state])}</strong>
						<span class="muted">
							· {h.decided_by_name ?? (h.decided_by ? h.decided_by : t('admin.reports.effort.bySystem'))}
							· {formatRelativeTime(h.decided_at)}
						</span>
						{#if h.reason}<p class="notes">{h.reason}</p>{/if}
					</li>
				{/each}
			</ul>
		{/if}
	{/if}
</section>

<ConfirmDialog
	open={confirmingAppeal !== null}
	title={confirmingAppeal === 'keep' ? t('admin.reports.effort.appealKeep') : t('admin.reports.effort.appealRestore')}
	message={confirmingAppeal === 'keep' ? t('admin.reports.effort.appealConfirmKeep') : t('admin.reports.effort.confirmRestore')}
	confirmLabel={confirmingAppeal === 'keep' ? t('admin.reports.effort.appealKeep') : t('admin.reports.effort.appealRestore')}
	danger={confirmingAppeal === 'keep'}
	onconfirm={async () => {
		const choice = confirmingAppeal;
		confirmingAppeal = null;
		if (choice) await decideAppeal(choice === 'restore');
	}}
	oncancel={() => (confirmingAppeal = null)}
	data-testid="admin-effort-appeal-confirm"
/>

<ConfirmDialog
	open={confirming !== null}
	title={confirming ? t(confirming.labelKey) : ''}
	message={confirming?.destructive ? t('admin.reports.effort.confirmOff') : t('admin.reports.effort.confirmRestore')}
	confirmLabel={confirming ? t(confirming.labelKey) : undefined}
	danger={confirming?.destructive ?? false}
	onconfirm={async () => {
		const action = confirming;
		confirming = null;
		if (action) await decide(action.state);
	}}
	oncancel={() => (confirming = null)}
	data-testid="admin-effort-confirm"
/>

<style>
	.effort-panel {
		display: grid;
		gap: var(--space-sm);
	}
	.effort-panel p {
		margin: 0;
	}
	.state {
		font-weight: 600;
	}
	.reason {
		display: grid;
		gap: var(--space-xs);
	}
	.actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.appeal {
		padding: var(--space-sm);
		background: var(--color-bg-tertiary);
		border-radius: var(--radius-md);
	}
	.history {
		list-style: none;
		margin: 0;
		padding: 0;
		display: grid;
		gap: var(--space-sm);
	}
	.notes {
		white-space: pre-wrap;
	}
	.target-link {
		margin-inline-start: var(--space-sm);
	}
</style>
