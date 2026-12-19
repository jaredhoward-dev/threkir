// Source-level guard pinning the issue #236 fix on the web side.
// supabase-js resolves errors instead of rejecting, so a bare-awaited
// write on an action path swallows the failure: linkRunToRoute showed
// the "Linked to route" toast and flipped route_id locally while the
// write failed (route_id feeds plan progress + segment auto-compute),
// replaceSessionPlanChildren could duplicate every block/item after a
// resolved-with-error delete, and a resolved-error coach refund silently
// kept a failed generation's daily-cap slot consumed. Action writes must
// destructure { error } and throw.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const data = readFileSync(resolve('src/lib/core/data.ts'), 'utf-8');
const handler = readFileSync(resolve('src/lib/coach/handler.ts'), 'utf-8');
const slot = readFileSync(resolve('src/lib/coach/coach_message_slot.ts'), 'utf-8');

function fnBody(source: string, decl: string): string {
	const start = source.indexOf(decl);
	assert.notEqual(start, -1, `${decl} missing`);
	const next = source.indexOf('\nasync function ', start + 1);
	const nextExport = source.indexOf('\nexport ', start + 1);
	const boundaries = [next, nextExport].filter((i) => i !== -1);
	return boundaries.length === 0 ? source.slice(start) : source.slice(start, Math.min(...boundaries));
}

test('linkRunToRoute error-checks the runs.route_id update (#236)', () => {
	const body = fnBody(data, 'export async function linkRunToRoute(');
	assert.match(body, /const \{ error \}/, 'must destructure { error } from the update');
	assert.match(body, /if \(error\) throw dbError\(error\);/, 'must throw on a resolved error');
});

test('replaceSessionPlanChildren error-checks every child write (#236)', () => {
	const body = fnBody(data, 'async function replaceSessionPlanChildren(');
	const writes = body.match(/\.(insert|upsert|delete)\(/g) ?? [];
	const checks = body.match(/if \(error\) throw dbError\(error\);/g) ?? [];
	assert.ok(writes.length >= 5, 'blocks + items are upserted, inserted and deleted');
	assert.equal(checks.length, writes.length, 'every child write throws on a resolved error');
	assert.doesNotMatch(
		body,
		/^\s*await supabase\.from\('session_plan_(items|blocks)'\)/m,
		'no bare-awaited child write — a resolved error would duplicate or lose children',
	);
});

test('replaceSessionPlanChildren keeps existing ids instead of re-creating every child (§ 3040)', () => {
	const body = fnBody(data, 'async function replaceSessionPlanChildren(');
	assert.doesNotMatch(
		body,
		/\.delete\(\)\s*\.eq\('plan_id'/,
		'a plan-wide delete re-creates every block and item under new ids, which breaks resume by step key',
	);
	assert.ok(
		body.indexOf("from('session_plan_items').upsert") <
			body.indexOf("from('session_plan_blocks').delete()"),
		'items move off a removed block before it is deleted (the delete cascades)',
	);
});

test('coach refundCapSlot surfaces a resolved rpc error (#236)', () => {
	const start = handler.indexOf('async function refundCapSlot(');
	assert.notEqual(start, -1, 'refundCapSlot missing from coach/handler.ts');
	const body = handler.slice(start, handler.indexOf('\n\t}', start));
	assert.match(body, /refundCoachMessage\(/, 'the Coach refunds through the shared rail');
	const rail = fnBody(slot, 'export async function refundCoachMessage(');
	assert.match(
		rail,
		/const \{ error \} = await supabase\.rpc\('refund_coach_usage_slot'/,
		'the refund rpc must destructure { error }',
	);
	assert.match(rail, /if \(error\) throw dbError\(error\);/, 'a resolved error must reach the catch/log');
});
