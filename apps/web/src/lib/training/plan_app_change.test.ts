import { test } from 'node:test';
import assert from 'node:assert/strict';
import { appNameFor, discardDraftGone, planAppChangeLines, undoRefusal } from './plan_app_change.ts';

const img = (over: Record<string, unknown> = {}) => ({
	id: 'w1',
	scheduled_date: '2028-03-14',
	kind: 'tempo',
	target_distance_m: 8000,
	target_duration_seconds: null,
	skipped_at: null,
	...over,
});

test('an added workout has no before', () => {
	const { lines, unreadable } = planAppChangeLines([{ id: 'w1', before: null, after: img() }]);
	assert.equal(unreadable, 0);
	assert.deepEqual(lines, [
		{
			kind: 'added',
			after: { scheduledDate: '2028-03-14', kind: 'tempo', distanceM: 8000, durationS: null, skipped: false, raceName: null, racePriority: null },
		},
	]);
});

test('skip, unskip, move and change are told apart', () => {
	const { lines } = planAppChangeLines([
		{ id: 'a', before: img(), after: img({ skipped_at: '2028-03-13T10:00:00Z' }) },
		{ id: 'b', before: img({ skipped_at: '2028-03-13T10:00:00Z' }), after: img() },
		{ id: 'c', before: img(), after: img({ scheduled_date: '2028-03-16' }) },
		{ id: 'd', before: img(), after: img({ target_distance_m: 10000 }) },
	]);
	assert.deepEqual(
		lines.map((l) => l.kind),
		['skipped', 'unskipped', 'moved', 'changed'],
	);
});

test('a move that is also a skip reads as a skip', () => {
	const { lines } = planAppChangeLines([
		{ id: 'a', before: img(), after: img({ scheduled_date: '2028-03-16', skipped_at: '2028-03-13T10:00:00Z' }) },
	]);
	assert.equal(lines[0].kind, 'skipped');
});

test('a malformed entry is counted, not guessed at', () => {
	const { lines, unreadable } = planAppChangeLines([
		null,
		{ id: 'x', before: img(), after: { kind: 'easy' } },
		{ id: 'y', before: { scheduled_date: 'soon' }, after: img() },
		{ id: 'z', before: img(), after: img() },
	]);
	assert.equal(unreadable, 3);
	assert.equal(lines.length, 1);
	assert.deepEqual(planAppChangeLines('nope'), { goal: null, lines: [], unreadable: 0 });
});

test('a non-positive or non-numeric size is no size', () => {
	const { lines } = planAppChangeLines([
		{ id: 'a', before: null, after: img({ target_distance_m: 0, target_duration_seconds: '1800' }) },
	]);
	assert.equal(lines[0].kind, 'added');
	if (lines[0].kind === 'added') {
		assert.equal(lines[0].after.distanceM, null);
		assert.equal(lines[0].after.durationS, null);
	}
});

test('each refusal undo_plan_change raises maps to its reason', () => {
	assert.deepEqual(undoRefusal('The workout on 2028-03-14 was done since, so this change cannot be undone.'), {
		reason: 'done',
		date: '2028-03-14',
	});
	assert.deepEqual(
		undoRefusal('The workout on 2028-03-15 was changed again since, so this change cannot be undone.'),
		{ reason: 'changed', date: '2028-03-15' },
	);
	assert.deepEqual(undoRefusal('A workout in this change was removed since, so it cannot be undone.'), {
		reason: 'removed',
	});
	assert.deepEqual(
		undoRefusal('A day this change used is taken by another workout now, so it cannot be undone.'),
		{ reason: 'dayTaken' },
	);
	assert.deepEqual(
		undoRefusal(
			'A workout in this change had steps that Threkir no longer accepts, so it cannot be put back exactly; nothing was changed. Draft a new change instead.',
		),
		{ reason: 'steps' },
	);
	assert.deepEqual(undoRefusal('This change was already undone.'), { reason: 'alreadyUndone' });
	assert.deepEqual(undoRefusal('No saved plan change of yours has that id.'), { reason: 'notFound' });
	assert.equal(undoRefusal('Failed to fetch'), null);
});

test('a discard refused because the draft is no longer open is told apart', () => {
	assert.equal(discardDraftGone('No open draft of yours has that id. (MCPN1)'), true);
	assert.equal(discardDraftGone('Failed to fetch'), false);
});

test('the app name falls back to another change from the same client', () => {
	const known = new Map([['client-1', 'Claude']]);
	assert.equal(appNameFor('client-1', ' Claude for Work ', known), 'Claude for Work');
	assert.equal(appNameFor('client-1', null, known), 'Claude');
	assert.equal(appNameFor('client-1', '  ', known), 'Claude');
	assert.equal(appNameFor('client-2', null, known), null);
	assert.equal(appNameFor(null, null, known), null);
});

test('a goal time change is one entry with the paces that follow it, not a line a workout', () => {
	const goal = {
		distance_m: 10000,
		recent_5k: false,
		before: { goal_time_seconds: 3000, vdot: 40 },
		after: { goal_time_seconds: 2700, vdot: 45.4 },
	};
	const repaced = [{ id: 'w1', before: img(), after: img() }];
	assert.deepEqual(planAppChangeLines(repaced, goal), {
		goal: { beforeS: 3000, afterS: 2700, pacesFollow: true },
		lines: [],
		unreadable: 0,
	});
	assert.equal(planAppChangeLines([], goal).goal?.pacesFollow, false);
	assert.equal(planAppChangeLines(repaced, { ...goal, recent_5k: true }).goal?.pacesFollow, false);
	assert.equal(planAppChangeLines([], { ...goal, before: { goal_time_seconds: null } }).goal?.beforeS, null);
	assert.equal(planAppChangeLines(repaced).goal, null);
	assert.equal(planAppChangeLines(repaced).lines.length, 1);
});

test('an undo refused for the goal time is told from one for a workout', () => {
	assert.deepEqual(undoRefusal("The plan's goal time was changed again since, so this change cannot be undone."), {
		reason: 'goalChanged',
	});
});

test('a race whose goal time or priority alone moved differs before and after', () => {
	const race = { kind: 'race', target_distance_m: 5000, target_duration_seconds: 1500, race_priority: 'B' };
	const { lines } = planAppChangeLines([
		{ id: 'w1', before: img(race), after: img({ ...race, target_duration_seconds: 1440 }) },
		{ id: 'w1', before: img(race), after: img({ ...race, race_priority: 'C' }) },
	]);
	const seen = lines.map((l) => l.kind === 'changed' && [l.before.durationS, l.after.durationS, l.before.racePriority, l.after.racePriority]);
	assert.deepEqual(seen, [
		[1500, 1440, 'B', 'B'],
		[1500, 1500, 'B', 'C'],
	]);
});

test('a race carries its name', () => {
	const { lines } = planAppChangeLines([{ id: 'w1', before: null, after: img({ kind: 'race', race_name: ' Harbour 5K ' }) }]);
	assert.equal(lines[0]!.after.raceName, 'Harbour 5K');
});
