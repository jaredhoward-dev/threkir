/// The blocks and items of one session plan, in order. The one read behind the
/// signed-in plan (`fetchSessionPlan`) and the public share page
/// (`lookupSharedSession`), which bring their own clients: this module must
/// not import `core/data.ts`, whose browser client the share lookup runs
/// without.

import type { SupabaseClient } from '@supabase/supabase-js';
import { dbError } from '../core/supabase_error';
import type { SessionPlanBlock, SessionPlanItem } from '../types';

const BLOCK_COLUMNS =
	'id, plan_id, position, name, rounds, rest_between_s, rest_between_rounds_s';
const ITEM_COLUMNS =
	'id, plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, tempo, cue, repeats, rest_s, side_order';

/// Throws when either read fails: a plan shown without its moves looks like an
/// empty plan, and saving it from the editor would make it one.
export async function fetchSessionPlanRows(
	client: SupabaseClient,
	planId: string,
): Promise<{ blocks: SessionPlanBlock[]; items: SessionPlanItem[] }> {
	const [blocks, items] = await Promise.all([
		client
			.from('session_plan_blocks')
			.select(BLOCK_COLUMNS)
			.eq('plan_id', planId)
			.order('position', { ascending: true }),
		client
			.from('session_plan_items')
			.select(ITEM_COLUMNS)
			.eq('plan_id', planId)
			.order('position', { ascending: true }),
	]);
	if (blocks.error) throw dbError(blocks.error);
	if (items.error) throw dbError(items.error);
	return {
		blocks: (blocks.data ?? []) as SessionPlanBlock[],
		items: (items.data ?? []) as SessionPlanItem[],
	};
}
