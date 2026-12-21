import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parsePlanDraftStart, planDraftReasons, planDraftRefusal, planDraftSummary } from './plan_draft_start.ts';

test('the summary counts weeks and planned distance, rest days and bad sizes left out', () => {
	const s = planDraftSummary(
		{ name: '10K build', goal_event: 'distance_10k', goal_distance_m: 10_000, start_date: '2028-03-16', end_date: '2028-04-12', days_per_week: 3 },
		[
			{
				week_index: 0,
				target_volume_m: 20_000,
				workouts: [
					{ kind: 'easy', target_distance_m: 6_000 },
					{ kind: 'rest', target_distance_m: 5_000 },
					{ kind: 'tempo', target_distance_m: -3 },
				],
			},
			{ week_index: 1, target_volume_m: 22_000, workouts: [] },
			'junk',
		],
	);
	assert.deepEqual(s, {
		name: '10K build',
		goalEvent: 'distance_10k',
		goalDistanceM: 10_000,
		startDate: '2028-03-16',
		endDate: '2028-04-12',
		weeks: 2,
		daysPerWeek: 3,
		totalM: 28_000,
	});
	assert.deepEqual(planDraftSummary(null, null), {
		name: '',
		goalEvent: null,
		goalDistanceM: null,
		startDate: null,
		endDate: null,
		weeks: 0,
		daysPerWeek: 0,
		totalM: 0,
	});
});

test('every reason the grader gives is read, and an unknown one is other', () => {
	assert.deepEqual(
		planDraftReasons([
			{ code: 'week_load_elevated', level: 'confirm', week: 3, week_start: '2028-03-30' },
			{ code: 'hard_days_adjacent', level: 'confirm', dates: ['2028-03-17', '2028-03-18'] },
			{ code: 'history_too_short', level: 'unknown' },
			{ code: 'more_near_race', level: 'confirm', date: '2028-04-10' },
			{ code: 'race_dropped', level: 'confirm', date: '2028-04-12' },
			{ code: 'race_moved', level: 'confirm', from: '2028-04-12', to: '2028-04-13' },
			{ code: 'replaces_plan', level: 'confirm', plan_id: 'p1', name: 'Spring 5K' },
			{ code: 'trims_plan', level: 'confirm', plan_id: 'p2', name: 'Base', ends_on: '2028-03-15' },
			{ code: 'something_new', level: 'confirm' },
			{ code: 'race_moved', level: 'confirm', from: 'x' },
			null,
		]),
		[
			{ code: 'week_load_elevated', week: 3 },
			{ code: 'hard_days_adjacent', first: '2028-03-17', second: '2028-03-18' },
			{ code: 'history_too_short' },
			{ code: 'more_near_race', date: '2028-04-10' },
			{ code: 'race_dropped', date: '2028-04-12' },
			{ code: 'race_moved', from: '2028-04-12', to: '2028-04-13' },
			{ code: 'replaces_plan', name: 'Spring 5K' },
			{ code: 'trims_plan', name: 'Base', endsOn: '2028-03-15' },
			{ code: 'other' },
			{ code: 'other' },
		],
	);
	assert.deepEqual(planDraftReasons('nope'), []);
});

test('each start refusal maps to its reason, and other failures to none', () => {
	assert.equal(planDraftRefusal('PLND1', 'expired'), 'expired');
	assert.equal(planDraftRefusal('PLND1', 'not_open'), 'gone');
	assert.equal(planDraftRefusal('PLND1', 'not_found'), 'gone');
	assert.equal(planDraftRefusal('PLND1', 'plan_changed'), 'planChanged');
	assert.equal(planDraftRefusal('PLND1', 'regraded'), 'regraded');
	assert.equal(planDraftRefusal('PLND1', 'needs_yes'), 'needsYes');
	assert.equal(planDraftRefusal('PLND1', 'new_key'), null);
	assert.equal(planDraftRefusal('42501', 'expired'), null);
});

test('the start answer is read strictly', () => {
	assert.deepEqual(parsePlanDraftStart({ outcome: 'started', plan_id: 'p9', replaced: [], repeated: false }), {
		outcome: 'started',
		planId: 'p9',
	});
	assert.deepEqual(parsePlanDraftStart({ outcome: 'sent_to_coach', plan_id: null }), {
		outcome: 'sent_to_coach',
		planId: null,
	});
	assert.equal(parsePlanDraftStart({ outcome: 'saved' }), null);
	assert.equal(parsePlanDraftStart(null), null);
});
