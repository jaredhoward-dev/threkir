import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
	runCalories,
	gymCalories,
	exerciseCaloriesForDay,
	KCAL_PER_KG_PER_KM,
	GYM_MET,
	SESSION_DEFAULT_MET,
	gymWorkoutMet,
	sessionDisciplineMet,
} from './exercise_calories';

test('runCalories: 70 kg over 10 km ≈ 1.036·70·10', () => {
	assert.ok(Math.abs(runCalories(10000, 70) - KCAL_PER_KG_PER_KM * 70 * 10) < 1e-9);
});

test('runCalories: scales linearly with distance', () => {
	assert.ok(Math.abs(runCalories(5000, 70) - runCalories(10000, 70) / 2) < 1e-9);
});

test('runCalories: missing or non-physical inputs → 0', () => {
	assert.equal(runCalories(null, 70), 0);
	assert.equal(runCalories(10000, null), 0);
	assert.equal(runCalories(0, 70), 0);
	assert.equal(runCalories(10000, 0), 0);
	assert.equal(runCalories(-100, 70), 0);
	assert.equal(runCalories(10000, -5), 0);
});

test('gymCalories: 70 kg for 1 h ≈ MET·70·1', () => {
	assert.ok(Math.abs(gymCalories(3600, 70) - GYM_MET * 70) < 1e-9);
});

test('gymCalories: half the duration → half the burn', () => {
	assert.ok(Math.abs(gymCalories(1800, 70) - gymCalories(3600, 70) / 2) < 1e-9);
});

test('gymCalories: missing or non-physical inputs → 0', () => {
	assert.equal(gymCalories(null, 70), 0);
	assert.equal(gymCalories(3600, null), 0);
	assert.equal(gymCalories(0, 70), 0);
	assert.equal(gymCalories(3600, 0), 0);
});

test('exerciseCaloriesForDay: sums runs + gym, rounded once', () => {
	const total = exerciseCaloriesForDay({
		runs: [{ distanceM: 10000 }, { distanceM: 5000 }],
		gymSessions: [{ durationS: 3600 }],
		weightKg: 70,
	});
	const expected = Math.round(
		KCAL_PER_KG_PER_KM * 70 * 10 + KCAL_PER_KG_PER_KM * 70 * 5 + GYM_MET * 70,
	);
	assert.equal(total, expected);
});

test('exerciseCaloriesForDay: unknown bodyweight → 0', () => {
	assert.equal(
		exerciseCaloriesForDay({
			runs: [{ distanceM: 10000 }],
			gymSessions: [{ durationS: 3600 }],
			weightKg: null,
		}),
		0,
	);
});

test('exerciseCaloriesForDay: no activities → 0', () => {
	assert.equal(exerciseCaloriesForDay({ runs: [], gymSessions: [], weightKg: 70 }), 0);
});

test('exerciseCaloriesForDay: ignores rows missing their metric', () => {
	assert.equal(
		exerciseCaloriesForDay({
			runs: [{ distanceM: null }],
			gymSessions: [{ durationS: null }],
			weightKg: 70,
		}),
		0,
	);
});

test('sessionDisciplineMet: each family maps to its Compendium MET', () => {
	assert.equal(sessionDisciplineMet('Hatha Yoga'), 2.3);
	assert.equal(sessionDisciplineMet('Vinyasa flow'), 2.7);
	assert.equal(sessionDisciplineMet('Power yoga'), 4.0);
	assert.equal(sessionDisciplineMet('Hot yoga'), 3.0);
	assert.equal(sessionDisciplineMet('Reformer Pilates'), 2.8);
	assert.equal(sessionDisciplineMet('Tai chi'), 3.3);
	assert.equal(sessionDisciplineMet('Stretching'), 2.3);
	assert.equal(sessionDisciplineMet('HIIT circuit'), 5.0);
	assert.equal(sessionDisciplineMet('ヨガ'), 2.3);
	assert.equal(sessionDisciplineMet('Étirements'), 2.3);
});

test('sessionDisciplineMet: a decomposed or unaccented label matches its keyword', () => {
	assert.equal(sessionDisciplineMet('E\u0301tirement'), 2.3);
	assert.equal(sessionDisciplineMet('e\u0301tirement doux'), 2.3);
	assert.equal(sessionDisciplineMet('Etirement'), 2.3);
	assert.equal(sessionDisciplineMet('Entrai\u0302nement de forc\u0327a'), 5.0);
	assert.equal(sessionDisciplineMet('\u30d2\u309a\u30e9\u30c6\u30a3\u30b9'), 2.8);
});

test('sessionDisciplineMet: a mixed label takes the first family, the lower one', () => {
	assert.equal(sessionDisciplineMet('Strength & Mobility'), 2.3);
});

test('sessionDisciplineMet: blank, missing or unknown → the session default', () => {
	assert.equal(sessionDisciplineMet(null), SESSION_DEFAULT_MET);
	assert.equal(sessionDisciplineMet(undefined), SESSION_DEFAULT_MET);
	assert.equal(sessionDisciplineMet('   '), SESSION_DEFAULT_MET);
	assert.equal(sessionDisciplineMet('Barre'), SESSION_DEFAULT_MET);
});

test('gymWorkoutMet: a lifting workout is resistance training', () => {
	assert.equal(gymWorkoutMet(null), GYM_MET);
	assert.equal(gymWorkoutMet(undefined), GYM_MET);
	assert.equal(gymWorkoutMet({}), GYM_MET);
	assert.equal(gymWorkoutMet({ routine_id: 'r1' }), GYM_MET);
	assert.equal(gymWorkoutMet({ session_plan_id: '' }), GYM_MET);
	assert.equal(gymWorkoutMet({ session_plan_id: 7 }), GYM_MET);
	assert.equal(gymWorkoutMet({ session_discipline: 'Yoga' }), GYM_MET);
});

test('gymWorkoutMet: a session takes its discipline, an old one the default', () => {
	assert.equal(gymWorkoutMet({ session_plan_id: 'p1', session_discipline: 'Yoga' }), 2.3);
	assert.equal(gymWorkoutMet({ session_plan_id: 'p1' }), SESSION_DEFAULT_MET);
	assert.equal(gymWorkoutMet({ session_plan_id: 'p1', session_discipline: 3 }), SESSION_DEFAULT_MET);
});

test('exerciseCaloriesForDay: a yoga session is charged at its own MET', () => {
	const total = exerciseCaloriesForDay({
		runs: [],
		gymSessions: [
			{ durationS: 3600, metadata: { session_plan_id: 'p1', session_discipline: 'Yoga' } },
			{ durationS: 3600, metadata: { routine_id: 'r1' } },
		],
		weightKg: 70,
	});
	assert.equal(total, Math.round(2.3 * 70 + GYM_MET * 70));
});
