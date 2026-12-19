import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:run_recorder/run_recorder.dart';

class _FakeClock extends Stopwatch {
  Duration _value = Duration.zero;
  void advance(Duration by) => _value += by;
  @override
  Duration get elapsed => _value;
}

/// A battery the test sets, read through the recorder's injected reader.
class _Battery {
  int level = 80;
  bool charging = false;
  bool? powerSave = false;
  int reads = 0;
  Object? error;
  Completer<BatteryReading?>? hang;

  Future<BatteryReading?> read() {
    reads++;
    final e = error;
    if (e != null) throw e;
    final h = hang;
    if (h != null) return h.future;
    return Future.value(BatteryReading(
      levelPct: level,
      charging: charging,
      powerSave: powerSave,
    ));
  }
}

void main() {
  const s = Duration(seconds: 1);
  const min = Duration(minutes: 1);

  BatteryReading reading(int pct, {bool charging = false, bool? powerSave}) =>
      BatteryReading(levelPct: pct, charging: charging, powerSave: powerSave);

  group('BatteryDrainAccumulator', () {
    test('needs a start and an end reading', () {
      final a = BatteryDrainAccumulator();
      expect(a.toMetadata(), isNull);
      a.tick(min, sparse: false, foreground: true);
      expect(a.toMetadata(), isNull);
      a.addReading(reading(90), min);
      expect(a.toMetadata(), isNull);
      a.addReading(reading(88), min * 31);
      expect(a.toMetadata(), {
        'start_pct': 90,
        'end_pct': 88,
        'wall_s': 1800,
        'sparse_s': 0,
        'foreground_s': 1800,
        'charged': false,
      });
    });

    test('splits the time between readings by receiver rate and foreground',
        () {
      final a = BatteryDrainAccumulator()
        ..addReading(reading(100, powerSave: false), Duration.zero)
        // 10 min at full rate in the foreground.
        ..tick(min * 10, sparse: false, foreground: true)
        // 20 min sparse in the background.
        ..tick(min * 30, sparse: true, foreground: false)
        // 30 min sparse in the foreground.
        ..tick(min * 60, sparse: true, foreground: true)
        ..addReading(reading(91), min * 60);
      expect(a.toMetadata(), {
        'start_pct': 100,
        'end_pct': 91,
        'wall_s': 3600,
        'sparse_s': 3000,
        'foreground_s': 2400,
        'charged': false,
        'power_save': false,
      });
    });

    test('counts nothing before the first reading or after the last', () {
      final a = BatteryDrainAccumulator()
        ..tick(min * 5, sparse: true, foreground: true)
        ..addReading(reading(70), min * 5)
        ..tick(min * 15, sparse: true, foreground: true)
        ..addReading(reading(69), min * 15)
        ..tick(min * 40, sparse: true, foreground: true);
      final m = a.toMetadata()!;
      expect(m['wall_s'], 600);
      expect(m['sparse_s'], 600);
      expect(m['foreground_s'], 600);
    });

    test('a reading between ticks is credited under the state last ticked',
        () {
      final a = BatteryDrainAccumulator()
        ..addReading(reading(70), Duration.zero)
        ..tick(s * 10, sparse: true, foreground: false)
        ..addReading(reading(70), s * 40);
      final m = a.toMetadata()!;
      expect(m['wall_s'], 40);
      expect(m['sparse_s'], 40);
      expect(m['foreground_s'], 0);
    });

    test('charged when a reading says so or the level rises', () {
      final plugged = BatteryDrainAccumulator()
        ..addReading(reading(50), Duration.zero)
        ..addReading(reading(50, charging: true), min)
        ..addReading(reading(49), min * 2);
      expect(plugged.toMetadata()!['charged'], isTrue);

      final atStart = BatteryDrainAccumulator()
        ..addReading(reading(50, charging: true), Duration.zero)
        ..addReading(reading(49), min);
      expect(atStart.toMetadata()!['charged'], isTrue);

      final rose = BatteryDrainAccumulator()
        ..addReading(reading(50), Duration.zero)
        ..addReading(reading(52), min)
        ..addReading(reading(48), min * 2);
      expect(rose.toMetadata()!['charged'], isTrue);

      final fell = BatteryDrainAccumulator()
        ..addReading(reading(50), Duration.zero)
        ..addReading(reading(50), min)
        ..addReading(reading(48), min * 2);
      expect(fell.toMetadata()!['charged'], isFalse);
    });

    test('power_save is the start reading\'s, and only when it was reported',
        () {
      final on = BatteryDrainAccumulator()
        ..addReading(reading(50, powerSave: true), Duration.zero)
        ..addReading(reading(49, powerSave: false), min);
      expect(on.toMetadata()!['power_save'], isTrue);

      final unknown = BatteryDrainAccumulator()
        ..addReading(reading(50), Duration.zero)
        ..addReading(reading(49, powerSave: true), min);
      expect(unknown.toMetadata()!.containsKey('power_save'), isFalse);
    });

    test('drops a level outside 0..100 and a reading older than the last',
        () {
      final a = BatteryDrainAccumulator()
        ..addReading(reading(-1), Duration.zero)
        ..addReading(reading(101), s)
        ..addReading(reading(60), min)
        ..addReading(reading(40), s * 30)
        ..addReading(reading(58), min * 11);
      expect(a.readings, 2);
      expect(a.toMetadata(), {
        'start_pct': 60,
        'end_pct': 58,
        'wall_s': 600,
        'sparse_s': 0,
        'foreground_s': 600,
        'charged': false,
      });
    });

    test('rounds to whole seconds', () {
      final a = BatteryDrainAccumulator()
        ..addReading(reading(60), Duration.zero)
        ..tick(const Duration(milliseconds: 1400),
            sparse: true, foreground: false)
        ..addReading(reading(60), const Duration(milliseconds: 2600));
      final m = a.toMetadata()!;
      expect(m['wall_s'], 3);
      expect(m['sparse_s'], 3);
      expect(m['foreground_s'], 0);
    });
  });

  group('RunRecorder battery', () {
    late _FakeClock clock;
    late _Battery battery;

    setUp(() {
      clock = _FakeClock();
      battery = _Battery();
    });

    RunRecorder recorder({
      Stream<Position> Function(Duration interval)? gnssPositions,
    }) =>
        RunRecorder(
          sourceClock: clock,
          batteryReader: battery.read,
          gnssPositions: gnssPositions,
        )..debugPrepareWithoutStream();

    /// The 1 s timer's battery work over [span], without waiting it out.
    Future<void> run(RunRecorder r, Duration span) async {
      for (var i = 0; i < span.inSeconds; i++) {
        clock.advance(s);
        r.debugBatteryTick();
      }
      await pumpEventQueue();
    }

    test('reads at the start, every five minutes and at stop', () async {
      final r = recorder();
      r.begin();
      await pumpEventQueue();
      expect(battery.reads, 1);
      await run(r, min * 4 + s * 59);
      expect(battery.reads, 1);
      await run(r, s);
      expect(battery.reads, 2);
      await run(r, min * 5);
      expect(battery.reads, 3);
      battery.level = 77;
      await run(r, min * 2);
      final saved = await r.stop();
      expect(battery.reads, 4);
      expect(saved.metadata?['battery'], {
        'start_pct': 80,
        'end_pct': 77,
        'wall_s': 720,
        'sparse_s': 0,
        'foreground_s': 720,
        'charged': false,
        'power_save': false,
      });
    });

    test('the time runs through a pause', () async {
      final r = recorder();
      r.begin();
      await pumpEventQueue();
      await run(r, min * 10);
      r.pause();
      await run(r, min * 20);
      r.resume();
      await run(r, min * 10);
      final saved = await r.stop();
      expect(saved.metadata?['battery']['wall_s'], 2400);
    });

    test('counts the seconds the receiver was asked for a sparse interval',
        () async {
      final streams = <StreamController<Position>>[];
      final r = recorder(gnssPositions: (_) {
        final c = StreamController<Position>();
        streams.add(c);
        return c.stream;
      });
      r.begin();
      await pumpEventQueue();
      await run(r, min * 10);
      r.setReceiverFixInterval(const Duration(seconds: 5));
      await run(r, min * 25);
      r.setReceiverFixInterval(const Duration(seconds: 1));
      await run(r, min * 5);
      final m = (await r.stop()).metadata?['battery'] as Map;
      expect(m['wall_s'], 2400);
      expect(m['sparse_s'], 1500);
      for (final c in streams) {
        await c.close();
      }
    });

    test('counts foreground time from setAppForeground, exact to the change',
        () async {
      final r = recorder();
      r.begin();
      await pumpEventQueue();
      await run(r, min * 10);
      r.setAppForeground(false);
      // No tick lands while the app is away: the whole gap is still
      // background time when the return is reported before the next tick.
      clock.advance(min * 20);
      r.setAppForeground(true);
      await run(r, min * 5);
      final m = (await r.stop()).metadata?['battery'] as Map;
      expect(m['wall_s'], 2100);
      expect(m['foreground_s'], 900);
    });

    test('a treadmill run still records, with no sparse time', () async {
      final streams = <StreamController<Position>>[];
      final r = recorder(gnssPositions: (_) {
        final c = StreamController<Position>();
        streams.add(c);
        return c.stream;
      });
      r.begin();
      await pumpEventQueue();
      r.setReceiverFixInterval(const Duration(seconds: 5));
      r.setTreadmillSample(3, totalDistanceMetres: 10);
      expect(r.debugTreadmillMode, isTrue);
      battery.level = 79;
      await run(r, min * 30);
      final saved = await r.stop();
      expect(saved.metadata?['indoor_source'], 'treadmill');
      expect(saved.metadata?['battery'], {
        'start_pct': 80,
        'end_pct': 79,
        'wall_s': 1800,
        'sparse_s': 0,
        'foreground_s': 1800,
        'charged': false,
        'power_save': false,
      });
      for (final c in streams) {
        await c.close();
      }
    });

    test('a session resumed after a process kill writes no battery key',
        () async {
      final r = RunRecorder(sourceClock: clock, batteryReader: battery.read)
        ..debugResumeWithoutStream(
          track: const [],
          distanceMetres: 1000,
          elapsed: const Duration(minutes: 20),
          startedAt: DateTime(2026, 4, 10, 10),
        );
      await run(r, min * 12);
      final saved = await r.stop();
      expect(battery.reads, 0);
      expect(saved.metadata?['battery'], isNull);
    });

    test('no reader leaves the key off', () async {
      final r = RunRecorder(sourceClock: clock)..debugPrepareWithoutStream();
      r.begin();
      await run(r, min * 6);
      expect((await r.stop()).metadata?['battery'], isNull);
    });

    test('a reader that throws never fails the start or the save', () async {
      battery.error = StateError('no battery');
      final r = recorder();
      r.begin();
      expect(r.recording, isTrue);
      await run(r, min * 6);
      final saved = await r.stop();
      expect(battery.reads, 3);
      expect(saved.metadata?['battery'], isNull);
    });

    test('a failed start reading starts the summary at the next one',
        () async {
      battery.error = StateError('not yet');
      final r = recorder();
      r.begin();
      await pumpEventQueue();
      battery.error = null;
      await run(r, min * 5);
      battery.level = 78;
      await run(r, min * 3);
      final m = (await r.stop()).metadata?['battery'] as Map;
      expect(m['start_pct'], 80);
      expect(m['end_pct'], 78);
      expect(m['wall_s'], 180);
      expect(m['foreground_s'], 180);
    });

    test('a null reading is no reading', () async {
      final r = RunRecorder(
        sourceClock: clock,
        batteryReader: () async => null,
      )..debugPrepareWithoutStream();
      r.begin();
      await run(r, min * 6);
      expect((await r.stop()).metadata?['battery'], isNull);
    });

    test('a reader that hangs at stop costs one second, not the save',
        () async {
      final r = recorder();
      r.begin();
      await pumpEventQueue();
      battery.level = 76;
      await run(r, min * 5);
      battery.level = 70;
      battery.hang = Completer<BatteryReading?>();
      await run(r, min * 2);
      final watch = Stopwatch()..start();
      final saved = await r.stop();
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
      // The summary ends on the last reading that did arrive.
      expect(saved.metadata?['battery'], {
        'start_pct': 80,
        'end_pct': 76,
        'wall_s': 300,
        'sparse_s': 0,
        'foreground_s': 300,
        'charged': false,
        'power_save': false,
      });
    });

    test('a reader that hangs at the start never holds up recording',
        () async {
      battery.hang = Completer<BatteryReading?>();
      final r = recorder();
      r.begin();
      expect(r.recording, isTrue);
      await run(r, min * 11);
      // One read in flight for the session; no pile-up behind it.
      expect(battery.reads, 1);
      final saved = await r.stop();
      expect(saved.metadata?['battery'], isNull);
      // The late answer lands on a finished session and is dropped.
      battery.hang!.complete(const BatteryReading(levelPct: 80, charging: false));
      await pumpEventQueue();
    });

    test('a second recording starts its own summary', () async {
      final r = recorder();
      r.begin();
      await pumpEventQueue();
      await run(r, min * 5);
      await r.stop();
      r.debugPrepareWithoutStream();
      battery.level = 60;
      r.begin();
      await pumpEventQueue();
      battery.level = 59;
      await run(r, min * 2);
      final m = (await r.stop()).metadata?['battery'] as Map;
      expect(m['start_pct'], 60);
      expect(m['end_pct'], 59);
      expect(m['wall_s'], 120);
    });
  });
}
