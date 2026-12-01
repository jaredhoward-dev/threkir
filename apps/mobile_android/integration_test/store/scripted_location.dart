import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';

import 'hero_route.dart';

/// The store captures' one location source, shared by the live-run panel
/// (store_screenshots_capture.dart) and the App Preview footage
/// (app_preview_capture.dart): the device's location platform, replaced for
/// the capture by one that walks [kHeroRoute] at a runner's pace, one fix a
/// second, in real time. The recorder, the live map and the stats panel then
/// run unchanged on fixes the same on the Android emulator and the iOS
/// simulator, with no permission prompt, no emulator geo commands and no
/// foreground service: the captures film the screen a runner sees, not a
/// mocked widget. [install] swaps it in and returns the platform it replaced,
/// which [GeolocatorPlatform.instance] is set back to after the capture.
///
/// The fixes start when the position stream is first listened to, or, with
/// `startOnListen: false`, when the capture calls [start] (the App Preview
/// holds them back until its recording scene). The first fix is the route's
/// start, sent at once; fix n follows n seconds later, n x [metresPerSecond]
/// along the loop, which wraps back to the start past its end.
class ScriptedLocation extends GeolocatorPlatform {
  ScriptedLocation({
    this.metresPerSecond = kLiveRunMetresPerSecond,
    this.startOnListen = true,
  });

  final double metresPerSecond;
  final bool startOnListen;
  StreamController<Position>? _out;
  Timer? _timer;

  /// Fixes sent so far.
  int sent = 0;

  /// How far along the route the last fix sent was, in metres: the distance
  /// the recorder has been fed.
  double get metres => sent == 0 ? 0 : (sent - 1) * metresPerSecond;

  static GeolocatorPlatform install(ScriptedLocation source) {
    final previous = GeolocatorPlatform.instance;
    GeolocatorPlatform.instance = source;
    return previous;
  }

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationAccuracyStatus> getLocationAccuracy() async =>
      LocationAccuracyStatus.precise;

  @override
  Future<Position?> getLastKnownPosition(
          {bool forceLocationManager = false}) async =>
      along(0);

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async =>
      along(metres);

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    _out ??= StreamController<Position>.broadcast(
        onListen: startOnListen ? start : null);
    return _out!.stream;
  }

  /// Send the route's first fix now and one a second after it. A second call
  /// while running does nothing.
  void start() {
    if (_timer != null) return;
    _out ??= StreamController<Position>.broadcast();
    _send();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _send());
  }

  void _send() {
    _out?.add(along(sent * metresPerSecond, speed: metresPerSecond));
    sent++;
  }

  /// Stop sending fixes; the stream stays open.
  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Stop the fixes and close the stream. The close is not awaited: its
  /// future waits on the done event reaching every listener, which a
  /// listener that has gone away never acknowledges.
  void dispose() {
    stop();
    _out?.close();
    _out = null;
  }

  /// The fix [metres] along the loop, with the 20 m spacing of [kHeroRoute]
  /// interpolated and the heading of the segment it is on, as a 4 m accurate
  /// fix moving at [speed] and stamped now.
  static Position along(double metres,
      {double speed = kLiveRunMetresPerSecond}) {
    final step = metres / 20;
    final i = step.floor() % (kHeroRoute.length - 1);
    final t = step - step.floor();
    final (lat0, lng0, alt0) = kHeroRoute[i];
    final (lat1, lng1, alt1) = kHeroRoute[i + 1];
    final heading = (math.atan2((lng1 - lng0) * math.cos(lat0 * math.pi / 180),
                    lat1 - lat0) *
                180 /
                math.pi +
            360) %
        360;
    return Position(
      latitude: lat0 + (lat1 - lat0) * t,
      longitude: lng0 + (lng1 - lng0) * t,
      altitude: alt0 + (alt1 - alt0) * t,
      altitudeAccuracy: 2,
      accuracy: 4,
      heading: heading,
      headingAccuracy: 5,
      speed: speed,
      speedAccuracy: 0.5,
      timestamp: DateTime.now(),
    );
  }
}

/// 3 m/s, a 5:33/km runner: the hero run's flat pace.
const kLiveRunMetresPerSecond = 3.0;

/// How long the live-run capture lets the run go before it photographs it:
/// long enough for a trace a viewer reads as a route (about 555 m) and a
/// clock past three minutes.
const kLiveRunDuration = Duration(seconds: 185);
