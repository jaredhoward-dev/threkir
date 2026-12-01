import 'dart:async';

import 'package:geolocator/geolocator.dart';

import 'hero_route.dart';

/// The live-run capture's location source: the device's location platform,
/// replaced for the suite by one that walks [kHeroRoute] at a runner's pace,
/// one fix a second, in real time. The recorder, the live map and the stats
/// panel then run unchanged on fixes the same on the Android emulator and the
/// iOS simulator, with no permission prompt, no emulator geo commands and no
/// foreground service: the capture photographs the screen a runner sees a few
/// minutes into the loop, not a mocked widget. [install] swaps it in and
/// returns the platform it replaced, which [GeolocatorPlatform.instance] is
/// set back to after the capture.
class ScriptedLocation extends GeolocatorPlatform {
  ScriptedLocation({this.metresPerSecond = kLiveRunMetresPerSecond});

  final double metresPerSecond;
  StreamController<Position>? _out;
  Timer? _timer;

  /// Fixes sent so far.
  int sent = 0;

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
      _at(0);

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async =>
      _at(sent * metresPerSecond);

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    _out ??= StreamController<Position>.broadcast(onListen: _start);
    return _out!.stream;
  }

  void _start() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      _out?.add(_at(sent * metresPerSecond));
      sent++;
    });
  }

  Future<void> dispose() async {
    _timer?.cancel();
    _timer = null;
    await _out?.close();
    _out = null;
  }

  /// The point [metres] along the loop, with the 20 m spacing of
  /// [kHeroRoute] interpolated, as a 4 m accurate fix stamped now.
  Position _at(double metres) {
    final step = metres / 20;
    final i = step.floor() % (kHeroRoute.length - 1);
    final t = step - step.floor();
    final a = kHeroRoute[i];
    final b = kHeroRoute[i + 1];
    return Position(
      latitude: a.$1 + (b.$1 - a.$1) * t,
      longitude: a.$2 + (b.$2 - a.$2) * t,
      altitude: a.$3 + (b.$3 - a.$3) * t,
      altitudeAccuracy: 3,
      accuracy: 4,
      heading: 0,
      headingAccuracy: 10,
      speed: metresPerSecond,
      speedAccuracy: 0.5,
      timestamp: DateTime.now(),
    );
  }
}

/// 3 m/s, a 5:33/km runner: the hero run's flat pace.
const kLiveRunMetresPerSecond = 3.0;

/// How long the capture lets the run go before it photographs it: long
/// enough for a trace a viewer reads as a route (about 540 m) and a clock
/// past three minutes.
const kLiveRunDuration = Duration(seconds: 185);
