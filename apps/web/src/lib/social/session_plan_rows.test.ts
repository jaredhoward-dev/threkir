import { test } from 'node:test';
import assert from 'node:assert/strict';

import type { SupabaseClient } from '@supabase/supabase-js';

import { fetchSessionPlanRows } from './session_plan_rows';

type Reply = { data: unknown; error: unknown };

function client(replies: Record<string, Reply>) {
	const reads: Array<{ table: string; select: string; eq: unknown[]; order: unknown[] }> = [];
	const fake = {
		from: (table: string) => ({
			select: (select: string) => ({
				eq: (...eq: unknown[]) => ({
					order: async (...order: unknown[]) => {
						reads.push({ table, select, eq, order });
						return replies[table];
					},
				}),
			}),
		}),
	};
	return { client: fake as unknown as SupabaseClient, reads };
}

const ok = (data: unknown): Reply => ({ data, error: null });
const failed: Reply = { data: null, error: { message: 'timeout', code: '57014' } };

test('reads one plan\'s blocks and items in order, by named columns', async () => {
	const { client: c, reads } = client({
		session_plan_blocks: ok([{ id: 'b1' }]),
		session_plan_items: ok([{ id: 'i1' }]),
	});
	assert.deepEqual(await fetchSessionPlanRows(c, 'p1'), { blocks: [{ id: 'b1' }], items: [{ id: 'i1' }] });
	assert.deepEqual(reads.map((r) => r.table), ['session_plan_blocks', 'session_plan_items']);
	for (const r of reads) {
		assert.deepEqual(r.eq, ['plan_id', 'p1']);
		assert.deepEqual(r.order, ['position', { ascending: true }]);
		assert.ok(!r.select.includes('*'));
	}
	assert.match(reads[1].select, /repeats, rest_s, side_order/);
});

test('a failed read throws instead of returning a plan with no moves', async () => {
	for (const table of ['session_plan_blocks', 'session_plan_items']) {
		const { client: c } = client({
			session_plan_blocks: ok([]),
			session_plan_items: ok([]),
			[table]: failed,
		});
		await assert.rejects(fetchSessionPlanRows(c, 'p1'), { name: 'DbError', code: '57014' });
	}
});
