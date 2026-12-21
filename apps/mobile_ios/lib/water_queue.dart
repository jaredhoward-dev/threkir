/// Water taps not yet confirmed by the server (decisions § 3121). A tap keeps
/// one id from the moment it is made, so sending it again after a lost reply
/// cannot count it twice.
///
/// Web twin: `apps/web/src/lib/nutrition/water_queue.ts`. Both answer
/// `fixtures/water_queue_cases.json`.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'diary_day.dart';

const _staleAfter = Duration(days: 60);
const _maxDayMl = 20000;

class WaterTap {
  const WaterTap({
    required this.id,
    required this.day,
    required this.deltaMl,
    required this.at,
  });

  final String id;

  /// `YYYY-MM-DD`, the runner's local day.
  final String day;
  final int deltaMl;

  /// When it was made, ISO 8601.
  final String at;

  Map<String, Object> toJson() =>
      {'id': id, 'day': day, 'delta_ml': deltaMl, 'at': at};
}

WaterTap? _parseTap(Object? raw) {
  if (raw is! Map) return null;
  final id = raw['id'], day = raw['day'], ml = raw['delta_ml'], at = raw['at'];
  if (id is! String || id.isEmpty) return null;
  if (day is! String || parseIsoDate(day) == null) return null;
  if (ml is! num || !ml.isFinite || ml == 0 || ml != ml.truncate()) return null;
  if (at is! String || DateTime.tryParse(at) == null) return null;
  return WaterTap(id: id, day: day, deltaMl: ml.toInt(), at: at);
}

/// The stored queue, oldest first. Unreadable text is an empty queue, and an
/// unreadable or repeated tap is left out.
List<WaterTap> parseWaterQueue(String? raw) {
  if (raw == null) return [];
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return [];
  }
  if (decoded is! List) return [];
  final ids = <String>{};
  return [
    for (final tap in decoded.map(_parseTap))
      if (tap != null && ids.add(tap.id)) tap,
  ];
}

List<WaterTap> removeTap(List<WaterTap> queue, String id) =>
    [for (final t in queue) if (t.id != id) t];

/// Leaves out taps made 60 days ago or longer.
List<WaterTap> dropStaleTaps(List<WaterTap> queue, String nowIso) {
  final now = DateTime.parse(nowIso);
  return [
    for (final t in queue)
      if (now.difference(DateTime.parse(t.at)) < _staleAfter) t,
  ];
}

/// The day's count with its waiting taps on top, bounded after each tap as
/// the server does it. Null while the saved count is unknown.
int? shownWaterMl(int? saved, List<WaterTap> queue, String day) {
  if (saved == null) return null;
  return queue.where((t) => t.day == day).fold<int>(
      saved, (ml, t) => math.min(_maxDayMl, math.max(0, ml + t.deltaMl)));
}

/// Whether the server turned a tap down for what it says, so sending it again
/// can never work. A sign-in, permission or timeout error is not one.
bool waterTapRefused(String? code) => code == '22023' || code == '22P02';
