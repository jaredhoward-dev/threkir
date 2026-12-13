import 'package:core_models/core_models.dart' show HappeningNearRow;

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

final _calendarDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

DateTime? _utcDay(Object? value) {
  if (value is! String) return null;
  final m = _calendarDate.firstMatch(value);
  if (m == null) return null;
  final year = int.parse(m[1]!);
  final month = int.parse(m[2]!);
  final day = int.parse(m[3]!);
  final at = DateTime.utc(year, month, day);
  return at.year == year && at.month == month && at.day == day ? at : null;
}

/// The one row an established runner's Home shows as "This week near you"
/// (issue #1596), or null. An event qualifies when it starts in the next
/// seven days and its club is not one of [memberClubIds] (Home already shows
/// the runner's own clubs' events); a race when its date is today through
/// six days on, by [now]'s UTC calendar date. Earliest first, a race counting
/// as 00:00 UTC of its date; on a tie an event before a race, then by id.
/// Mirrors web `pickThisWeekNearYou`.
HappeningNearRow? pickThisWeekNearYou(
  List<HappeningNearRow> rows,
  DateTime now,
  Set<String> memberClubIds,
) {
  final nowUtc = now.toUtc();
  final weekEnd = now.toUtc().add(const Duration(days: 7));
  final today = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day);
  final lastDay = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day + 6);
  final candidates = <({HappeningNearRow row, DateTime at})>[];
  for (final r in rows) {
    if (r.fallback) continue;
    if (r.kind == 'event') {
      final at = r.startsAt?.toUtc();
      if (at == null || at.isBefore(nowUtc) || !at.isBefore(weekEnd)) continue;
      if (memberClubIds.contains(r.details['club_id'])) continue;
      candidates.add((row: r, at: at));
    } else if (r.kind == 'race') {
      final day = _utcDay(r.details['race_date']);
      if (day == null || day.isBefore(today) || day.isAfter(lastDay)) continue;
      candidates.add((row: r, at: day));
    }
  }
  if (candidates.isEmpty) return null;
  candidates.sort((a, b) {
    final t = a.at.compareTo(b.at);
    if (t != 0) return t;
    if (a.row.kind != b.row.kind) return a.row.kind == 'event' ? -1 : 1;
    return (a.row.id ?? '').compareTo(b.row.id ?? '');
  });
  return candidates.first.row;
}
