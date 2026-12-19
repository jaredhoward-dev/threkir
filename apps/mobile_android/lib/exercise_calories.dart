/// Exercise-calorie estimator — energy burned by a run or a gym session, for
/// the dynamic-TDEE "base + exercise" nutrition goal (decisions §63 amendment,
/// multi_modal.md § Nutrition).
///
/// Dart twin of `apps/web/src/lib/nutrition/exercise_calories.ts` — keep the
/// algorithm, constants, edge cases, and test counts in lockstep.
///
/// Heuristics, deliberately simple + conservative — a default that nudges the
/// day's goal, not a lab measurement:
///
/// - **Running:** gross energy ~= 1.036 kcal per kg of bodyweight per km — the
///   widely-cited, roughly pace-independent flat cost of running. Needs
///   distance + bodyweight; returns 0 when either is missing.
/// - **Gym:** MET model, kcal = MET * kg * hours. Needs session duration +
///   bodyweight. A lifting session is resistance training, 5.0 MET (2024 Adult
///   Compendium 02052 / 02061). A follow-along session (a gym workout whose
///   metadata names a `session_plan_id`) takes its MET from the plan's
///   discipline through [sessionDisciplineMet], since yoga, Pilates and
///   stretching burn half of that or less (decisions § 3047).
///
/// Gross (not net of resting metabolism) by design: the daily base TDEE is a
/// conservative non-exercise baseline, so adding gross workout energy keeps a
/// hard training day from being under-fuelled. All functions return whole kcal
/// (or an unrounded per-activity figure that the day aggregate rounds once).
library;

import 'package:core_models/core_models.dart'
    show MetadataKeys, normaliseExerciseName;

import 'catalogue_browse.dart' show fold;

/// Gross running energy cost, kcal per kg of bodyweight per km.
const double kcalPerKgPerKm = 1.036;

/// MET for resistance training (2024 Adult Compendium 02052, and 02061 for a
/// gym visit in general).
const double gymMet = 5.0;

/// MET for a follow-along session whose discipline is unknown, blank or
/// matches no rule below: 2024 Adult Compendium 02030, calisthenics, light or
/// moderate effort, general. Above the yoga and stretching codes and below
/// resistance training, so an unlabelled session is neither charged as a
/// lifting session nor dropped to the floor.
const double sessionDefaultMet = 3.5;

class SessionDisciplineRule {
  /// 2024 Adult Compendium activity code the MET comes from.
  final String code;
  final double met;

  /// Lowercase substrings of the free-text discipline label.
  final List<String> keywords;

  const SessionDisciplineRule(this.code, this.met, this.keywords);
}

/// The discipline label is free text, so it is matched by keyword, first rule
/// wins. Specific styles sit above their family (power yoga above yoga), and
/// the low-intensity families sit above the strength family, so a mixed label
/// ("Strength & Mobility") is charged the lower figure rather than the higher.
/// Source: https://pacompendium.com (conditioning exercise 02xxx, sports
/// 15670), checked 2026-12-18.
const List<SessionDisciplineRule> sessionDisciplineRules = [
  SessionDisciplineRule('02160', 4.0, ['power yoga', 'ashtanga', 'パワーヨガ']),
  SessionDisciplineRule('02180', 3.5, ['surya namaskar', 'sun salutation']),
  SessionDisciplineRule('02155', 3.0, ['hot yoga', 'bikram', 'ホットヨガ']),
  SessionDisciplineRule('02185', 2.7, ['vinyasa']),
  SessionDisciplineRule('02175', 2.3, ['yoga', 'ヨガ']),
  SessionDisciplineRule('02105', 2.8, ['pilates', 'ピラティス']),
  SessionDisciplineRule('15670', 3.3,
      ['tai chi', 'taichi', 'tai-chi', 'qigong', 'qi gong', '太極拳', '気功']),
  SessionDisciplineRule('02101', 2.3, [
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
  ]),
  // 02035 is "circuit training, moderate effort", 5.0 in the 2024 table (the
  // 4.3 often quoted is the 2011 figure). Strength (02052), boot camp (02008)
  // and a health-club class (02061) are 5.0 there too; HIIT is 7.0 (02210),
  // held to 5.0 here because a class label cannot tell an interval set from
  // the rest between them, and the goal errs low.
  SessionDisciplineRule('02035', 5.0, [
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
  ]),
];

/// Label and keyword reduced to one comparable form. [normaliseExerciseName]
/// trims, collapses whitespace and case-folds through the frozen table the
/// exercise names use; the catalogue [fold] then decomposes and drops the
/// diacritics, so "étirement" typed precomposed, typed as e + U+0301, or typed
/// without the accent all reach the same key. Not an NFC step: Dart's core
/// library has no normaliser, and the fold's generated table answers the same
/// as web's `normalize('NFD')` on both runtimes (decisions § 852).
String _disciplineKey(String text) => fold(normaliseExerciseName(text));

final List<({double met, List<String> keywords})> _foldedDisciplineRules = [
  for (final rule in sessionDisciplineRules)
    (met: rule.met, keywords: rule.keywords.map(_disciplineKey).toList()),
];

/// MET for a follow-along session of this discipline label; the default when
/// the label is missing or matches no rule.
double sessionDisciplineMet(String? discipline) {
  final label = _disciplineKey(discipline ?? '');
  if (label.isEmpty) return sessionDefaultMet;
  for (final rule in _foldedDisciplineRules) {
    if (rule.keywords.any(label.contains)) return rule.met;
  }
  return sessionDefaultMet;
}

/// MET for one gym workout from its metadata bag (or the `activities` view's
/// lift summary, which projects the same two keys). A workout naming a
/// `session_plan_id` is a follow-along session, charged by its
/// `session_discipline`; any other workout is resistance training. A session
/// logged before `session_discipline` was written takes the session default.
double gymWorkoutMet(Object? metadata) {
  if (metadata is! Map) return gymMet;
  final planId = metadata[MetadataKeys.sessionPlanId];
  if (planId is! String || planId.isEmpty) return gymMet;
  final discipline = metadata[MetadataKeys.sessionDiscipline];
  return sessionDisciplineMet(discipline is String ? discipline : null);
}

/// Calories burned by one run. 0 when distance or bodyweight is missing /
/// non-physical (can't estimate without both).
double runCalories(double? distanceM, double? weightKg) {
  if (weightKg == null || weightKg <= 0) return 0;
  if (distanceM == null || distanceM <= 0) return 0;
  return kcalPerKgPerKm * weightKg * (distanceM / 1000);
}

/// Calories burned by one gym session at [met] (resistance training unless
/// the caller passes [gymWorkoutMet]'s answer). 0 when duration or bodyweight
/// is missing / non-physical.
double gymCalories(double? durationS, double? weightKg, [double met = gymMet]) {
  if (weightKg == null || weightKg <= 0) return 0;
  if (durationS == null || durationS <= 0) return 0;
  return met * weightKg * (durationS / 3600);
}

/// One run's distance in metres (null when unknown).
class RunForCalories {
  final double? distanceM;
  const RunForCalories(this.distanceM);
}

/// One gym session's duration in seconds (null when unknown) and its metadata
/// bag, read by [gymWorkoutMet]; omitted, the session is charged as
/// resistance training.
class GymSessionForCalories {
  final double? durationS;
  final Map<String, dynamic>? metadata;
  const GymSessionForCalories(this.durationS, {this.metadata});
}

/// Total whole-kcal burned across a day's runs + gym sessions. Returns 0 when
/// bodyweight is unknown (can't estimate) or nothing qualifies. Rounded once,
/// at the end, so the displayed total matches the sum of its parts.
int exerciseCaloriesForDay({
  required List<RunForCalories> runs,
  required List<GymSessionForCalories> gymSessions,
  required double? weightKg,
}) {
  if (weightKg == null || weightKg <= 0) return 0;
  double total = 0;
  for (final r in runs) {
    total += runCalories(r.distanceM, weightKg);
  }
  for (final g in gymSessions) {
    total += gymCalories(g.durationS, weightKg, gymWorkoutMet(g.metadata));
  }
  return total.round();
}
