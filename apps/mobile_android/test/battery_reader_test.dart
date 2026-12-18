import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/battery_reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.fluttercommunity.plus/battery');

  void answer(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('batteryReadingFrom', () {
    test('only a discharging or unknown battery is not on outside power', () {
      bool charging(BatteryState s) =>
          batteryReadingFrom(level: 50, state: s).charging;
      expect(charging(BatteryState.discharging), isFalse);
      expect(charging(BatteryState.unknown), isFalse);
      expect(charging(BatteryState.charging), isTrue);
      expect(charging(BatteryState.full), isTrue);
      expect(charging(BatteryState.connectedNotCharging), isTrue);
    });

    test('carries the level and the battery saver switch', () {
      final r = batteryReadingFrom(
        level: 73,
        state: BatteryState.discharging,
        powerSave: true,
      );
      expect(r.levelPct, 73);
      expect(r.powerSave, isTrue);
      expect(
        batteryReadingFrom(level: 73, state: BatteryState.discharging)
            .powerSave,
        isNull,
      );
    });
  });

  group('readBattery', () {
    test('reads level, state and battery saver from the platform', () async {
      answer((call) async => switch (call.method) {
            'getBatteryLevel' => 64,
            'getBatteryState' => 'discharging',
            'isInBatterySaveMode' => true,
            _ => null,
          });
      final r = await readBattery();
      expect(r!.levelPct, 64);
      expect(r.charging, isFalse);
      expect(r.powerSave, isTrue);
    });

    test('a missing battery saver answer costs only that field', () async {
      answer((call) async => switch (call.method) {
            'getBatteryLevel' => 64,
            'getBatteryState' => 'charging',
            _ => throw PlatformException(code: 'UNAVAILABLE'),
          });
      final r = await readBattery();
      expect(r!.levelPct, 64);
      expect(r.charging, isTrue);
      expect(r.powerSave, isNull);
    });

    test('no level is an error for the recorder to log', () async {
      answer((call) async => throw PlatformException(code: 'UNAVAILABLE'));
      await expectLater(readBattery(), throwsA(isA<PlatformException>()));
    });
  });
}
