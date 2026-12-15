// ignore_for_file: avoid_relative_lib_imports
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/park_collections.dart';

// Mirrors apps/web/src/lib/parks/park_collections.test.ts case for case.
ParkRow park(
  String id,
  String name, {
  String? unitName,
  double? lat,
  double? lng,
}) =>
    ParkRow(
      id: id,
      slug: id,
      name: name,
      agency: 'nps',
      regionCode: 'US-VA',
      countryCode: 'US',
      timezone: 'America/New_York',
      centroidLat: lat,
      centroidLng: lng,
      isActive: true,
      createdAt: DateTime.utc(2026),
      kind: 'park',
      unitName: unitName,
    );

ParkCollectionUnitRow unit(
  String unitKey,
  String parkId, {
  bool open = true,
  String collection = 'c1',
}) =>
    ParkCollectionUnitRow(
      collectionId: collection,
      collectionSlug: collection,
      unitKey: unitKey,
      parkId: parkId,
      hasOpenCourse: open,
    );

ParkCollectionTickRow tick(
  String unitKey,
  String parkId,
  String doneAt, {
  String collection = 'c1',
}) =>
    ParkCollectionTickRow(
      collectionId: collection,
      unitKey: unitKey,
      parkId: parkId,
      doneAt: doneAt,
    );

final parks = [
  park('yell-1', 'Old Faithful, Yellowstone', unitName: 'Yellowstone'),
  park('yell-2', 'Canyon, Yellowstone', unitName: 'Yellowstone'),
  park('shen', 'Shenandoah'),
  park('acad', 'Acadia'),
];
final units = [
  unit('nps:yell', 'yell-1'),
  unit('nps:yell', 'yell-2'),
  unit('park:shen', 'shen'),
  unit('park:acad', 'acad', open: false),
];

void main() {
  test('checklistUnits folds rows that share a unit key into one named unit',
      () {
    final list = checklistUnits('c1', units, parks);
    expect(
      [for (final u in list) [u.unitKey, u.name, u.parks.length, u.hasOpenCourse]],
      [
        ['park:acad', 'Acadia', 1, false],
        ['park:shen', 'Shenandoah', 1, true],
        ['nps:yell', 'Yellowstone', 2, true],
      ],
    );
  });

  test(
      'checklistUnits orders units by name without regard to case, the same on every platform',
      () {
    final list = checklistUnits(
      'c1',
      [unit('park:z', 'z'), unit('park:a', 'a'), unit('park:m', 'm')],
      [park('z', 'zion'), park('a', 'Acadia'), park('m', 'mammoth cave')],
    );
    expect(list.map((u) => u.name).toList(),
        ['Acadia', 'mammoth cave', 'zion']);
  });

  test('checklistUnits ignores other collections and parks it was not given',
      () {
    final list = checklistUnits(
      'c1',
      [...units, unit('park:x', 'x'), unit('park:shen', 'shen', collection: 'c2')],
      parks,
    );
    expect([for (final u in list) u.unitKey],
        ['park:acad', 'park:shen', 'nps:yell']);
  });

  test('a tick marks its unit and links the park it was earned in, earliest first',
      () {
    final list = checklistUnits('c1', units, parks, [
      tick('nps:yell', 'yell-2', '2026-06-02T10:00:00Z'),
      tick('nps:yell', 'yell-1', '2026-05-01T10:00:00Z'),
      tick('park:shen', 'shen', '2026-07-01T10:00:00Z', collection: 'c2'),
    ]);
    final yell = list.firstWhere((u) => u.unitKey == 'nps:yell');
    expect(yell.doneAt, '2026-05-01T10:00:00Z');
    expect(yell.linkPark?.id, 'yell-1');
    final shen = list.firstWhere((u) => u.unitKey == 'park:shen');
    expect(shen.doneAt, isNull);
    expect(shen.linkPark?.id, 'shen');
  });

  test('collectionProgress leaves a closed unit out of the total unless it is done',
      () {
    expect(collectionProgress(checklistUnits('c1', units, parks)),
        const CollectionProgress(done: 0, total: 2));
    final done = checklistUnits(
        'c1', units, parks, [tick('park:acad', 'acad', '2026-01-01T00:00:00Z')]);
    expect(collectionProgress(done),
        const CollectionProgress(done: 1, total: 3));
  });

  test('progressFromRows matches collectionProgress without the parks', () {
    final ticks = [
      tick('nps:yell', 'yell-1', '2026-05-01T10:00:00Z'),
      tick('park:acad', 'acad', '2026-01-01T00:00:00Z'),
    ];
    expect(progressFromRows('c1', units, ticks),
        collectionProgress(checklistUnits('c1', units, parks, ticks)));
    expect(progressFromRows('c1', units, ticks),
        const CollectionProgress(done: 2, total: 3));
    expect(progressFromRows('c2', units, ticks),
        const CollectionProgress(done: 0, total: 0));
  });

  test('partOfCollections names the collections a park is in, with progress',
      () {
    const collections = [
      ParkCollection(id: 'c1', slug: 'national-parks', title: 'National parks'),
      ParkCollection(id: 'c2', slug: 'virginia', title: 'Virginia parks'),
    ];
    final all = [...units, unit('park:shen', 'shen', collection: 'c2')];
    final ticks = [
      tick('park:shen', 'shen', '2026-03-01T00:00:00Z'),
      tick('park:shen', 'shen', '2026-03-01T00:00:00Z', collection: 'c2'),
    ];
    expect(partOfCollections('shen', collections, all, ticks), const [
      PartOfLine(
          slug: 'national-parks',
          title: 'National parks',
          progress: CollectionProgress(done: 1, total: 2)),
      PartOfLine(
          slug: 'virginia',
          title: 'Virginia parks',
          progress: CollectionProgress(done: 1, total: 1)),
    ]);
    expect(partOfCollections('yell-2', collections, all, ticks), const [
      PartOfLine(
          slug: 'national-parks',
          title: 'National parks',
          progress: CollectionProgress(done: 1, total: 2)),
    ]);
    expect(partOfCollections('nowhere', collections, all, ticks), isEmpty);
  });

  test('parksNear filters by the radius, nearest first, skipping parks with no centroid',
      () {
    final near = [
      park('a', 'A', lat: 37.54, lng: -77.43),
      park('b', 'B', lat: 37.9, lng: -77.43),
      park('c', 'C', lat: 39.0, lng: -77.43),
      park('d', 'D'),
    ];
    const richmond = (lat: 37.54, lng: -77.43);
    expect([for (final n in parksNear(near, richmond, 50)) n.park.id], ['a', 'b']);
    expect([for (final n in parksNear(near, richmond, 25)) n.park.id], ['a']);
    expect([for (final n in parksNear(near, richmond, 200)) n.park.id],
        ['a', 'b', 'c']);
    final b = parksNear(near, richmond, 50)[1];
    expect(b.distanceM, allOf(greaterThan(39000), lessThan(41000)));
  });

  test('the radii are the four offered, default 50', () {
    expect(nearYouRadiiKm, [25, 50, 100, 200]);
    expect(nearYouRadiiKm, contains(nearYouDefaultRadiusKm));
  });

  test('tickedParkIds names the done parks once each, collection or not', () {
    final ids = tickedParkIds(const [
      ParkTickRow(parkId: 'yell-1', doneAt: '2026-05-01T10:00:00Z'),
      ParkTickRow(parkId: 'yell-1', doneAt: '2026-05-01T10:00:00Z'),
      ParkTickRow(parkId: 'fall-line-trail', doneAt: '2026-07-01T10:00:00Z'),
    ]);
    expect(ids.toList()..sort(), ['fall-line-trail', 'yell-1']);
    expect(tickedParkIds([]), isEmpty);
  });
}
