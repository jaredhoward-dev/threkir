import 'package:core_models/core_models.dart' show HappeningNearRow;

import 'recurrence.dart' show wallTimeInZoneOrLocal;

/// The order the Near you section lists kinds in (issue #1596). Mirrors web
/// `NEAR_YOU_KIND_ORDER` in `apps/web/src/lib/explore/near_you.ts`.
const nearYouKinds = ['event', 'club', 'race', 'park_course', 'route'];

/// The rows the Near you section shows: the first row of each kind in
/// [nearYouKinds] order, then the nearest of the rest up to [limit]. A
/// fallback row is never shown, and a [limit] of zero or less gives nothing.
/// Mirrors web `pickNearYouRows`.
List<HappeningNearRow> pickNearYouRows(
  List<HappeningNearRow> rows, {
  int limit = 5,
}) {
  if (limit <= 0) return const [];
  final real = [
    for (final r in rows)
      if (!r.fallback && r.kind != 'fallback') r,
  ];
  final picked = <HappeningNearRow>[];
  for (final kind in nearYouKinds) {
    if (picked.length >= limit) break;
    for (final r in real) {
      if (r.kind == kind) {
        picked.add(r);
        break;
      }
    }
  }
  if (picked.length >= limit) return picked;
  int rank(HappeningNearRow r) {
    final i = nearYouKinds.indexOf(r.kind);
    return i < 0 ? nearYouKinds.length : i;
  }

  final rest = [
    for (final r in real)
      if (!picked.contains(r)) r,
  ]..sort((a, b) {
      final d = (a.distanceM ?? double.infinity)
          .compareTo(b.distanceM ?? double.infinity);
      if (d != 0) return d;
      final k = rank(a).compareTo(rank(b));
      if (k != 0) return k;
      return (a.id ?? '').compareTo(b.id ?? '');
    });
  return [...picked, ...rest.take(limit - picked.length)];
}

const nearYouWeekDays = 7;

const _dayMs = 86400000;

int _dayNumberIn(DateTime instant, String? zone) =>
    wallTimeInZoneOrLocal(instant, zone).millisecondsSinceEpoch ~/ _dayMs;

final _isoDay = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');

/// Whole calendar days from [now] to a dated row: an event's start read in
/// the event's own zone (the device's when the zone is unknown), a race's
/// date against the device's today. Null for a row with no date, and for an
/// event that has already started.
int? _daysUntil(HappeningNearRow row, DateTime now) {
  if (row.kind == 'event') {
    final at = row.startsAt;
    if (at == null || at.isBefore(now)) return null;
    final zone = row.details['timezone'];
    final name = zone is String && zone.trim().isNotEmpty ? zone : null;
    return _dayNumberIn(at, name) - _dayNumberIn(now, name);
  }
  if (row.kind == 'race') {
    final date = row.details['race_date'];
    final day = date is String ? _isoDay.firstMatch(date) : null;
    if (day == null) return null;
    final raceDay = DateTime.utc(int.parse(day[1]!), int.parse(day[2]!),
                int.parse(day[3]!))
            .millisecondsSinceEpoch ~/
        _dayMs;
    return raceDay - _dayNumberIn(now, null);
  }
  return null;
}

/// The one row an established runner's Home shows under "This week near
/// you": the event or race on the earliest of the next [nearYouWeekDays]
/// calendar days, today included; on the same day the nearest, then an event
/// before a race, then the lower id. Null when nothing dated falls in the
/// window. Mirrors web `pickThisWeekNearYou`.
HappeningNearRow? pickThisWeekNearYou(
    List<HappeningNearRow> rows, DateTime now) {
  HappeningNearRow? best;
  var bestDays = 0;
  for (final row in rows) {
    final id = row.id;
    if (row.fallback || row.kind == 'fallback' || id == null || id.isEmpty) {
      continue;
    }
    final days = _daysUntil(row, now);
    if (days == null || days < 0 || days >= nearYouWeekDays) continue;
    final held = best;
    if (held != null) {
      var c = days.compareTo(bestDays);
      if (c == 0) {
        c = (row.distanceM ?? double.infinity)
            .compareTo(held.distanceM ?? double.infinity);
      }
      if (c == 0) {
        c = nearYouKinds
            .indexOf(row.kind)
            .compareTo(nearYouKinds.indexOf(held.kind));
      }
      if (c == 0) c = id.compareTo(held.id ?? '');
      if (c >= 0) continue;
    }
    best = row;
    bestDays = days;
  }
  return best;
}
