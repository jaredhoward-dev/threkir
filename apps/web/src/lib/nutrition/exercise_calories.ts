/**
 * Exercise-calorie estimator — energy burned by a run or a gym session, for
 * the dynamic-TDEE "base + exercise" nutrition goal (decisions §63 amendment,
 * multi_modal.md § Nutrition).
 *
 * Pure functions, no Supabase / auth. TS↔Dart parity pair with
 * `apps/mobile_android/lib/exercise_calories.dart` — keep the algorithm,
 * constants, edge cases, and test counts in lockstep.
 *
 * Heuristics, deliberately simple + conservative — a default that nudges the
 * day's goal, not a lab measurement:
 *
 * - **Running:** gross energy ≈ 1.036 kcal per kg of bodyweight per km — the
 *   widely-cited, roughly pace-independent flat cost of running. Needs
 *   distance + bodyweight; returns 0 when either is missing.
 * - **Gym:** MET model, kcal = MET · kg · hours. Needs session duration +
 *   bodyweight. A lifting session is resistance training, 5.0 MET (2024 Adult
 *   Compendium 02052 / 02061). A follow-along session (a gym workout whose
 *   metadata names a `session_plan_id`) takes its MET from the plan's
 *   discipline through `sessionDisciplineMet`, since yoga, Pilates and
 *   stretching burn half of that or less (decisions § 3047).
 *
 * Gross (not net of resting metabolism) by design: the daily base TDEE is a
 * conservative *non-exercise* baseline, so adding gross workout energy keeps a
 * hard training day from being under-fuelled. All functions return whole kcal
 * (or an unrounded per-activity figure that the day aggregate rounds once).
 */

import { normaliseExerciseName } from '../gym/gym_prs';
import { fold } from '../segments/catalogue_browse';

/// Gross running energy cost, kcal per kg of bodyweight per km.
export const KCAL_PER_KG_PER_KM = 1.036;
/// MET for resistance training (2024 Adult Compendium 02052, and 02061 for a
/// gym visit in general).
export const GYM_MET = 5.0;

/// MET for a follow-along session whose discipline is unknown, blank or
/// matches no rule below: 2024 Adult Compendium 02030, calisthenics, light or
/// moderate effort, general. Above the yoga and stretching codes and below
/// resistance training, so an unlabelled session is neither charged as a
/// lifting session nor dropped to the floor.
export const SESSION_DEFAULT_MET = 3.5;

export interface SessionDisciplineRule {
	/// 2024 Adult Compendium activity code the MET comes from.
	code: string;
	met: number;
	/// Lowercase substrings of the free-text discipline label.
	keywords: readonly string[];
}

/// The discipline label is free text, so it is matched by keyword, first rule
/// wins. Specific styles sit above their family (power yoga above yoga), and
/// the low-intensity families sit above the strength family, so a mixed label
/// ("Strength & Mobility") is charged the lower figure rather than the higher.
/// Source: https://pacompendium.com (conditioning exercise 02xxx, sports
/// 15670), checked 2026-12-18.
export const SESSION_DISCIPLINE_RULES: readonly SessionDisciplineRule[] = [
	{ code: '02160', met: 4.0, keywords: ['power yoga', 'ashtanga', 'パワーヨガ'] },
	{ code: '02180', met: 3.5, keywords: ['surya namaskar', 'sun salutation'] },
	{ code: '02155', met: 3.0, keywords: ['hot yoga', 'bikram', 'ホットヨガ'] },
	{ code: '02185', met: 2.7, keywords: ['vinyasa'] },
	{ code: '02175', met: 2.3, keywords: ['yoga', 'ヨガ'] },
	{ code: '02105', met: 2.8, keywords: ['pilates', 'ピラティス'] },
	{ code: '15670', met: 3.3, keywords: ['tai chi', 'taichi', 'tai-chi', 'qigong', 'qi gong', '太極拳', '気功'] },
	{
		code: '02101',
		met: 2.3,
		keywords: [
			'stretch',
			'mobility',
			'flexib',
			'étirement',
			'mobilité',
			'dehn',
			'mobilität',
			'beweglichkeit',
			'estiramiento',
			'movilidad',
			'alongamento',
			'mobilidade',
			'ストレッチ',
		],
	},
	// 02035 is "circuit training, moderate effort", 5.0 in the 2024 table (the
	// 4.3 often quoted is the 2011 figure). Strength (02052), boot camp (02008)
	// and a health-club class (02061) are 5.0 there too; HIIT is 7.0 (02210),
	// held to 5.0 here because a class label cannot tell an interval set from
	// the rest between them, and the goal errs low.
	{
		code: '02035',
		met: 5.0,
		keywords: [
			'hiit',
			'circuit',
			'strength',
			'bootcamp',
			'boot camp',
			'conditioning',
			'kraft',
			'renforcement',
			'musculation',
			'fuerza',
			'força',
			'筋トレ',
		],
	},
];

/// Label and keyword reduced to one comparable form. `normaliseExerciseName`
/// trims, collapses whitespace and case-folds through the frozen table the
/// exercise names use; the catalogue `fold` then decomposes and drops the
/// diacritics, so "étirement" typed precomposed, typed as e + U+0301, or typed
/// without the accent all reach the same key. Not `normalize('NFC')`: Dart has
/// no normaliser, so an NFC step would exist on this half only and the pair
/// would answer differently on exactly the input it was added for, where the
/// fold's generated table is the same on both runtimes (decisions § 852).
function disciplineKey(text: string): string {
	return fold(normaliseExerciseName(text));
}

const FOLDED_DISCIPLINE_RULES = SESSION_DISCIPLINE_RULES.map((rule) => ({
	met: rule.met,
	keywords: rule.keywords.map(disciplineKey),
}));

/// MET for a follow-along session of this discipline label; the default when
/// the label is missing or matches no rule.
export function sessionDisciplineMet(discipline: string | null | undefined): number {
	const label = disciplineKey(discipline ?? '');
	if (label === '') return SESSION_DEFAULT_MET;
	for (const rule of FOLDED_DISCIPLINE_RULES) {
		if (rule.keywords.some((k) => label.includes(k))) return rule.met;
	}
	return SESSION_DEFAULT_MET;
}

/// MET for one gym workout from its metadata bag (or the `activities` view's
/// lift summary, which projects the same two keys). A workout naming a
/// `session_plan_id` is a follow-along session, charged by its
/// `session_discipline`; any other workout is resistance training. A session
/// logged before `session_discipline` was written takes the session default.
export function gymWorkoutMet(metadata: unknown): number {
	if (metadata == null || typeof metadata !== 'object' || Array.isArray(metadata)) return GYM_MET;
	const m = metadata as Record<string, unknown>;
	const planId = m.session_plan_id;
	if (typeof planId !== 'string' || planId === '') return GYM_MET;
	const discipline = m.session_discipline;
	return sessionDisciplineMet(typeof discipline === 'string' ? discipline : null);
}

/// Calories burned by one run. 0 when distance or bodyweight is missing /
/// non-physical (can't estimate without both).
export function runCalories(
	distanceM: number | null | undefined,
	weightKg: number | null | undefined,
): number {
	if (weightKg == null || weightKg <= 0) return 0;
	if (distanceM == null || distanceM <= 0) return 0;
	return KCAL_PER_KG_PER_KM * weightKg * (distanceM / 1000);
}

/// Calories burned by one gym session at `met` (resistance training unless
/// the caller passes `gymWorkoutMet`'s answer). 0 when duration or bodyweight
/// is missing / non-physical.
export function gymCalories(
	durationS: number | null | undefined,
	weightKg: number | null | undefined,
	met: number = GYM_MET,
): number {
	if (weightKg == null || weightKg <= 0) return 0;
	if (durationS == null || durationS <= 0) return 0;
	return met * weightKg * (durationS / 3600);
}

export interface DayActivityInput {
	runs: { distanceM: number | null }[];
	/// `metadata` is the workout's metadata bag, read by `gymWorkoutMet`;
	/// omitted, the session is charged as resistance training.
	gymSessions: { durationS: number | null; metadata?: unknown }[];
	weightKg: number | null;
}

/// Total whole-kcal burned across a day's runs + gym sessions. Returns 0 when
/// bodyweight is unknown (can't estimate) or nothing qualifies. Rounded once,
/// at the end, so the displayed total matches the sum of its parts.
export function exerciseCaloriesForDay(input: DayActivityInput): number {
	const { weightKg } = input;
	if (weightKg == null || weightKg <= 0) return 0;
	let total = 0;
	for (const r of input.runs) total += runCalories(r.distanceM, weightKg);
	for (const g of input.gymSessions) {
		total += gymCalories(g.durationS, weightKg, gymWorkoutMet(g.metadata));
	}
	return Math.round(total);
}
