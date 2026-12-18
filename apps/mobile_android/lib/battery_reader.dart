import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:run_recorder/run_recorder.dart' show BatteryReading;

/// One reading of the phone's battery, handed to
/// `RunRecorder(batteryReader:)` for the `metadata.battery` summary
/// (docs/features/run_recording.md § Battery drain). Throws when the platform
/// has no level to give (a simulator, a device with no battery); the recorder
/// logs that and records nothing.
Future<BatteryReading?> readBattery() async {
  final battery = Battery();
  final level = await battery.batteryLevel;
  final state = await battery.batteryState;
  bool? powerSave;
  try {
    powerSave = await battery.isInBatterySaveMode;
  } catch (e) {
    debugPrint('battery saver state unavailable: $e');
  }
  return batteryReadingFrom(level: level, state: state, powerSave: powerSave);
}

/// Anything but [BatteryState.discharging] or an unknown state is on outside
/// power, [BatteryState.connectedNotCharging] included: a phone held at a
/// charge limit runs off the cable, so its level says nothing about drain.
BatteryReading batteryReadingFrom({
  required int level,
  required BatteryState state,
  bool? powerSave,
}) =>
    BatteryReading(
      levelPct: level,
      charging: state == BatteryState.charging ||
          state == BatteryState.full ||
          state == BatteryState.connectedNotCharging,
      powerSave: powerSave,
    );
