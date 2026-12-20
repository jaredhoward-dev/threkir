/// The day's nutrition targets for the connector, worked out as the app's
/// nutrition page works them out (issue #1672, decisions § 3109).
///
/// The first half is copied from the web's pure helpers (nutrition/
/// nutrition_targets.ts, exercise_calories.ts, meal_plan.ts and
/// nutrition_budget.ts), which import their siblings without an extension and
/// so cannot be loaded here. nutrition_targets.test.ts fails when a copy
/// drifts; change the web file first, then copy.

import { type DaySummary, TARGET_NUTRIENTS, type TargetNutrient } from './nutrition.ts';

export type ActivityLevel = 'sedentary' | 'light' | 'moderate' | 'active' | 'very_active';
export type WeightGoal = 'lose' | 'maintain' | 'gain';

export const ACTIVITY_FACTORS: Record<ActivityLevel, number> = {
  sedentary: 1.2,
  light: 1.375,
  moderate: 1.55,
  active: 1.725,
  very_active: 1.9,
};

export const GOAL_KCAL_DELTA: Record<WeightGoal, number> = {
  lose: -500,
  maintain: 0,
  gain: 300,
};

export const PROTEIN_G_PER_KG = 1.8;
export const FAT_KCAL_FRACTION = 0.3;
export const MIN_CALORIE_TARGET = 1200;
export const MAX_AGE_YEARS = 120;

const KCAL_PER_G_PROTEIN = 4;
const KCAL_PER_G_CARB = 4;
const KCAL_PER_G_FAT = 9;

const COLUMN_CHECK_MAX = { 'body_metrics.weight_kg': 500, 'user_profiles.height_cm': 300 } as const;
const columnCheckMax = (key: keyof typeof COLUMN_CHECK_MAX): number => COLUMN_CHECK_MAX[key];

export interface NutritionTargets {
  calories: number;
  baseCalories: number;
  exerciseKcal: number;
  proteinG: number;
  carbsG: number;
  fatG: number;
}

export interface BodyMetricsInput {
  weightKg: number | null;
  heightCm: number | null;
  ageYears: number | null;
  sex: string | null;
  activityLevel: ActivityLevel;
  goal: WeightGoal;
  exerciseKcal?: number;
}

function sexOffset(sex: string | null | undefined): number {
  if (sex === 'male') return 5;
  if (sex === 'female') return -161;
  return -78;
}

function factorFor(level: ActivityLevel): number {
  return ACTIVITY_FACTORS[level] ?? 1.55;
}

export function mifflinStJeorBmr(
  weightKg: number,
  heightCm: number,
  ageYears: number,
  sex: string | null,
): number {
  return 10 * weightKg + 6.25 * heightCm - 5 * ageYears + sexOffset(sex);
}

export function computeNutritionTargets(input: BodyMetricsInput): NutritionTargets | null {
  const { weightKg, heightCm, ageYears, sex, activityLevel, goal } = input;
  if (weightKg == null || heightCm == null || ageYears == null) return null;
  if (weightKg <= 0 || heightCm <= 0 || ageYears <= 0) return null;
  if (
    weightKg > columnCheckMax('body_metrics.weight_kg') ||
    heightCm > columnCheckMax('user_profiles.height_cm') ||
    ageYears > MAX_AGE_YEARS
  ) {
    return null;
  }

  const bmr = mifflinStJeorBmr(weightKg, heightCm, ageYears, sex);
  const baseTdee = bmr * factorFor(activityLevel) + (GOAL_KCAL_DELTA[goal] ?? 0);
  const baseCalories = Math.max(MIN_CALORIE_TARGET, Math.round(baseTdee / 10) * 10);
  const exerciseKcal = Math.max(0, Math.round(input.exerciseKcal ?? 0));
  const calories = baseCalories + exerciseKcal;

  const proteinG = Math.round(PROTEIN_G_PER_KG * weightKg);
  const fatG = Math.round((FAT_KCAL_FRACTION * calories) / KCAL_PER_G_FAT);
  const carbsKcal = Math.max(
    0,
    calories - proteinG * KCAL_PER_G_PROTEIN - fatG * KCAL_PER_G_FAT,
  );
  const carbsG = Math.round(carbsKcal / KCAL_PER_G_CARB);

  return { calories, baseCalories, exerciseKcal, proteinG, carbsG, fatG };
}

export const KCAL_PER_KG_PER_KM = 1.036;
export const GYM_MET = 5.0;
export const SESSION_DEFAULT_MET = 3.5;

export const SESSION_DISCIPLINE_RULES: readonly { met: number; keywords: readonly string[] }[] = [
  { met: 4.0, keywords: ['power yoga', 'ashtanga', 'パワーヨガ'] },
  { met: 3.5, keywords: ['surya namaskar', 'sun salutation'] },
  { met: 3.0, keywords: ['hot yoga', 'bikram', 'ホットヨガ'] },
  { met: 2.7, keywords: ['vinyasa'] },
  { met: 2.3, keywords: ['yoga', 'ヨガ'] },
  { met: 2.8, keywords: ['pilates', 'ピラティス'] },
  { met: 3.3, keywords: ['tai chi', 'taichi', 'tai-chi', 'qigong', 'qi gong', '太極拳', '気功'] },
  {
    met: 2.3,
    keywords: [
      'stretch', 'mobility', 'flexib', 'étirement', 'mobilité', 'dehn', 'mobilität', 'beweglichkeit',
      'estiramiento', 'movilidad', 'alongamento', 'mobilidade', 'ストレッチ',
    ],
  },
  {
    met: 5.0,
    keywords: [
      'hiit', 'circuit', 'strength', 'bootcamp', 'boot camp', 'conditioning', 'kraft', 'renforcement',
      'musculation', 'fuerza', 'força', '筋トレ',
    ],
  },
];

/// The web folds case through a frozen Unicode table because its exercise keys
/// are stored; a label matched against these keywords gives the same answer
/// through toLowerCase.
function disciplineKey(text: string): string {
  return text.replace(/\s+/g, ' ').trim().normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase();
}

const FOLDED_DISCIPLINE_RULES = SESSION_DISCIPLINE_RULES.map((rule) => ({
  met: rule.met,
  keywords: rule.keywords.map(disciplineKey),
}));

export function sessionDisciplineMet(discipline: string | null | undefined): number {
  const label = disciplineKey(discipline ?? '');
  if (label === '') return SESSION_DEFAULT_MET;
  for (const rule of FOLDED_DISCIPLINE_RULES) {
    if (rule.keywords.some((k) => label.includes(k))) return rule.met;
  }
  return SESSION_DEFAULT_MET;
}

export function gymWorkoutMet(metadata: unknown): number {
  if (metadata == null || typeof metadata !== 'object' || Array.isArray(metadata)) return GYM_MET;
  const m = metadata as Record<string, unknown>;
  const planId = m.session_plan_id;
  if (typeof planId !== 'string' || planId === '') return GYM_MET;
  const discipline = m.session_discipline;
  return sessionDisciplineMet(typeof discipline === 'string' ? discipline : null);
}

export function runCalories(
  distanceM: number | null | undefined,
  weightKg: number | null | undefined,
): number {
  if (weightKg == null || weightKg <= 0) return 0;
  if (distanceM == null || distanceM <= 0) return 0;
  return KCAL_PER_KG_PER_KM * weightKg * (distanceM / 1000);
}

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
  gymSessions: { durationS: number | null; metadata?: unknown }[];
  weightKg: number | null;
}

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

export interface PlanTargets {
  targetCalories: number;
  targetProteinG: number | null;
  targetCarbsG: number | null;
  targetFatG: number | null;
  trainingCalories: number | null;
  trainingCarbsG: number | null;
}

export interface PrescribedDay {
  calories: number;
  proteinG: number | null;
  carbsG: number | null;
  fatG: number | null;
  isTrainingDay: boolean;
}

export interface PlanAssignment {
  id: string;
  planId: string;
  startDate: string;
  endDate: string | null;
  status: string;
  createdAt: string;
}

function finiteOrNull(v: number | null | undefined): number | null {
  return typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null;
}

export function prescribedTargets(plan: PlanTargets, isTrainingDay: boolean): PrescribedDay | null {
  const restCalories = finiteOrNull(plan.targetCalories);
  if (restCalories === null) return null;
  const trainingCalories = isTrainingDay ? finiteOrNull(plan.trainingCalories) : null;
  const trainingCarbs = isTrainingDay ? finiteOrNull(plan.trainingCarbsG) : null;
  const round = (v: number | null) => (v === null ? null : Math.round(v));
  return {
    calories: Math.max(MIN_CALORIE_TARGET, Math.round(trainingCalories ?? restCalories)),
    proteinG: round(finiteOrNull(plan.targetProteinG)),
    carbsG: round(trainingCarbs ?? finiteOrNull(plan.targetCarbsG)),
    fatG: round(finiteOrNull(plan.targetFatG)),
    isTrainingDay,
  };
}

export function assignmentGoverns(a: PlanAssignment, date: string): boolean {
  if (date < a.startDate) return false;
  if (a.endDate === null) return a.status === 'active';
  return date <= a.endDate;
}

export function activeAssignmentForDate(
  assignments: readonly PlanAssignment[],
  date: string,
): PlanAssignment | null {
  let best: PlanAssignment | null = null;
  for (const a of assignments) {
    if (!assignmentGoverns(a, date)) continue;
    if (best === null || newer(a, best)) best = a;
  }
  return best;
}

function newer(a: PlanAssignment, b: PlanAssignment): boolean {
  if (a.startDate !== b.startDate) return a.startDate > b.startDate;
  if (a.createdAt !== b.createdAt) return a.createdAt > b.createdAt;
  return a.id > b.id;
}

// ── The connector's own half ──

/// What public.mcp_nutrition_inputs returns (migration 20280305100000).
export interface NutritionInputs {
  weight_kg: number | null;
  height_cm: number | null;
  age_years: number | null;
  sex: string | null;
  activity_level: string | null;
  goal: string | null;
  run_distances_m: (number | null)[];
  hidden_activities: number;
  gym_sessions: { duration_s: number | null; session_plan_id: string | null; session_discipline: string | null }[];
  plan_assignments: {
    id: string;
    plan_id: string;
    start_date: string;
    end_date: string | null;
    status: string;
    created_at: string;
    target_calories: number;
    target_protein_g: number | null;
    target_carbs_g: number | null;
    target_fat_g: number | null;
    training_calories: number | null;
    training_carbs_g: number | null;
  }[];
}

type DayTargets = {
  source: 'nutrition_plan' | 'body_metrics';
  /// Null for a macro the runner's nutrition plan does not prescribe.
  amounts: Record<TargetNutrient, number | null>;
  exercise_calories: number | null;
};

export function dayTargets(i: NutritionInputs, date: string): DayTargets | null {
  const governing = activeAssignmentForDate(
    i.plan_assignments.map((a) => ({
      id: a.id,
      planId: a.plan_id,
      startDate: a.start_date,
      endDate: a.end_date,
      status: a.status,
      createdAt: a.created_at,
    })),
    date,
  );
  const plan = governing && i.plan_assignments.find((a) => a.id === governing.id);
  if (plan) {
    const trained = i.run_distances_m.length + i.gym_sessions.length + i.hidden_activities > 0;
    const p = prescribedTargets({
      targetCalories: plan.target_calories,
      targetProteinG: plan.target_protein_g,
      targetCarbsG: plan.target_carbs_g,
      targetFatG: plan.target_fat_g,
      trainingCalories: plan.training_calories,
      trainingCarbsG: plan.training_carbs_g,
    }, trained);
    return p && {
      source: 'nutrition_plan',
      amounts: { calories: p.calories, protein_g: p.proteinG, carbs_g: p.carbsG, fat_g: p.fatG },
      exercise_calories: null,
    };
  }
  const t = computeNutritionTargets({
    weightKg: i.weight_kg,
    heightCm: i.height_cm,
    ageYears: i.age_years,
    sex: i.sex,
    activityLevel: (i.activity_level ?? 'moderate') as ActivityLevel,
    goal: (i.goal ?? 'maintain') as WeightGoal,
    exerciseKcal: exerciseCaloriesForDay({
      runs: i.run_distances_m.map((distanceM) => ({ distanceM })),
      gymSessions: i.gym_sessions.map((g) => ({
        durationS: g.duration_s,
        metadata: { session_plan_id: g.session_plan_id, session_discipline: g.session_discipline },
      })),
      weightKg: i.weight_kg,
    }),
  });
  return t && {
    source: 'body_metrics',
    amounts: { calories: t.calories, protein_g: t.proteinG, carbs_g: t.carbsG, fat_g: t.fatG },
    exercise_calories: t.exerciseKcal,
  };
}

export type NutrientBudget = {
  target: number;
  eaten_at_least: number;
  /// Target minus eaten, negative once past it. Null when an entry lacks this
  /// value, because the rest of it may already be eaten.
  left: number | null;
  left_at_most: number;
  entries_missing: number;
};

export type TargetsReply = {
  date: string;
  time_zone: string;
  targets: Record<TargetNutrient, NutrientBudget | null> | null;
  source: DayTargets['source'] | null;
  exercise_calories: number | null;
  hidden_activities: number;
  entry_count: number;
  estimated_entries: number;
  notes: string[];
};

const NO_TARGETS =
  'The runner has no nutrition targets: Threkir needs their weight, height, date of birth and health data consent, or a nutrition plan. Do not make a target up; they can set this under Settings, Body metrics.';

export function targetsReply(i: NutritionInputs, day: DaySummary, timeZone: string): TargetsReply {
  const t = dayTargets(i, day.date);
  const notes: string[] = [];
  let targets: TargetsReply['targets'] = null;
  if (!t) {
    notes.push(NO_TARGETS);
  } else {
    const budget = (key: TargetNutrient): NutrientBudget | null => {
      const target = t.amounts[key];
      if (target === null) return null;
      const eaten = day.totals[key];
      const left = Math.round(target - eaten.at_least) || 0;
      return {
        target,
        eaten_at_least: eaten.at_least,
        left: eaten.entries_missing > 0 ? null : left,
        left_at_most: left,
        entries_missing: eaten.entries_missing,
      };
    };
    targets = {
      calories: budget('calories'),
      protein_g: budget('protein_g'),
      carbs_g: budget('carbs_g'),
      fat_g: budget('fat_g'),
    };
    if (TARGET_NUTRIENTS.some((k) => targets![k] && targets![k]!.left === null)) {
      notes.push('Some entries lack a value, so "left" is null there and "left_at_most" is the most that can remain. Say so.');
    }
    if (day.estimated_entries > 0) notes.push('Some entries are estimates, so what is left is approximate.');
    if (t.source === 'body_metrics' && i.hidden_activities > 0) {
      notes.push(
        `${i.hidden_activities} activities that day come from Apple Health, Health Connect, Strava or Garmin and are not counted here, so the target in Threkir is higher.`,
      );
    }
  }
  return {
    date: day.date,
    time_zone: timeZone,
    targets,
    source: t?.source ?? null,
    exercise_calories: t?.exercise_calories ?? null,
    hidden_activities: i.hidden_activities,
    entry_count: day.entry_count,
    estimated_entries: day.estimated_entries,
    notes,
  };
}
