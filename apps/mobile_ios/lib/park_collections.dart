import 'package:core_models/core_models.dart'
    show
        ParkCollection,
        ParkCollectionTickRow,
        ParkCollectionUnitRow,
        ParkRow,
        ParkTickRow;

import 'run_stats.dart' show haversineMetres;

/// A collection's membership and progress on the client (issue #1586 S5,
/// decisions § 2901). Dart twin of `apps/web/src/lib/parks/park_collections.ts`
/// — keep in lockstep. What a collection ticks is a park UNIT, not a `parks`
/// row (§ 2890): the rows that share a `unit_key` are one entry on the
/// checklist, named by `unit_name` when a row of a multi-area unit carries
/// one, else by the row's own name. A unit none of whose parks has an open
/// course is listed but leaves the total, so a closed unit neither blocks the
/// checklist nor leaves it short by a unit nobody can run.

class ChecklistUnit {
  final String unitKey;
  String name;
  final List<ParkRow> parks;
  bool hasOpenCourse;

  /// The tick's time; null when the unit is not done.
  String? doneAt;

  /// The park the tick was earned in; the first park otherwise.
  ParkRow? linkPark;

  ChecklistUnit({
    required this.unitKey,
    required this.name,
    required this.parks,
    required this.hasOpenCourse,
    this.doneAt,
    this.linkPark,
  });
}

class CollectionProgress {
  final int done;
  final int total;

  const CollectionProgress({required this.done, required this.total});

  @override
  bool operator ==(Object other) =>
      other is CollectionProgress && other.done == done && other.total == total;

  @override
  int get hashCode => Object.hash(done, total);

  @override
  String toString() => 'CollectionProgress(done: $done, total: $total)';
}

/// The units of one collection, sorted by name.
List<ChecklistUnit> checklistUnits(
  String collectionId,
  List<ParkCollectionUnitRow> units,
  List<ParkRow> parks, [
  List<ParkCollectionTickRow> ticks = const [],
]) {
  final parkById = {for (final p in parks) p.id: p};
  final tickByUnit = <String, ParkCollectionTickRow>{};
  for (final t in ticks) {
    if (t.collectionId != collectionId) continue;
    final prev = tickByUnit[t.unitKey];
    if (prev == null || t.doneAt.compareTo(prev.doneAt) < 0) {
      tickByUnit[t.unitKey] = t;
    }
  }
  final out = <String, ChecklistUnit>{};
  for (final u in units) {
    final unitKey = u.unitKey;
    final parkId = u.parkId;
    if (u.collectionId != collectionId || unitKey == null || parkId == null) {
      continue;
    }
    final park = parkById[parkId];
    if (park == null) continue;
    final unit = out.putIfAbsent(
      unitKey,
      () => ChecklistUnit(
        unitKey: unitKey,
        name: park.unitName ?? park.name,
        parks: [],
        hasOpenCourse: false,
      ),
    );
    unit.parks.add(park);
    if (park.unitName != null) unit.name = park.unitName!;
    unit.hasOpenCourse = unit.hasOpenCourse || u.hasOpenCourse == true;
  }
  for (final unit in out.values) {
    final tick = tickByUnit[unit.unitKey];
    unit.doneAt = tick?.doneAt;
    unit.linkPark = (tick == null ? null : parkById[tick.parkId]) ??
        (unit.parks.isEmpty ? null : unit.parks.first);
  }
  return out.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Done over the units that count: a unit with no open course is outside the
/// total unless already done.
CollectionProgress collectionProgress(List<ChecklistUnit> units) {
  var done = 0;
  var total = 0;
  for (final u in units) {
    if (u.doneAt != null) {
      done += 1;
      total += 1;
    } else if (u.hasOpenCourse) {
      total += 1;
    }
  }
  return CollectionProgress(done: done, total: total);
}

/// Progress from the raw rows, without naming parks: the list and the strip.
CollectionProgress progressFromRows(
  String collectionId,
  List<ParkCollectionUnitRow> units,
  List<ParkCollectionTickRow> ticks,
) {
  final open = <String, bool>{};
  for (final u in units) {
    final unitKey = u.unitKey;
    if (u.collectionId != collectionId || unitKey == null) continue;
    open[unitKey] = (open[unitKey] ?? false) || u.hasOpenCourse == true;
  }
  final done = <String>{};
  for (final t in ticks) {
    if (t.collectionId == collectionId && open.containsKey(t.unitKey)) {
      done.add(t.unitKey);
    }
  }
  var total = done.length;
  for (final e in open.entries) {
    if (e.value && !done.contains(e.key)) total += 1;
  }
  return CollectionProgress(done: done.length, total: total);
}

class PartOfLine {
  final String slug;
  final String title;
  final CollectionProgress progress;

  const PartOfLine({
    required this.slug,
    required this.title,
    required this.progress,
  });

  @override
  bool operator ==(Object other) =>
      other is PartOfLine &&
      other.slug == slug &&
      other.title == title &&
      other.progress == progress;

  @override
  int get hashCode => Object.hash(slug, title, progress);

  @override
  String toString() => 'PartOfLine($slug, $title, $progress)';
}

/// The collections a park is a member of, each with the reader's progress:
/// the "Part of" line.
List<PartOfLine> partOfCollections(
  String parkId,
  List<ParkCollection> collections,
  List<ParkCollectionUnitRow> units,
  List<ParkCollectionTickRow> ticks,
) {
  final memberOf = {
    for (final u in units)
      if (u.parkId == parkId) u.collectionId,
  };
  return [
    for (final c in collections)
      if (memberOf.contains(c.id))
        PartOfLine(
          slug: c.slug,
          title: c.title,
          progress: progressFromRows(c.id, units, ticks),
        ),
  ];
}

/// The parks the reader has done, for the tick on a park card, list row or
/// pin: the rows of `park_ticks()`, a park with a course time that counts on
/// the boards whether or not any collection holds it (decisions § 2986).
Set<String> tickedParkIds(List<ParkTickRow> ticks) =>
    {for (final t in ticks) t.parkId};

const List<int> nearYouRadiiKm = [25, 50, 100, 200];
const int nearYouDefaultRadiusKm = 50;

class NearPark {
  final ParkRow park;
  final double distanceM;

  const NearPark({required this.park, required this.distanceM});
}

/// Parks within the radius of a place, nearest first; a park without a
/// centroid is never near.
List<NearPark> parksNear(
  List<ParkRow> parks,
  ({double lat, double lng}) place,
  int radiusKm,
) {
  final limit = radiusKm * 1000;
  final out = <NearPark>[];
  for (final park in parks) {
    final lat = park.centroidLat;
    final lng = park.centroidLng;
    if (lat == null || lng == null) continue;
    final d = haversineMetres(place.lat, place.lng, lat, lng);
    if (d <= limit) out.add(NearPark(park: park, distanceM: d));
  }
  return out..sort((a, b) => a.distanceM.compareTo(b.distanceM));
}
