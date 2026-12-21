/// A whole training plan a connected app drafted, read for the "Start plan"
/// card (issue #1672 C5/C8, decisions § 3113, § 3117).
///
/// `training_plan_drafts` stores the plan and weeks as create_training_plan
/// takes them, the grade's reasons, and the plans starting it would end.
/// start_drafted_plan refuses with SQLSTATE PLND1 and a stable key in
/// `details`; this module turns each into a reason the app can say.
///
/// Web twin: `apps/web/src/lib/training/plan_draft_start.ts`.
library;

class PlanDraftSummary {
  const PlanDraftSummary({
    required this.name,
    required this.goalEvent,
    required this.startDate,
    required this.endDate,
    required this.weeks,
    required this.daysPerWeek,
    required this.totalM,
  });

  final String name;
  final String? goalEvent;
  final String? startDate;
  final String? endDate;
  final int weeks;
  final int daysPerWeek;
  final num totalM;
}

final RegExp _isoDay = RegExp(r'^\d{4}-\d{2}-\d{2}$');

String? _isoDate(Object? v) => v is String && _isoDay.hasMatch(v) ? v : null;

num? _finite(Object? v) => v is num && v.isFinite ? v : null;

num _max0(num? v) => v == null || v < 0 ? 0 : v;

PlanDraftSummary planDraftSummary(Object? plan, Object? weeks) {
  final p = plan is Map ? plan : const {};
  final ws = weeks is List ? weeks.whereType<Map>().toList() : const <Map>[];
  num totalM = 0;
  for (final w in ws) {
    final raw = w['workouts'];
    final workouts = raw is List ? raw.whereType<Map>() : const <Map>[];
    num planned = 0;
    for (final wo in workouts) {
      planned += wo['kind'] == 'rest' ? 0 : _max0(_finite(wo['target_distance_m']));
    }
    totalM += planned > 0 ? planned : _max0(_finite(w['target_volume_m']));
  }
  final name = p['name'];
  final goal = p['goal_event'];
  final days = _finite(p['days_per_week']);
  return PlanDraftSummary(
    name: name is String ? name : '',
    goalEvent: goal is String ? goal : null,
    startDate: _isoDate(p['start_date']),
    endDate: _isoDate(p['end_date']),
    weeks: ws.length,
    daysPerWeek: days == null || days < 0 ? 0 : days.round(),
    totalM: totalM,
  );
}

enum PlanDraftReasonCode {
  weekLoadElevated,
  hardDaysAdjacent,
  historyTooShort,
  moreNearRace,
  raceDropped,
  raceMoved,
  replacesPlan,
  trimsPlan,
  other,
}

class PlanDraftReason {
  const PlanDraftReason(
    this.code, {
    this.week,
    this.first,
    this.second,
    this.date,
    this.from,
    this.to,
    this.name,
    this.endsOn,
  });

  final PlanDraftReasonCode code;
  final num? week;
  final String? first;
  final String? second;
  final String? date;
  final String? from;
  final String? to;
  final String? name;
  final String? endsOn;
}

const _other = PlanDraftReason(PlanDraftReasonCode.other);

/// The reasons a draft needs the runner's yes, in the order the grader gave
/// them; one the app does not know is `other`, never its raw code.
List<PlanDraftReason> planDraftReasons(Object? reasons) {
  if (reasons is! List) return const [];
  final out = <PlanDraftReason>[];
  for (final r in reasons) {
    if (r is! Map) continue;
    final date = _isoDate(r['date']);
    final name = r['name'] is String ? r['name'] as String : '';
    switch (r['code']) {
      case 'week_load_elevated' || 'week_load_high':
        final week = _finite(r['week']);
        out.add(week != null
            ? PlanDraftReason(PlanDraftReasonCode.weekLoadElevated, week: week)
            : _other);
      case 'hard_days_adjacent':
        final dates = r['dates'];
        final first = dates is List && dates.isNotEmpty ? _isoDate(dates[0]) : null;
        final second = dates is List && dates.length > 1 ? _isoDate(dates[1]) : null;
        out.add(first != null && second != null
            ? PlanDraftReason(PlanDraftReasonCode.hardDaysAdjacent,
                first: first, second: second)
            : _other);
      case 'history_too_short':
        out.add(const PlanDraftReason(PlanDraftReasonCode.historyTooShort));
      case 'more_near_race':
        out.add(date != null
            ? PlanDraftReason(PlanDraftReasonCode.moreNearRace, date: date)
            : _other);
      case 'race_dropped':
        out.add(date != null
            ? PlanDraftReason(PlanDraftReasonCode.raceDropped, date: date)
            : _other);
      case 'race_moved':
        final from = _isoDate(r['from']);
        final to = _isoDate(r['to']);
        out.add(from != null && to != null
            ? PlanDraftReason(PlanDraftReasonCode.raceMoved, from: from, to: to)
            : _other);
      case 'replaces_plan':
        out.add(PlanDraftReason(PlanDraftReasonCode.replacesPlan, name: name));
      case 'trims_plan':
        out.add(PlanDraftReason(PlanDraftReasonCode.trimsPlan,
            name: name, endsOn: _isoDate(r['ends_on'])));
      default:
        out.add(_other);
    }
  }
  return out;
}

/// [planDraftReasons], plus every plan in the draft's `replaces` that no
/// reason names, so the yes covers each plan starting it would end or cut
/// short. A plan counts as named when a `replaces_plan` or `trims_plan` reason
/// carries its id, or its name when either side has no id.
List<PlanDraftReason> planDraftReasonsWithEnds(
    Object? reasons, Object? replaces) {
  final out = planDraftReasons(reasons);
  if (replaces is! List) return out;
  final named = [
    if (reasons is List)
      for (final r in reasons)
        if (r is Map &&
            (r['code'] == 'replaces_plan' || r['code'] == 'trims_plan'))
          r,
  ];
  bool isNamed(Map<dynamic, dynamic> p) => named.any((r) {
        final a = r['plan_id'];
        final b = p['plan_id'];
        return a is String && b is String ? a == b : r['name'] == p['name'];
      });
  return [
    ...out,
    for (final p in replaces)
      if (p is Map && !isNamed(p))
        PlanDraftReason(
          p['action'] == 'trim'
              ? PlanDraftReasonCode.trimsPlan
              : PlanDraftReasonCode.replacesPlan,
          name: p['name'] is String ? p['name'] as String : '',
          endsOn: p['action'] == 'trim' ? _isoDate(p['ends_on']) : null,
        ),
  ];
}

enum PlanDraftRefusal { expired, gone, planChanged, regraded, needsYes }

/// The reason start_drafted_plan refused, from the error's SQLSTATE and
/// `details`, or null when it is not one of its refusals.
PlanDraftRefusal? planDraftRefusal(Object? code, Object? details) {
  if (code != 'PLND1') return null;
  return switch (details) {
    'expired' => PlanDraftRefusal.expired,
    'not_open' || 'not_found' => PlanDraftRefusal.gone,
    'plan_changed' => PlanDraftRefusal.planChanged,
    'regraded' => PlanDraftRefusal.regraded,
    'needs_yes' => PlanDraftRefusal.needsYes,
    _ => null,
  };
}

class PlanDraftStartResult {
  const PlanDraftStartResult(this.outcome, this.planId);

  /// `started` or `sent_to_coach`.
  final String outcome;
  final String? planId;
}

PlanDraftStartResult? parsePlanDraftStart(Object? raw) {
  if (raw is! Map) return null;
  final outcome = raw['outcome'];
  if (outcome != 'started' && outcome != 'sent_to_coach') return null;
  final planId = raw['plan_id'];
  return PlanDraftStartResult(outcome as String, planId is String ? planId : null);
}
