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
