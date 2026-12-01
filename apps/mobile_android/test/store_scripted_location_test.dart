import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import '../integration_test/store/hero_route.dart';
import '../integration_test/store/scripted_location.dart';

// The one location source the live-run panel and the App Preview both record
// on (assets/store/README.md). Their claims and their cut assume its cadence:
// the route's start at once, then a fix a second, metresPerSecond further on.

double _metresBetween(Position a, Position b) => Geolocator.distanceBetween(
    a.latitude, a.longitude, b.latitude, b.longitude);

void main() {
  test('along interpolates the 20 m route points and heads along the segment',
      () {
    final start = ScriptedLocation.along(0);
    expect(start.latitude, kHeroRoute[0].$1);
    expect(start.longitude, kHeroRoute[0].$2);
    expect(start.altitude, kHeroRoute[0].$3);

    final mid = ScriptedLocation.along(30);
    expect(mid.latitude,
        closeTo((kHeroRoute[1].$1 + kHeroRoute[2].$1) / 2, 1e-9));
    expect(mid.longitude,
        closeTo((kHeroRoute[1].$2 + kHeroRoute[2].$2) / 2, 1e-9));

    // The first leg runs south from Columbus Circle.
    expect(start.heading, inInclusiveRange(150, 200));
    expect(start.accuracy, 4);
    expect(start.altitudeAccuracy, greaterThan(0));
    expect(start.headingAccuracy, greaterThan(0));
    expect(start.speed, kLiveRunMetresPerSecond);
  });

  test('along wraps past the end of the loop back to its start', () {
    final lap = (kHeroRoute.length - 1) * 20.0;
    final again = ScriptedLocation.along(lap + 30);
    final first = ScriptedLocation.along(30);
    expect(again.latitude, closeTo(first.latitude, 1e-9));
    expect(again.longitude, closeTo(first.longitude, 1e-9));
  });

  test('listening starts the fixes: the start at once, then one a second', () {
    fakeAsync((async) {
      final source = ScriptedLocation();
      final fixes = <Position>[];
      final sub = source.getPositionStream().listen(fixes.add);
      async.flushMicrotasks();
      expect(fixes, hasLength(1));
      expect(source.metres, 0);

      async.elapse(const Duration(seconds: 10));
      expect(fixes, hasLength(11));
      expect(source.sent, 11);
      expect(source.metres, 30);
      for (var i = 1; i < fixes.length; i++) {
        expect(_metresBetween(fixes[i - 1], fixes[i]),
            closeTo(kLiveRunMetresPerSecond, 0.5));
      }
      Position? here;
      source.getCurrentPosition().then((p) => here = p);
      async.flushMicrotasks();
      expect(_metresBetween(here!, fixes.last), lessThan(0.01));

      sub.cancel();
      source.dispose();
      async.flushMicrotasks();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('startOnListen: false holds the fixes back until start, and stop ends '
      'them', () {
    fakeAsync((async) {
      final source = ScriptedLocation(startOnListen: false);
      final fixes = <Position>[];
      final sub = source.getPositionStream().listen(fixes.add);
      async.elapse(const Duration(seconds: 5));
      expect(fixes, isEmpty);

      source.start();
      source.start();
      async.flushMicrotasks();
      expect(fixes, hasLength(1));
      async.elapse(const Duration(seconds: 2));
      expect(fixes, hasLength(3));

      source.stop();
      async.elapse(const Duration(seconds: 3));
      expect(fixes, hasLength(3));

      sub.cancel();
      source.dispose();
      async.flushMicrotasks();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('install swaps the platform in and hands back the one it replaced',
      () async {
    final before = GeolocatorPlatform.instance;
    final source = ScriptedLocation();
    final previous = ScriptedLocation.install(source);
    expect(previous, same(before));
    expect(GeolocatorPlatform.instance, same(source));
    expect(await source.checkPermission(), LocationPermission.always);
    expect(await source.isLocationServiceEnabled(), isTrue);
    GeolocatorPlatform.instance = previous;
  });
}
