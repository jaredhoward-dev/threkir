import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
	ADJUSTMENT_CARD_DAYS,
	adjustErrorKind,
	adjustmentCoversRecentMiss,
	answeredWorkoutIds,
	breakKeptAsIs,
	createApplyAttempts,
	handledOccurrenceKeys,
	headlineChange,
	revertOutcome,
	STALE_RETRIES,
	autoAdjustPause,
	latestAdjustment,
	occurrenceHandled,
	parseAdjustTrigger,
	pauseInReach,
	previewLinkAction,
	resultAdjustmentLines,
	returnForEngine,
	storedAdjustmentLines,
	storedPause,
	stretchedLongIds,
	type AdjustmentRow,
	type PlanStart,
} from './plan_adjust_view';
import { shiftIsoDate } from './plan_bulk_ops';
import { autoAdjustChangesJson, autoAdjustKey, type AutoAdjustResult } from './plan_auto_adjust';

/// A plan that began before any pause here.
const UNDER_WAY: PlanStart = { startIso: '2026-01-05', todayIso: '2026-03-20', trainingDaysIso: [] };
const pauseUnderWay = (input: Omit<Parameters<typeof autoAdjustPause>[0], 'plan'>) =>
	autoAdjustPause({ ...input, plan: UNDER_WAY });

const NOW = Date.parse('2026-03-20T12:00:00Z');
const DAY = 86_400_000;

function state(date: string, kind: string, m: number | null) {
	return { scheduled_date: date, kind, target_distance_m: m };
}

function change(id: string, before: ReturnType<typeof state>, after: ReturnType<typeof state>) {
	return { workout_id: id, reason: 'move_key_session', before, after, restore: {} };
}

function row(over: Partial<AdjustmentRow> = {}): AdjustmentRow {
	return {
		id: 'a1',
		trigger: 'missed_session',
		week_index: 3,
		occurrence_key: 'missed_session:2026-03-17',
		changes: [change('w1', state('2026-03-19', 'tempo', 8000), state('2026-03-21', 'tempo', 8000))],
		created_at: new Date(NOW - DAY).toISOString(),
		reverted_at: null,
		...over,
	};
}

test('a stored change becomes a before and after line', () => {
	assert.deepEqual(storedAdjustmentLines(row().changes), [
		{
			workoutId: 'w1',
			before: { scheduledDate: '2026-03-19', kind: 'tempo', targetDistanceM: 8000 },
			after: { scheduledDate: '2026-03-21', kind: 'tempo', targetDistanceM: 8000 },
		},
	]);
});

test('lines come earliest original day first', () => {
	const lines = storedAdjustmentLines([
		change('w2', state('2026-03-22', 'long', 16000), state('2026-03-22', 'long', 14000)),
		change('w1', state('2026-03-19', 'tempo', 8000), state('2026-03-21', 'tempo', 8000)),
	]);
	assert.deepEqual(lines.map((l) => l.workoutId), ['w1', 'w2']);
});

test('a change that changed nothing is not a line', () => {
	const same = state('2026-03-19', 'easy', 5000);
	assert.deepEqual(storedAdjustmentLines([change('w1', same, { ...same })]), []);
});

test('a malformed change is left out, the rest kept', () => {
	const good = change('w1', state('2026-03-19', 'easy', 5000), state('2026-03-19', 'easy', 4000));
	const lines = storedAdjustmentLines([
		null,
		'x',
		{ workout_id: 7, before: good.before, after: good.after },
		{ workout_id: 'w2', before: good.before },
		change('w3', state('19 March', 'easy', 5000), good.after),
		change('w4', state('2026-03-19', '', 5000), good.after),
		change('w5', good.before, { scheduled_date: '2026-03-19', kind: 'easy', target_distance_m: -1 }),
		change('w6', good.before, { scheduled_date: '2026-03-19', kind: 'easy', target_distance_m: '4000' } as never),
		change('w7', state('2026-03-19T00:00:00+00:00', 'easy', 5000), good.after),
		good,
	]);
	assert.deepEqual(lines.map((l) => l.workoutId), ['w1']);
	assert.deepEqual(storedAdjustmentLines({}), []);
	assert.deepEqual(storedAdjustmentLines(null), []);
});

test('a workout with no distance keeps null', () => {
	const lines = storedAdjustmentLines([
		change('w1', state('2026-03-19', 'tempo', 8000), state('2026-03-19', 'rest', null)),
	]);
	assert.equal(lines[0].after.targetDistanceM, null);
	assert.equal(lines[0].after.kind, 'rest');
});

test('an engine result gives the same lines as its stored form', () => {
	const result: AutoAdjustResult = {
		trigger: 'missed_long_run',
		weekIndex: 3,
		occurrenceKey: 'k',
		changes: [
			{
				workoutId: 'w2',
				reason: 'make_up_long',
				before: { scheduledDate: '2026-03-22', kind: 'easy', targetDistanceM: 6000 },
				after: { scheduledDate: '2026-03-22', kind: 'long', targetDistanceM: 6000 },
			},
			{
				workoutId: 'w1',
				reason: 'drop_key_session',
				before: { scheduledDate: '2026-03-20', kind: 'easy', targetDistanceM: 5000 },
				after: { scheduledDate: '2026-03-20', kind: 'easy', targetDistanceM: 5000 },
			},
		],
	};
	const lines = resultAdjustmentLines(result);
	assert.deepEqual(lines.map((l) => l.workoutId), ['w2']);
	assert.deepEqual(storedAdjustmentLines(autoAdjustChangesJson(result)), lines);
});

test('only the four known triggers parse', () => {
	for (const t of ['missed_session', 'missed_long_run', 'missed_days', 'pause_return']) {
		assert.equal(parseAdjustTrigger(t), t);
	}
	assert.equal(parseAdjustTrigger('weather'), null);
});

test('the newest adjustment of the last 14 days is shown', () => {
	const view = latestAdjustment(
		[
			row({ id: 'old', created_at: new Date(NOW - 5 * DAY).toISOString() }),
			row({ id: 'new', created_at: new Date(NOW - 2 * DAY).toISOString(), trigger: 'missed_days' }),
		],
		NOW,
	);
	assert.equal(view?.id, 'new');
	assert.equal(view?.trigger, 'missed_days');
	assert.equal(view?.lines.length, 1);
	assert.equal(view?.changeCount, 1);
});

test('after Keep the original week no older adjustment takes the card', () => {
	const rows = [
		row({ id: 'old', created_at: new Date(NOW - 5 * DAY).toISOString() }),
		row({ id: 'reverted', created_at: new Date(NOW - DAY).toISOString(), reverted_at: new Date(NOW).toISOString() }),
	];
	assert.equal(latestAdjustment(rows, NOW), null);
});

test('an adjustment 14 days old or older is not shown', () => {
	const edge = new Date(NOW - ADJUSTMENT_CARD_DAYS * DAY).toISOString();
	assert.equal(latestAdjustment([row({ created_at: edge })], NOW), null);
	const inside = new Date(NOW - ADJUSTMENT_CARD_DAYS * DAY + 1000).toISOString();
	assert.equal(latestAdjustment([row({ created_at: inside })], NOW)?.id, 'a1');
});

test('a reverted adjustment and no rows show nothing', () => {
	assert.equal(latestAdjustment([row({ reverted_at: new Date(NOW).toISOString() })], NOW), null);
	assert.equal(latestAdjustment([], NOW), null);
});

test('web only: an adjustment whose date does not read shows nothing', () => {
	assert.equal(latestAdjustment([row({ created_at: 'yesterday' })], NOW), null);
});

test('a newest adjustment this build cannot read hides the card, not an older one', () => {
	const rows = [
		row({ id: 'old', created_at: new Date(NOW - 3 * DAY).toISOString() }),
		row({ id: 'new', created_at: new Date(NOW - DAY).toISOString(), trigger: 'weather' }),
	];
	assert.equal(latestAdjustment(rows, NOW), null);
	assert.equal(latestAdjustment([row({ changes: [] })], NOW), null);
});

test('the stored change count is kept beside the readable lines', () => {
	const same = state('2026-03-19', 'easy', 5000);
	const changes = [
		change('w1', state('2026-03-19', 'tempo', 8000), state('2026-03-21', 'tempo', 8000)),
		'unreadable',
		change('w2', same, { ...same }),
	];
	const view = latestAdjustment([row({ changes })], NOW);
	assert.equal(view?.lines.length, 1);
	assert.equal(view?.changeCount, 3);
});

test('an adjustment covers the missed prompt for 7 days', () => {
	const fresh = latestAdjustment([row({ created_at: new Date(NOW - 6 * DAY).toISOString() })], NOW);
	const edge = latestAdjustment([row({ created_at: new Date(NOW - 7 * DAY).toISOString() })], NOW);
	const older = latestAdjustment([row({ created_at: new Date(NOW - 8 * DAY).toISOString() })], NOW);
	assert.equal(adjustmentCoversRecentMiss(fresh, NOW), true);
	assert.ok(edge);
	assert.equal(adjustmentCoversRecentMiss(edge, NOW), false);
	assert.ok(older);
	assert.equal(adjustmentCoversRecentMiss(older, NOW), false);
	assert.equal(adjustmentCoversRecentMiss(null, NOW), false);
});

test('an occurrence already adjusted is handled, reverted or not', () => {
	const rows = [row({ occurrence_key: 'k1', reverted_at: new Date(NOW).toISOString() }), row({ occurrence_key: 'k2' })];
	assert.equal(occurrenceHandled(rows, 'k1'), true);
	assert.equal(occurrenceHandled(rows, 'k2'), true);
	assert.equal(occurrenceHandled(rows, 'k3'), false);
});

test('each server refusal maps to its own state', () => {
	assert.equal(adjustErrorKind({ code: 'PADJ1', message: 'pro_required' }), 'pro_required');
	assert.equal(adjustErrorKind({ code: 'PADJ3', message: 'stale' }), 'stale');
	assert.equal(adjustErrorKind({ code: '22023' }), 'refused');
	assert.equal(adjustErrorKind({ code: '42501' }), 'refused');
});

test('a network failure and anything unknown is a plain failure', () => {
	assert.equal(adjustErrorKind(new TypeError('Failed to fetch')), 'failed');
	assert.equal(adjustErrorKind({ code: '57014' }), 'failed');
	assert.equal(adjustErrorKind(null), 'failed');
	assert.equal(adjustErrorKind('PADJ1'), 'failed');
});

test('a rule or ownership refusal is told from other failures', () => {
	assert.equal(adjustErrorKind({ code: '22023' }), 'refused');
	assert.equal(adjustErrorKind({ code: '42501' }), 'refused');
	for (const code of ['57014', 'PADJ1', null]) assert.notEqual(adjustErrorKind({ code }), 'refused');
});

test('the message alone never decides: a Pro refusal is read from the code', () => {
	assert.equal(adjustErrorKind({ message: 'pro_required' }), 'failed');
});

test("the engine's own key for a reverted adjustment still counts as handled", () => {
	const key = autoAdjustKey('plan-1', 'missed_long_run', 2);
	assert.equal(key, 'missed_long_run:plan-1:w2');
	const rows = [row({ occurrence_key: key, reverted_at: new Date(NOW).toISOString() })];
	assert.equal(occurrenceHandled(rows, key), true);
	assert.equal(occurrenceHandled(rows, autoAdjustKey('plan-1', 'missed_long_run', 3)), false);
	assert.equal(occurrenceHandled(rows, autoAdjustKey('plan-1', 'missed_session', 2)), false);
});

const PREF = { plan_id: 'plan-1', from: '2026-03-01', until: '2026-03-12', answer: 'kept' };

test('a break the runner kept the plan through is the pause', () => {
	assert.deepEqual(
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: PREF, resumed: null }),
		{ fromIso: '2026-03-01', untilIso: '2026-03-12' },
	);
});

test('no pause is passed while the break offer shows or loads', () => {
	const resumed = { planId: 'plan-1', fromIso: '2026-03-01', untilIso: '2026-03-12' };
	assert.equal(pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: false, dismissedPref: PREF, resumed }), null);
});

test('a resume outranks an older answered break', () => {
	const resumed = { planId: 'plan-1', fromIso: '2026-03-14', untilIso: '2026-03-20' };
	assert.deepEqual(
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: PREF, resumed }),
		{ fromIso: '2026-03-14', untilIso: '2026-03-20' },
	);
});

test('a break kept after the resume outranks it, and the resume wins a tie', () => {
	const older = { planId: 'plan-1', fromIso: '2026-02-01', untilIso: '2026-02-20' };
	assert.deepEqual(
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: PREF, resumed: older }),
		{ fromIso: '2026-03-01', untilIso: '2026-03-12' },
	);
	const sameDay = { planId: 'plan-1', fromIso: '2026-03-05', untilIso: '2026-03-12' };
	assert.deepEqual(
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: PREF, resumed: sameDay }),
		{ fromIso: '2026-03-05', untilIso: '2026-03-12' },
	);
});

test('a resume that reads wrong leaves the kept break as the pause', () => {
	const backwards = { planId: 'plan-1', fromIso: '2026-03-20', untilIso: '2026-03-14' };
	assert.deepEqual(
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: PREF, resumed: backwards }),
		{ fromIso: '2026-03-01', untilIso: '2026-03-12' },
	);
});

const utcDay = (at: Date) => at.toISOString().slice(0, 10);

test('the plan row gives the pause it was last resumed from, on any device', () => {
	const plan = {
		id: 'plan-1',
		last_pause_started_at: '2026-03-01T09:00:00Z',
		last_pause_ended_at: '2026-03-12T18:30:00Z',
	};
	const stored = storedPause(plan, utcDay);
	assert.deepEqual(stored, { planId: 'plan-1', fromIso: '2026-03-01', untilIso: '2026-03-12' });
	assert.deepEqual(storedPause({ ...plan, last_pause_ended_at: '2026-03-01T17:00:00Z' }, utcDay), {
		planId: 'plan-1',
		fromIso: '2026-03-01',
		untilIso: '2026-03-01',
	});
	assert.deepEqual(
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: null, resumed: stored }),
		{ fromIso: '2026-03-01', untilIso: '2026-03-12' },
	);
});

test("the stored pause is read in the runner's own days", () => {
	const plan = {
		id: 'plan-1',
		last_pause_started_at: '2026-03-01T03:00:00Z',
		last_pause_ended_at: '2026-03-12T03:00:00Z',
	};
	const fiveHoursWest = (at: Date) => utcDay(new Date(at.getTime() - 5 * 3_600_000));
	assert.deepEqual(storedPause(plan, fiveHoursWest), {
		planId: 'plan-1',
		fromIso: '2026-02-28',
		untilIso: '2026-03-11',
	});
});

test('a plan never resumed, or one whose dates do not read, has no stored pause', () => {
	const at = '2026-03-12T18:30:00Z';
	for (const [from, until] of [
		[null, null],
		[null, at],
		[at, null],
		['soon', at],
		[at, 'later'],
		[at, '2026-03-01T09:00:00Z'],
	] as const) {
		assert.equal(
			storedPause({ id: 'plan-1', last_pause_started_at: from, last_pause_ended_at: until }, utcDay),
			null,
		);
	}
});

test("another plan's break is not this plan's pause", () => {
	assert.equal(
		pauseUnderWay({
			planId: 'plan-1',
			breakOfferQuiet: true,
			dismissedPref: { ...PREF, plan_id: 'plan-2' },
			resumed: null,
		}),
		null,
	);
});

test("web only: another plan's resume is not this plan's pause", () => {
	const resumed = { planId: 'plan-2', fromIso: '2026-03-14', untilIso: '2026-03-20' };
	assert.equal(pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: null, resumed }), null);
	assert.deepEqual(
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: PREF, resumed }),
		{ fromIso: '2026-03-01', untilIso: '2026-03-12' },
	);
});

test('the engine gets the later of the resume and the kept break', () => {
	const resumed = { planId: 'plan-1', fromIso: '2026-03-14', untilIso: '2026-03-20' };
	const kept = { plan_id: 'plan-1', from: '2026-03-01', until: '2026-03-10', answer: 'kept' };
	const pick = (r: typeof resumed | null, k: unknown, quiet = true) =>
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: quiet, dismissedPref: k, resumed: r });
	const resumedWindow = { fromIso: '2026-03-14', untilIso: '2026-03-20' };
	assert.deepEqual(pick(resumed, kept), resumedWindow);
	assert.deepEqual(
		pick({ planId: 'plan-1', fromIso: '2026-03-01', untilIso: '2026-03-10' }, { ...kept, from: '2026-03-14', until: '2026-03-20' }),
		resumedWindow,
		'a break kept after the resume is the later pause',
	);
	assert.deepEqual(pick(resumed, { ...kept, from: '2026-03-16', until: '2026-03-20' }), resumedWindow);
	assert.deepEqual(pick(resumed, null), resumedWindow);
	assert.deepEqual(pick(null, kept), { fromIso: '2026-03-01', untilIso: '2026-03-10' });
	assert.equal(pick(null, null), null);
	assert.equal(pick(resumed, kept, false), null);
});

test('a pause that reads wrong is no pause', () => {
	for (const pref of [null, 'x', [], { ...PREF, from: 'March' }, { ...PREF, until: 12 }, { ...PREF, from: '2026-03-13' }]) {
		assert.equal(pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: pref, resumed: null }), null);
	}
});

test('web only: a preview link opens at once for a free runner or where the plan cannot adjust itself', () => {
	assert.equal(previewLinkAction({ adjustActive: true, pro: false, checked: false, covers: false }), 'open');
	assert.equal(previewLinkAction({ adjustActive: false, pro: true, checked: false, covers: false }), 'open');
});

test("web only: a Pro runner's preview link waits for the check, then yields to the adjustment", () => {
	assert.equal(previewLinkAction({ adjustActive: true, pro: true, checked: false, covers: false }), 'wait');
	assert.equal(previewLinkAction({ adjustActive: true, pro: true, checked: false, covers: true }), 'wait');
	assert.equal(previewLinkAction({ adjustActive: true, pro: true, checked: true, covers: true }), 'plan_only');
	assert.equal(previewLinkAction({ adjustActive: true, pro: true, checked: true, covers: false }), 'open');
});

test('an accepted break change, or a pref from before the mark, is no pause', () => {
	const accepted = { plan_id: 'plan-1', from: '2026-03-01', until: '2026-03-12' };
	assert.equal(breakKeptAsIs(accepted), false);
	assert.equal(breakKeptAsIs({ ...accepted, answer: 'changed' }), false);
	assert.equal(breakKeptAsIs(PREF), true);
	for (const bad of [null, 'kept', ['kept']]) assert.equal(breakKeptAsIs(bad), false);
	assert.equal(pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: accepted, resumed: null }), null);
});

test('a resume is still the pause when the last break was accepted', () => {
	const accepted = { plan_id: 'plan-1', from: '2026-03-01', until: '2026-03-12' };
	const resumed = { planId: 'plan-1', fromIso: '2026-03-14', untilIso: '2026-03-20' };
	assert.deepEqual(
		pauseUnderWay({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: accepted, resumed }),
		{ fromIso: '2026-03-14', untilIso: '2026-03-20' },
	);
});

test('every adjustment row gives the engine its key once, reverted or not', () => {
	const rows = [
		row({ occurrence_key: 'k1' }),
		row({ occurrence_key: 'k2', reverted_at: new Date(NOW).toISOString() }),
		row({ occurrence_key: 'k1' }),
	];
	assert.deepEqual(handledOccurrenceKeys(rows), ['k1', 'k2']);
	assert.deepEqual(handledOccurrenceKeys([]), []);
});

test('a long run an adjustment made longer is stretched, reverted or not', () => {
	const change = (id: string, kind: string, from: number, to: number) => ({
		workout_id: id,
		reason: 'make_up_long',
		before: { scheduled_date: '2026-03-22', kind, target_distance_m: from },
		after: { scheduled_date: '2026-03-22', kind, target_distance_m: to },
	});
	const rows = [
		row({ changes: [change('long-a', 'long', 15000, 17000), change('easy-a', 'easy', 6000, 4000)] }),
		row({ changes: [change('long-b', 'long', 15000, 17000)], reverted_at: '2026-03-20T10:00:00Z' }),
		row({ changes: [change('long-c', 'long', 18000, 16000)] }),
	];
	assert.deepEqual(stretchedLongIds(rows), ['long-a', 'long-b']);
	assert.deepEqual(stretchedLongIds([]), []);
});

test('only workouts whose miss was answered are passed as answered', () => {
	const ids = answeredWorkoutIds([
		{ id: 'w1', missed_ack_at: '2026-03-18T10:00:00Z' },
		{ id: 'w2', missed_ack_at: null },
		{ id: 'w3', missed_ack_at: '2026-03-19T10:00:00Z' },
	]);
	assert.deepEqual(ids, ['w1', 'w3']);
});

test('a revert says whether all, some or none of the workouts went back', () => {
	assert.equal(revertOutcome(2, 2), 'all');
	assert.equal(revertOutcome(3, 2), 'all');
	assert.equal(revertOutcome(1, 2), 'some');
	assert.equal(revertOutcome(0, 2), 'none');
	assert.equal(revertOutcome(0, 0), 'none');
	assert.equal(revertOutcome(Number.NaN, 2), 'none');
});

test('the free line leads with the long run for a make-up, else the earliest change', () => {
	const easy = { workoutId: 'w1', before: { scheduledDate: '2026-03-23', kind: 'easy', targetDistanceM: 6000 }, after: { scheduledDate: '2026-03-23', kind: 'easy', targetDistanceM: 4200 } };
	const long = { workoutId: 'w2', before: { scheduledDate: '2026-03-28', kind: 'long', targetDistanceM: 12000 }, after: { scheduledDate: '2026-03-28', kind: 'long', targetDistanceM: 13800 } };
	assert.deepEqual(headlineChange('missed_long_run', [easy, long]), { line: long, others: 1 });
	assert.deepEqual(headlineChange('missed_days', [easy, long]), { line: easy, others: 1 });
	assert.deepEqual(headlineChange('missed_session', [easy]), { line: easy, others: 0 });
	assert.equal(headlineChange('missed_session', []), null);
});

test('web only: an occurrence is applied once in a visit', () => {
	const attempts = createApplyAttempts();
	assert.equal(attempts.mayApply('k'), true);
	attempts.begin('k');
	assert.equal(attempts.mayApply('k'), false);
	assert.equal(attempts.mayApply('other'), true);
});

test('web only: a stale refusal frees the occurrence for a bounded retry', () => {
	const attempts = createApplyAttempts();
	attempts.begin('k');
	for (let i = 0; i < STALE_RETRIES; i++) {
		assert.equal(attempts.stale('k'), true);
		assert.equal(attempts.mayApply('k'), true, 'freed before the plan is read again, so a re-run retries');
		attempts.begin('k');
	}
	assert.equal(attempts.stale('k'), false);
	assert.equal(attempts.mayApply('k'), false);
});

test('web only: a failed request frees the occurrence for Try again, as often as asked', () => {
	const attempts = createApplyAttempts();
	for (let i = 0; i < 3; i++) {
		attempts.begin('k');
		attempts.failed('k');
		assert.equal(attempts.mayApply('k'), true);
	}
});

test('stored distances written as 2 dp numerics read as numbers', () => {
	const lines = storedAdjustmentLines([
		change('w1', state('2026-03-19', 'easy', 6000.0), state('2026-03-19', 'easy', 4200.5)),
	]);
	assert.equal(lines[0].before.targetDistanceM, 6000);
	assert.equal(lines[0].after.targetDistanceM, 4200.5);
});

/// A plan of three sessions a week from `startIso`, whose first day is a
/// rest day, read on its first day unless `todayIso` says otherwise.
function startedOver(startIso: string, over: Partial<PlanStart> = {}): PlanStart {
	const day = (n: number) => shiftIsoDate(startIso, n);
	return { startIso, todayIso: startIso, trainingDaysIso: [day(5), day(1), day(3), day(8)], ...over };
}

type Window = { fromIso: string; untilIso: string };
const fromResume = (w: Window, plan: PlanStart) =>
	autoAdjustPause({ planId: 'plan-1', breakOfferQuiet: true, dismissedPref: null, resumed: { planId: 'plan-1', ...w }, plan });
const fromKept = (w: Window, plan: PlanStart) =>
	autoAdjustPause({
		planId: 'plan-1',
		breakOfferQuiet: true,
		dismissedPref: { plan_id: 'plan-1', from: w.fromIso, until: w.untilIso, answer: 'kept' },
		resumed: null,
		plan,
	});

const DAYS_28 = { fromIso: '2026-02-01', untilIso: '2026-03-01' };
const DAYS_27 = { fromIso: '2026-02-02', untilIso: '2026-03-01' };

test('a plan started over after 28 days away is back on its first session', () => {
	for (const startIso of ['2026-03-01', '2026-03-09', '2026-04-20']) {
		const back = { fromIso: '2026-02-01', untilIso: shiftIsoDate(startIso, 1) };
		assert.deepEqual(fromResume(DAYS_28, startedOver(startIso)), back, startIso);
	}
});

test('a kept break counts for a plan under way, and through the plan row once it is started over', () => {
	for (const kept of [DAYS_27, DAYS_28]) assert.equal(fromKept(kept, startedOver('2026-03-01')), null);
	assert.deepEqual(fromKept(DAYS_27, startedOver('2026-02-28')), DAYS_27);
	assert.deepEqual(fromKept(DAYS_28, startedOver('2026-02-28')), DAYS_28);
});

test('a resume the plan row still holds is kept as it is under 28 days', () => {
	assert.deepEqual(fromResume(DAYS_27, startedOver('2026-03-01')), DAYS_27);
	assert.deepEqual(fromResume(DAYS_28, startedOver('2026-02-28')), DAYS_28);
});

test('the return after a start weeks away waits for the week before its first session', () => {
	const read = (todayIso: string) => fromResume(DAYS_28, startedOver('2026-03-30', { todayIso }));
	assert.equal(read('2026-03-23'), null);
	assert.deepEqual(read('2026-03-24'), { fromIso: '2026-02-01', untilIso: '2026-03-31' });
	assert.deepEqual(read('2026-04-02'), read('2026-03-24'));
});

test('the server is asked about a pause while its week back is ahead or under way', () => {
	assert.equal(pauseInReach(null, '2026-03-01'), false);
	assert.equal(pauseInReach(DAYS_28, '2026-02-20'), true);
	assert.equal(pauseInReach(DAYS_28, '2026-03-07'), true);
	assert.equal(pauseInReach(DAYS_28, '2026-03-08'), false);
});

test('a resume and a kept break of one layoff give a plan started over one return', () => {
	const pause = autoAdjustPause({
		planId: 'plan-1',
		breakOfferQuiet: true,
		dismissedPref: { plan_id: 'plan-1', from: '2026-01-30', until: '2026-03-03', answer: 'kept' },
		resumed: { planId: 'plan-1', ...DAYS_28 },
		plan: startedOver('2026-03-09'),
	});
	assert.deepEqual(pause, { fromIso: '2026-02-01', untilIso: '2026-03-10' });
});

test('a plan started over with no session left has nothing to ease', () => {
	assert.equal(fromResume(DAYS_28, startedOver('2026-03-09', { trainingDaysIso: ['2026-03-02'] })), null);
});

test('a spent layoff does not cancel a break kept since', async () => {
	const plan = startedOver('2026-03-01');
	const kept = { plan_id: 'p1', from: '2026-06-01', until: '2026-06-10', answer: 'kept' };
	const choose = (resumed: typeof DAYS_28 | null) =>
		autoAdjustPause({
			planId: 'p1',
			breakOfferQuiet: true,
			dismissedPref: kept,
			resumed: resumed && { planId: 'p1', ...resumed },
			plan: { ...plan, todayIso: '2026-06-10' },
		});
	const back = await returnForEngine({
		pause: choose(DAYS_28),
		pauseIfSpent: choose(null),
		todayIso: '2026-06-10',
		ask: async () => ({ spent: true, easedIds: ['w1'] }),
		onError: (e) => assert.fail(String(e)),
	});
	assert.deepEqual(back, {
		pause: { fromIso: '2026-06-01', untilIso: '2026-06-10' },
		easeReturn: true,
		easedIds: ['w1'],
	});
});

test('a server that does not answer stops the easing and nothing else', async () => {
	const errors: unknown[] = [];
	const ask = () => Promise.reject(new Error('not deployed'));
	const input = { pause: DAYS_28, pauseIfSpent: null, ask, onError: (e: unknown) => void errors.push(e) };
	assert.deepEqual(await returnForEngine({ ...input, todayIso: '2026-03-01' }), {
		pause: DAYS_28,
		easeReturn: false,
		easedIds: [],
	});
	assert.equal(errors.length, 1);
	assert.deepEqual(await returnForEngine({ ...input, todayIso: '2026-03-08' }), {
		pause: DAYS_28,
		easeReturn: true,
		easedIds: [],
	});
	assert.equal(errors.length, 1, 'a pause out of reach is not asked about');
});
