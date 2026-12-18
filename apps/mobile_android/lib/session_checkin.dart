/// The pre-session check-in a session plan may ask (issue #1656): one 0-10
/// self-reported score under the plan's own question, logged on the gym
/// workout as `metadata.session_checkin` (docs/backend/metadata.md). The score
/// is health data, so a runner is only asked with health-data consent on
/// record; the picker and the logger both read this module.
///
/// Web twin: apps/web/src/lib/social/session_checkin.ts — keep in lockstep
/// (same algorithm, edge cases, outputs, and test count).
library;

import 'package:core_models/core_models.dart';

const int sessionCheckinMin = 0;
const int sessionCheckinMax = 10;
const int sessionCheckinLabelMax = 120;

class SessionCheckin {
  const SessionCheckin({required this.label, required this.score});

  final String label;
  final int score;

  /// The wire shape of `gym_workouts.metadata.session_checkin`.
  Map<String, Object> toJson() => {'label': label, 'score': score};

  @override
  bool operator ==(Object other) =>
      other is SessionCheckin && other.label == label && other.score == score;

  @override
  int get hashCode => Object.hash(label, score);
}

final List<int> sessionCheckinScores = [
  for (var i = sessionCheckinMin; i <= sessionCheckinMax; i++) i,
];

bool isSessionCheckinScore(Object? v) {
  if (v is! num || !v.isFinite || v != v.roundToDouble()) return false;
  return v >= sessionCheckinMin && v <= sessionCheckinMax;
}

/// Read a stored check-in of unknown shape; anything else is no check-in.
SessionCheckin? parseSessionCheckin(Object? raw) {
  if (raw is! Map) return null;
  final label = raw['label'];
  final score = raw['score'];
  if (label is! String || label.trim().isEmpty) return null;
  if (!isSessionCheckinScore(score)) return null;
  return SessionCheckin(label: label, score: (score as num).toInt());
}

/// The plan's question, or null when the plan does not ask.
String? sessionCheckinLabel(String? checkinLabel) {
  final label = checkinLabel?.trim();
  return label == null || label.isEmpty ? null : label;
}

/// Whether the runner sees the picker: the plan asks and consent is on record.
bool shouldAskSessionCheckin(String? checkinLabel, bool healthDataConsented) =>
    healthDataConsented && sessionCheckinLabel(checkinLabel) != null;

/// The runner's last check-in for this plan: the newest row (rows are
/// newest-started first) of this plan whose `metadata.session_checkin` is a
/// valid check-in, read with [parseSessionCheckin] so a blank label or an
/// out-of-range score is passed over, not shown.
SessionCheckin? lastSessionCheckin(
  Iterable<Map<String, dynamic>> rows,
  String planId,
) {
  for (final row in rows) {
    final metadata = row['metadata'];
    if (metadata is! Map) continue;
    if (metadata[MetadataKeys.sessionPlanId] != planId) continue;
    final checkin = parseSessionCheckin(metadata[MetadataKeys.sessionCheckin]);
    if (checkin != null) return checkin;
  }
  return null;
}
