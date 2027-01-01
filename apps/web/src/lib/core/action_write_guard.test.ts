// Source-level guard pinning the issue #236 fix on the web side.
// supabase-js resolves errors instead of rejecting, so a bare-awaited
// write on an action path swallows the failure: linkRunToRoute showed
// the "Linked to route" toast and flipped route_id locally while the
// write failed (route_id feeds plan progress + segment auto-compute),
// a session plan save could lose its blocks and items, and a resolved-error coach refund silently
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

test('a session plan is saved in one transaction, over the version the editor opened (§ 3110)', () => {
	const update = fnBody(data, 'export async function updateSessionPlan(');
	assert.match(update, /\.rpc\('save_session_plan', \{/);
	assert.match(update, /p_expected_updated_at: expectedUpdatedAt/);
	assert.match(update, /if \(error\) throw dbError\(error\);/, 'must throw on a resolved error');
	assert.match(fnBody(data, 'export async function createSessionPlan('), /await updateSessionPlan\(/);
	assert.doesNotMatch(
		data,
		/from\('session_plan_(items|blocks)'\)\s*\.(insert|upsert|update|delete)\(/,
		'no child row is written outside save_session_plan',
	);
});

test('a routine delete that removed no row is a failure, not a success', () => {
	const body = fnBody(data, 'export async function deleteGymRoutine(');
	assert.match(body, /\.delete\(\)\s*\.eq\('id', id\)\s*\.select\('id'\)/);
	assert.match(body, /if \(data\.length === 0\) throw/);
	const page = readFileSync(resolve('src/routes/gym/routines/[id]/+page.svelte'), 'utf-8');
	assert.match(page, /\{#if isOwner \|\| viewerRunsClub\}\s*<ActionMenu\s+items=\{routineActions\}/);
	assert.match(page, /const routineActions = [^;]*?destructive: true,\s*onSelect: \(\) => \(confirmingDelete = true\)/);
});

test('every delete the trash can take goes through deleteItem (§ 3225)', () => {
	const direct = [
		...data.matchAll(/\.from\((?:TABLES\.|')(food_log|gym_workouts|gym_routines|session_plans)'?\)\s*\.delete\(\)/g),
	].map((m) => m[1]);
	// The second session_plans one clears the empty plan a failed create left.
	assert.deepEqual(direct.sort(), ['food_log', 'gym_routines', 'gym_workouts', 'session_plans', 'session_plans']);
	for (const [fn, kind] of [
		['deleteFoodEntry', 'food'],
		['deleteGymWorkout', 'gym_workout'],
		['discardGymSession', 'gym_workout'],
		['deleteGymRoutine', 'gym_routine'],
		['deleteSessionPlan', 'session_plan'],
	]) {
		assert.match(fnBody(data, `export async function ${fn}(`), new RegExp(`return deleteItem\\('${kind}', id, `), fn);
	}
	const routine = readFileSync(resolve('src/routes/gym/routines/[id]/+page.svelte'), 'utf-8');
	assert.match(routine, /mine=\{isOwner\}/, "a club admin's trash cannot take another member's routine");
});

test('a gym routine edit is saved in one transaction, over the version the editor opened (§ 3161)', () => {
	const update = fnBody(data, 'export async function updateGymRoutine(');
	assert.match(update, /\.rpc\('save_gym_routine', \{/);
	assert.match(update, /p_expected_last_modified_at: expectedLastModifiedAt/);
	assert.match(update, /if \(error\) throw dbError\(error\);/, 'must throw on a resolved error');
	assert.doesNotMatch(
		data,
		/from\(TABLES\.gym_routine_(exercises|sets)\)\s*\.(upsert|update|delete)\(/,
		'no saved exercise or set is changed outside save_gym_routine',
	);
	const editor = readFileSync(resolve('src/lib/components/RoutineEditor.svelte'), 'utf-8');
	assert.match(editor, /<fieldset class="fields" disabled=\{saving\}>/, 'no typing while a save is out');
	assert.match(editor, /isBusy=\{\(\) => saving\}/, 'and no leaving');
	const save = editor.slice(editor.indexOf('async function save()'), editor.indexOf('</script>'));
	for (const status of ['changed', 'gone']) {
		const start = save.indexOf(`if (result.status === '${status}') {`);
		assert.notEqual(start, -1, `save() must handle ${status}`);
		const branch = save.slice(start, save.indexOf('}', save.indexOf('return;', start)));
		assert.match(branch, /conflict = \{/);
		assert.match(branch, /return;/);
		assert.doesNotMatch(branch, /rebaseline|onupdated|formFrom/, `${status} must leave the form as typed`);
	}
});

test('the session plan editor keeps what was typed when the plan changed or was deleted (§ 3110)', () => {
	const editor = readFileSync(resolve('src/lib/components/SessionPlanEditor.svelte'), 'utf-8');
	const save = editor.slice(editor.indexOf('async function save()'), editor.indexOf('</script>'));
	for (const status of ['changed', 'gone']) {
		const start = save.indexOf(`if (result.status === '${status}') {`);
		assert.notEqual(start, -1, `save() must handle ${status}`);
		const branch = save.slice(start, save.indexOf('}', save.indexOf('return;', start)));
		assert.match(branch, /conflict = \{/);
		assert.match(branch, /return;/);
		assert.doesNotMatch(branch, /rebaseline|onupdated|formFrom/, `${status} must leave the form as typed`);
	}
	const page = readFileSync(resolve('src/routes/sessions/[id]/+page.svelte'), 'utf-8');
	assert.equal(
		(page.match(/const updated_at = await setSessionPlanPublic\(/g) ?? []).length,
		(page.match(/await setSessionPlanPublic\(/g) ?? []).length,
		"a visibility change moves updated_at, so the page must take it or the next edit reads as someone else's",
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
