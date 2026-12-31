<script lang="ts">
	// The suggested changes to coach-assigned plans between the signed-in user
	// and one other person (the DM thread) or on one plan (the plan page),
	// issue #1215 Phase 2, decisions § 2382. Pending requests first, then the
	// three most recent decided ones. Renders nothing when there are none.
	import { untrack } from 'svelte';
	import PlanChangeRequestCard from '#lib/components/PlanChangeRequestCard.svelte';
	import {
		fetchPlanChangeRequests,
		fetchPlanChangeTargets,
		fetchPlanChangeWarnings,
		type PlanChangeRequest,
	} from '#lib/core/data.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import {
		PLAN_CHANGE_UNCHECKED,
		planChangeIds,
		planChangeLines,
		planChangeWarnings,
		type PlanChangeLines,
		type PlanChangeWarnings,
	} from '#lib/training/plan_change.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	interface Props {
		scope: { planId: string } | { partnerId: string };
		onchanged?: () => void | Promise<void>;
	}
	let { scope, onchanged }: Props = $props();

	const DECIDED_SHOWN = 3;

	// With nothing to show the list is gone: a DM thread then has the other
	// person's name at its head, a plan page its heading.
	const AFTER_LOAD = [
		'[data-testid="plan-change-load-failed"] button',
		'[data-testid="plan-change-request"]',
		'.conv-head .who',
		'#main-content h1',
	];

	let items = $state<{ request: PlanChangeRequest; lines: PlanChangeLines; warnings: PlanChangeWarnings | null }[]>([]);
	let failed = $state(false);
	const scopeKey = $derived('planId' in scope ? `plan:${scope.planId}` : `partner:${scope.partnerId}`);

	// The request can be answered without its check, so a failed one is said on
	// the card and never fails the list.
	async function check(request: PlanChangeRequest): Promise<PlanChangeWarnings | null> {
		if (request.status !== 'pending' || request.coach_id !== auth.user?.id) return null;
		try {
			return planChangeWarnings(await fetchPlanChangeWarnings(request.id));
		} catch (e) {
			console.error('[plan change] load check failed', e);
			return PLAN_CHANGE_UNCHECKED;
		}
	}

	async function load(key: string): Promise<void> {
		try {
			const all = await fetchPlanChangeRequests(scope);
			const pending = all.filter((r) => r.status === 'pending');
			const decided = all.filter((r) => r.status !== 'pending').slice(0, DECIDED_SHOWN);
			const shown = [...pending, ...decided];
			const workoutIds = new Set<string>();
			const weekIds = new Set<string>();
			for (const r of shown) {
				const ids = planChangeIds(r.workouts, r.weeks);
				ids.workoutIds.forEach((id) => workoutIds.add(id));
				ids.weekIds.forEach((id) => weekIds.add(id));
			}
			const [targets, warnings] = await Promise.all([
				fetchPlanChangeTargets([...workoutIds], [...weekIds]),
				Promise.all(shown.map(check)),
			]);
			if (key !== scopeKey) return;
			items = shown.map((request, i) => ({
				request,
				warnings: warnings[i],
				lines: planChangeLines(request.workouts, request.weeks, targets.workouts, targets.weeks),
			}));
			failed = false;
		} catch (e) {
			if (key !== scopeKey) return;
			console.error('[plan change] load failed', e);
			failed = true;
		}
	}

	$effect(() => {
		const key = scopeKey;
		items = [];
		failed = false;
		// `load` reads `scope`, a new object each time the page re-reads its plan:
		// tracked, that emptied the list and dropped the focus an answer had just set.
		if (auth.user) untrack(() => void load(key));
	});

	async function changed(): Promise<void> {
		await load(scopeKey);
		await onchanged?.();
	}
</script>

{#if failed}
	<p class="load-failed" role="alert" data-testid="plan-change-load-failed">
		{m('planChange.loadFailed')}
		<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(() => load(scopeKey), AFTER_LOAD)}>
			{m('planChange.retry')}
		</button>
	</p>
{:else if items.length > 0 && auth.user}
	<div class="plan-changes" data-testid="plan-change-requests">
		{#each items as item (item.request.id)}
			<PlanChangeRequestCard
				request={item.request}
				lines={item.lines}
				warnings={item.warnings}
				viewerId={auth.user.id}
				onchanged={changed}
				onrecheck={() => load(scopeKey)}
			/>
		{/each}
	</div>
{/if}

<style>
	.plan-changes {
		display: flex;
		flex-direction: column;
		gap: 0.5rem;
		margin: 0.5rem 0;
	}
	.load-failed {
		color: var(--color-danger-text);
		font-size: 0.9rem;
		display: flex;
		gap: 0.5rem;
		align-items: center;
		flex-wrap: wrap;
	}
</style>
