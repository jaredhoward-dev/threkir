// The same cases as `apps/web/src/lib/settings/zone_changes.test.ts`.
import 'package:api_client/api_client.dart';
import 'package:test/test.dart';

Map<String, dynamic> _zone(num lat, [num radius = 200]) =>
    {'lat': lat, 'lng': 0, 'radius_m': radius};
Map<String, dynamic> _edit(List<num> from, List<num> next) => {
      'privacy_zones': [for (final l in next) _zone(l)],
      'privacy_zones_from': [for (final l in from) _zone(l)],
    };
List<Object?> _lats(Object? zones) =>
    [for (final z in zones! as List) (z as Map)['lat']];

void main() {
  test('a list edited from an old copy keeps zones added and removed elsewhere',
      () {
    final bag = {
      'privacy_zones': [_zone(1), _zone(7)],
    };
    final next = SettingsService.applyPrefsChanges(bag, _edit([1, 2], [1, 2, 8]));
    expect(_lats(next['privacy_zones']), [1, 7, 8]);
    expect(next.containsKey('privacy_zones_from'), isFalse);
    expect(
        _lats(SettingsService.applyPrefsChanges(
            bag, _edit([1], []))['privacy_zones']),
        [7]);
  });

  test('an edited zone is kept when it was removed elsewhere', () {
    expect(zonesChanged(<Object>[], [_zone(1)], [_zone(1, 300)]),
        [_zone(1, 300)]);
  });

  test('a list without the one it was edited from replaces the setting', () {
    expect(
        _lats(SettingsService.applyPrefsChanges({
          'privacy_zones': [_zone(7)],
        }, {
          'privacy_zones': [_zone(8)],
        })['privacy_zones']),
        [8]);
  });

  test('a radius under 100 m, or none, is 100 m, and a zone stored twice is one',
      () {
    final held = [
      {'lat': 1, 'lng': 0},
      _zone(2, 50),
      _zone(3),
      _zone(3),
    ];
    expect(zonesChanged(held, [_zone(1.0, 100.0), _zone(2, 100)], <Object>[]),
        [_zone(3)]);
  });

  test('an older unsent edit keeps what a newer stored one did not undo', () {
    expect(zonesLeft(_edit([1], [1, 7]), _edit([1, 7], [1, 7, 8])),
        _edit([1], [1, 7]));
    expect(zonesLeft(_edit([1], [1, 7]), _edit([1, 7], [1])), isNull);
    expect(zonesLeft(_edit([1, 7], [1]), _edit([1], [1, 7])), isNull);
    expect(
        zonesLeft({
          'privacy_zones': [_zone(7), _zone(9)],
        }, _edit([7, 9], [7])),
        {
          'privacy_zones': [_zone(7)],
          'privacy_zones_from': <Object>[],
        });
  });
}
