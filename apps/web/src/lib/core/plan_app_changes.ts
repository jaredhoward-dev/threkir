// Reads and writes for what connected apps (Claude) did to the runner's plans
// (issue #1672 J4, C5, C8; decisions § 3116): a change saved to a plan and
// its undo, an open draft and its discard, and a whole plan drafted for the
// runner to start. Apart from data.ts so the plan helpers it uses stay out of
// the root layout's download.
import type { Database } from '../database.types';
import type { MessageKey } from '../i18n/messages';
import { auth } from '../stores/auth.svelte';
import { clientDisplayName } from '../oauth/client_name';
import { discardDraftGone, undoRefusal, type UndoRefusal } from '../training/plan_app_change';
import {
	parsePlanDraftStart,
	planDraftRefusal,
	type PlanDraftRefusal,
	type PlanDraftStartResult,
} from '../training/plan_draft_start';
import { AppError } from './app_error';
import { isEntityId } from './entity_id';
import { markListsStale } from './list_freshness';
import { TABLES } from './schema';
import { supabase } from './supabase';
import { dbError } from './supabase_error';

type Tables = Database['public']['Tables'];

export type PlanAppChange = Pick<
	Tables['plan_changes']['Row'],
	'id' | 'client_id' | 'client_name' | 'changes' | 'goal' | 'created_at' | 'undone_at'
>;
export type PlanAppChangeDraft = Pick<
	Tables['plan_change_drafts']['Row'],
	'id' | 'client_id' | 'changes' | 'goal' | 'created_at' | 'expires_at'
>;
export type TrainingPlanDraft = Pick<
	Tables['training_plan_drafts']['Row'],
	'id' | 'client_id' | 'client_name' | 'plan' | 'weeks' | 'replaces' | 'verdict' | 'reasons' | 'status' | 'created_at' | 'expires_at'
>;

function withDisplayName<T extends { client_name: string | null }>(row: T): T {
	return { ...row, client_name: clientDisplayName(row.client_name) };
}

/// What connected apps did to one plan: the open drafts not yet saved, the
/// latest saved changes, and the names the runner's connected apps were saved
/// under (a draft stores no name).
export async function fetchPlanAppChanges(
	planId: string,
	limit = 5,
): Promise<{ drafts: PlanAppChangeDraft[]; changes: PlanAppChange[]; appNames: Map<string, string> }> {
	if (!auth.user?.id || !isEntityId(planId)) return { drafts: [], changes: [], appNames: new Map() };
	const [drafts, changes, names] = await Promise.all([
		supabase
			.from(TABLES.plan_change_drafts)
			.select('id, client_id, changes, goal, created_at, expires_at')
			.eq('plan_id', planId)
			.eq('status', 'open')
			.gt('expires_at', new Date().toISOString())
			.order('created_at', { ascending: false })
			.limit(limit),
		supabase
			.from(TABLES.plan_changes)
			.select('id, client_id, client_name, changes, goal, created_at, undone_at')
			.eq('plan_id', planId)
			.order('created_at', { ascending: false })
			.limit(limit),
		supabase
			.from(TABLES.plan_changes)
			.select('client_id, client_name')
			.not('client_id', 'is', null)
			.not('client_name', 'is', null)
			.order('created_at', { ascending: false })
			.limit(50),
	]);
	if (drafts.error) throw dbError(drafts.error);
	if (changes.error) throw dbError(changes.error);
	if (names.error) throw dbError(names.error);
	const appNames = new Map<string, string>();
	for (const row of names.data ?? []) {
		const name = clientDisplayName(row.client_name);
		if (row.client_id && name && !appNames.has(row.client_id)) appNames.set(row.client_id, name);
	}
	return { drafts: drafts.data ?? [], changes: (changes.data ?? []).map(withDisplayName), appNames };
}

const UNDO_REFUSAL_KEYS = {
	done: 'planAppChange.undoRefusedDone',
	changed: 'planAppChange.undoRefusedChanged',
	goalChanged: 'planAppChange.undoRefusedGoal',
	removed: 'planAppChange.undoRefusedRemoved',
	dayTaken: 'planAppChange.undoRefusedDayTaken',
	steps: 'planAppChange.undoRefusedSteps',
	alreadyUndone: 'planAppChange.undoRefusedAlready',
	notFound: 'planAppChange.undoRefusedGone',
} as const satisfies Record<UndoRefusal['reason'], MessageKey>;

/// Puts back the rows a connected app's saved change touched. A refusal
/// (a workout done or changed since, …) is an AppError whose key says why;
/// its `date` param, when there is one, is the YYYY-MM-DD the database named.
export async function undoPlanAppChange(changeId: string): Promise<void> {
	markListsStale('plans');
	const { error } = await supabase.rpc('undo_plan_change', { p_change_id: changeId });
	if (!error) return;
	const refusal = undoRefusal(error.message ?? '');
	if (!refusal) throw dbError(error);
	const date = 'date' in refusal ? refusal.date : null;
	throw new AppError(UNDO_REFUSAL_KEYS[refusal.reason], {
		params: date ? { date } : undefined,
		message: error.message,
	});
}

/// Drops a connected app's open draft, so it can no longer be saved. A draft
/// that was saved or replaced meanwhile is an AppError saying so.
export async function discardPlanAppChangeDraft(draftId: string): Promise<void> {
	const { error } = await supabase.rpc('discard_plan_change_draft', { p_draft_id: draftId });
	if (!error) return;
	if (discardDraftGone(error.message ?? '')) {
		throw new AppError('planAppChange.discardRefusedGone', { message: error.message });
	}
	throw dbError(error);
}

/// Whole plans a connected app drafted that the runner has not started:
/// open ones, and ones sent to the coach that the runner can still start.
export async function fetchTrainingPlanDrafts(): Promise<TrainingPlanDraft[]> {
	if (!auth.user?.id) return [];
	const { data, error } = await supabase
		.from(TABLES.training_plan_drafts)
		.select('id, client_id, client_name, plan, weeks, replaces, verdict, reasons, status, created_at, expires_at')
		.in('status', ['open', 'sent_to_coach'])
		.gt('expires_at', new Date().toISOString())
		.order('created_at', { ascending: false })
		.limit(5);
	if (error) throw dbError(error);
	return (data ?? []).map(withDisplayName);
}

const PLAN_DRAFT_REFUSAL_KEYS = {
	expired: 'planDraft.refusedExpired',
	gone: 'planDraft.refusedGone',
	planChanged: 'planDraft.refusedPlanChanged',
	regraded: 'planDraft.refusedRegraded',
	needsYes: 'planDraft.refusedNeedsYes',
} as const satisfies Record<PlanDraftRefusal, MessageKey>;

/// Starts a drafted plan (start_drafted_plan). `confirmed` only after the
/// runner agreed to every reason the draft carries; `applyWithoutCoach` when
/// they chose to start it over a coach's plan themselves.
export async function startDraftedPlan(
	draftId: string,
	confirmed: boolean,
	applyWithoutCoach = false,
): Promise<PlanDraftStartResult> {
	markListsStale('plans');
	const { data, error } = await supabase.rpc('start_drafted_plan', {
		p_draft_id: draftId,
		p_confirmed: confirmed,
		p_apply_without_coach: applyWithoutCoach,
	});
	if (error) {
		const refusal = planDraftRefusal(error.code, error.details);
		if (refusal) throw new AppError(PLAN_DRAFT_REFUSAL_KEYS[refusal], { message: error.message });
		throw dbError(error);
	}
	const result = parsePlanDraftStart(data);
	if (!result) throw new AppError('planDraft.refusedGone', { message: 'start_drafted_plan: unexpected answer' });
	return result;
}

export async function discardTrainingPlanDraft(draftId: string): Promise<void> {
	const { error } = await supabase.rpc('discard_training_plan_draft', { p_draft_id: draftId });
	if (error) throw dbError(error);
}
