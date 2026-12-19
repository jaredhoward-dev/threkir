// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter_test/flutter_test.dart';

import '../lib/strava_gear.dart';

ShoeLike _shoe(
  String id, {
  String kind = 'shoe',
  String name = 'Daily trainer',
  String? brand,
  String? model,
  String? retiredAt,
}) =>
    (
      id: id,
      kind: kind,
      name: name,
      brand: brand,
      model: model,
      retiredAt: retiredAt,
    );

void main() {
  test('a shoe matches on its name, whatever the case and spacing', () {
    expect(
      matchStravaShoe(
          '  pegasus   39 ', [_shoe('a', name: 'Pegasus 39'), _shoe('b')]),
      'a',
    );
  });

  test('a shoe matches on its brand with its model or its name', () {
    final pair =
        _shoe('a', name: 'Old blue ones', brand: 'Nike', model: 'Pegasus 39');
    expect(matchStravaShoe('Nike Pegasus 39', [pair]), 'a');
    expect(matchStravaShoe('Nike Old Blue Ones', [pair]), 'a');
    expect(matchStravaShoe('Pegasus', [pair]), isNull,
        reason: 'part of a name is not the name');
  });

  test('a retired pair still owns the runs it was worn on', () {
    expect(
      matchStravaShoe(
          'Vaporfly', [_shoe('a', name: 'Vaporfly', retiredAt: '2021-01-01')]),
      'a',
    );
  });

  test('two pairs under one name resolve to the one in use, or to neither', () {
    final retired = _shoe('old', name: 'Ghost', retiredAt: '2020-01-01');
    expect(matchStravaShoe('Ghost', [retired, _shoe('new', name: 'Ghost')]),
        'new');
    expect(
      matchStravaShoe(
          'Ghost', [_shoe('x', name: 'Ghost'), _shoe('y', name: 'Ghost')]),
      isNull,
    );
  });

  test('a bike, a blank cell and an unknown name match nothing', () {
    expect(matchStravaShoe('Trek', [_shoe('a', name: 'Trek', kind: 'bike')]),
        isNull);
    for (final cell in [null, '', '   ', 'Somebody else’s']) {
      expect(matchStravaShoe(cell, [_shoe('a', name: '')]), isNull,
          reason: '$cell');
    }
  });

  test('a full-width name matches its ordinary spelling, as NFKC does on web',
      () {
    expect(matchStravaShoe('Ｐｅｇａｓｕｓ\u300039', [_shoe('a', name: 'Pegasus 39')]),
        'a');
  });

  test('a gear row reads into a shoe, and a row with no id is none', () {
    expect(
      shoeFromRow({
        'id': 'g1',
        'kind': 'shoe',
        'name': 'Ghost',
        'brand': 'Brooks',
        'model': null,
        'retired_at': null,
      }),
      (
        id: 'g1',
        kind: 'shoe',
        name: 'Ghost',
        brand: 'Brooks',
        model: null,
        retiredAt: null,
      ),
    );
    expect(shoeFromRow({'kind': 'shoe'}), isNull);
  });
}
