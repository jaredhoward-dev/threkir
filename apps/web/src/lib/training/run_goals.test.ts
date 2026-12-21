import { test } from 'node:test';
import assert from 'node:assert/strict';

import { applyPrefsChanges } from '../settings/settings_cache';
import type { JsonObject } from '../types';
import type { RunGoal } from './goals';
import {
	RUN_GOALS_KEY,
	WEEKLY_GOAL_ID,
	goalFromEntry,
	goalMigrationChanges,
	goalRemoveChanges,
	goalSaveChanges,
	goalsFromBag,
} from './run_goals';

const save = (bag: JsonObject, g: RunGoal) => applyPrefsChanges(bag, goalSaveChanges(g, 'fresh'));

test('the stored keys', () => {
	assert.equal(RUN_GOALS_KEY, 'run_goals');
	assert.equal(WEEKLY_GOAL_ID, 'weekly');
});

test('goalsFromBag — the weekly distance goal comes from its one setting', () => {
	assert.deepEqual(goalsFromBag({ weekly_mileage_goal_m: 40000 }), [
		{ id: 'weekly', period: 'week', distanceMetres: 40000 },
	]);
	assert.deepEqual(goalsFromBag({}), []);
	assert.deepEqual(goalsFromBag({ weekly_mileage_goal_m: 0 }), []);
});

test('goalsFromBag — the weekly entry adds its other targets and never a distance', () => {
	const bag = {
		weekly_mileage_goal_m: 40000,
		run_goals: { weekly: { period: 'month', title: 'Base', run_count: 5, distance_m: 99 } },
	};
	assert.deepEqual(goalsFromBag(bag), [
		{ id: 'weekly', period: 'week', title: 'Base', distanceMetres: 40000, runCount: 5 },
	]);
	assert.deepEqual(goalsFromBag({ run_goals: bag.run_goals }), [
		{ id: 'weekly', period: 'week', title: 'Base', runCount: 5 },
	]);
});

test('goalsFromBag — one order on every device: weekly distance, weeks, months, by id', () => {
	const bag = {
		run_goals: {
			b: { period: 'month', time_s: 36000 },
			z: { period: 'week', pace_s_per_km: 300 },
			a: { period: 'month', run_count: 12 },
		},
		weekly_mileage_goal_m: 30000,
	};
	assert.deepEqual(
		goalsFromBag(bag).map((g) => g.id),
		['weekly', 'z', 'a', 'b'],
	);
});

test('goalFromEntry — anything that is not a goal is skipped', () => {
	for (const bad of [null, 5, [], {}, { period: 'year', run_count: 1 }, { period: 'week' }]) {
		assert.equal(goalFromEntry('x', bad), null);
	}
	assert.equal(goalFromEntry('x', { period: 'week', run_count: -1, time_s: '60' }), null);
	assert.deepEqual(goalsFromBag({ run_goals: ['not a map'] }), []);
});

test('goalSaveChanges — the first weekly distance becomes the weekly distance goal', () => {
	const bag = save({}, { id: 'g1', period: 'week', distanceMetres: 30000.4, runCount: 4, title: 'Base' });
	assert.deepEqual(bag, {
		weekly_mileage_goal_m: 30000,
		run_goals: { weekly: { period: 'week', title: 'Base', run_count: 4 } },
	});
});

test('goalSaveChanges — a second weekly distance is a goal of its own', () => {
	const bag = save({ weekly_mileage_goal_m: 30000 }, { id: 'g2', period: 'week', distanceMetres: 45000 });
	assert.deepEqual(bag, {
		weekly_mileage_goal_m: 30000,
		run_goals: { g2: { period: 'week', distance_m: 45000 } },
	});
});

test('goalSaveChanges — a change names only its own goal', () => {
	assert.deepEqual(
		goalSaveChanges({ id: 'g2', period: 'month', timeSeconds: 7200 }, 'fresh'),
		{ run_goals: { g2: { period: 'month', time_s: 7200 } } },
	);
});

test('goalSaveChanges — editing the weekly distance goal writes the one setting', () => {
	const bag = save(
		{ weekly_mileage_goal_m: 30000, run_goals: { weekly: { period: 'week', run_count: 4 } } },
		{ id: 'weekly', period: 'week', distanceMetres: 35000 },
	);
	assert.deepEqual(bag, { weekly_mileage_goal_m: 35000, run_goals: {} });
});

test('goalSaveChanges — the weekly distance goal turned into another kind moves out', () => {
	const bag = save({ weekly_mileage_goal_m: 30000 }, { id: 'weekly', period: 'month', distanceMetres: 120000 });
	assert.deepEqual(bag, { run_goals: { fresh: { period: 'month', distance_m: 120000 } } });
});

test('goalSaveChanges — a new weekly distance keeps the targets a cleared one left', () => {
	const bag = save(
		{ run_goals: { weekly: { period: 'week', run_count: 4 } } },
		{ id: 'g1', period: 'week', distanceMetres: 20000 },
	);
	assert.deepEqual(bag, {
		weekly_mileage_goal_m: 20000,
		run_goals: { fresh: { period: 'week', run_count: 4 } },
	});
});

test('goalSaveChanges — whether a weekly goal is set is the server\'s call, not this copy\'s', () => {
	const g: RunGoal = { id: 'g1', period: 'week', distanceMetres: 30000 };
	const changes = goalSaveChanges(g, 'fresh');
	assert.deepEqual(Object.keys(changes), ['new_weekly_goal']);
	// The same change over a bag another device has since filled keeps both.
	assert.deepEqual(applyPrefsChanges({ weekly_mileage_goal_m: 45000 }, changes), {
		weekly_mileage_goal_m: 45000,
		run_goals: { g1: { period: 'week', distance_m: 30000 } },
	});
});

test('goalSaveChanges — a goal with no target is removed', () => {
	assert.deepEqual(save({ run_goals: { g: { period: 'week', run_count: 4 } } }, { id: 'g', period: 'week' }), {
		run_goals: {},
	});
});

test('goalRemoveChanges — the weekly distance goal clears both settings', () => {
	assert.deepEqual(
		applyPrefsChanges(
			{ weekly_mileage_goal_m: 1, run_goals: { weekly: { period: 'week', run_count: 4 }, x: 1 } },
			goalRemoveChanges('weekly'),
		),
		{ run_goals: { x: 1 } },
	);
});

test('goalMigrationChanges — an unset weekly goal is filled, the rest keep their ids', () => {
	assert.deepEqual(
		applyPrefsChanges(
			{},
			goalMigrationChanges(
				[
					{ id: 'a', period: 'week', distanceMetres: 30000, runCount: 4 },
					{ id: 'b', period: 'month', timeSeconds: 36000 },
				],
				{},
				{ weeklyIsCopy: true },
			)!,
		),
		{
			weekly_mileage_goal_m: 30000,
			run_goals: {
				weekly: { period: 'week', run_count: 4 },
				b: { period: 'month', time_s: 36000 },
			},
		},
	);
});

test('goalMigrationChanges — a copy of a figure cleared elsewhere since stays cleared', () => {
	const local: RunGoal[] = [
		{ id: 'a', period: 'week', distanceMetres: 30000 },
		{ id: 'b', period: 'month', runCount: 12 },
	];
	assert.deepEqual(goalMigrationChanges(local, {}, { weeklyIsCopy: true, weeklyLastSeen: 30000 }), {
		run_goals: { b: { period: 'month', run_count: 12 } },
	});
});

test('goalMigrationChanges — the server figure wins over a stale copy, whose other targets stay', () => {
	const bag = { weekly_mileage_goal_m: 50000 };
	const local: RunGoal[] = [{ id: 'a', period: 'week', distanceMetres: 30000, runCount: 4 }];
	assert.deepEqual(goalMigrationChanges(local, bag, { weeklyIsCopy: true }), {
		run_goals: { weekly: { period: 'week', run_count: 4 } },
	});
	assert.equal(
		goalMigrationChanges([{ id: 'a', period: 'week', distanceMetres: 30000 }], bag, { weeklyIsCopy: true }),
		null,
	);
});

test('goalMigrationChanges — a figure that was never a copy is kept beside the server one', () => {
	assert.deepEqual(
		goalMigrationChanges(
			[{ id: 'a', period: 'week', distanceMetres: 30000 }],
			{ weekly_mileage_goal_m: 50000 },
			{ weeklyIsCopy: false },
		),
		{ run_goals: { a: { period: 'week', distance_m: 30000 } } },
	);
});

test('goalMigrationChanges — a second weekly distance is never mistaken for the copy', () => {
	assert.deepEqual(
		goalMigrationChanges(
			[
				{ id: 'a', period: 'week', distanceMetres: 50000 },
				{ id: 'b', period: 'week', distanceMetres: 70000 },
			],
			{ weekly_mileage_goal_m: 50000 },
			{ weeklyIsCopy: true },
		),
		{ run_goals: { b: { period: 'week', distance_m: 70000 } } },
	);
});

test('goalMigrationChanges — a goal the server holds, by id or by targets, is left alone', () => {
	const bag = {
		run_goals: { a: { period: 'month', run_count: 20 }, web: { period: 'month', time_s: 36000 } },
	};
	assert.equal(
		goalMigrationChanges(
			[
				{ id: 'a', period: 'month', runCount: 12 },
				{ id: 'phone', period: 'month', timeSeconds: 36000 },
				{ id: 'empty', period: 'week' },
			],
			bag,
			{ weeklyIsCopy: true },
		),
		null,
	);
});
