import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

const _ok = ManualDurationResult.ok;
const _failed = ManualDurationResult.failed;

void main() {
  test('the bound is ten days and the hours box is wide enough to type it', () {
    expect(kMaxRunDurationS, 10 * 24 * 3600);
    expect('${kMaxRunDurationS ~/ 3600}'.length, kHoursMaxDigits);
    expect('59'.length, kMinutesSecondsMaxDigits);
    expect(kSlowPaceConfirmSecPerKm, 3600);
  });

  test('a typed duration sums its three boxes', () {
    expect(validateManualDuration('0', '21', '34'), _ok(1294));
    expect(validateManualDuration('', '21', ''), _ok(1260));
    expect(validateManualDuration(' 1 ', '', ''), _ok(3600));
  });

  test('the issue #1300 run — 12333 in the hours box — is refused', () {
    expect(validateManualDuration('12333', '21', '34'),
        _failed(ManualDurationError.tooLong));
  });

  test(
      'the bound itself is the repair placeholder and refused; '
      'one second under it is not', () {
    expect(validateManualDuration('239', '59', '59'), _ok(863999));
    expect(validateManualDuration('240', '0', '0'),
        _failed(ManualDurationError.tooLong));
    expect(validateManualDuration('112', '0', '0'), _ok(403200));
  });

  test('minutes and seconds are clock fields', () {
    expect(validateManualDuration('0', '60', '0'),
        _failed(ManualDurationError.minutesOutOfRange));
    expect(validateManualDuration('0', '0', '60'),
        _failed(ManualDurationError.secondsOutOfRange));
    expect(validateManualDuration('0', '59', '59'), _ok(3599));
  });

  test('an empty or all-zero duration is refused', () {
    expect(validateManualDuration('', '', ''),
        _failed(ManualDurationError.zero));
    expect(validateManualDuration('0', '00', '0'),
        _failed(ManualDurationError.zero));
  });

  test('anything but digits is invalid, never reinterpreted', () {
    expect(validateManualDuration('1.5', '', ''),
        _failed(ManualDurationError.invalid));
    expect(validateManualDuration('-1', '', ''),
        _failed(ManualDurationError.invalid));
    expect(validateManualDuration('', '3e1', ''),
        _failed(ManualDurationError.invalid));
  });

  test('a box too long for any integer type is out of range, not a crash', () {
    const huge = '99999999999999999999';
    expect(validateManualDuration(huge, '', ''),
        _failed(ManualDurationError.tooLong));
    expect(validateManualDuration('', huge, ''),
        _failed(ManualDurationError.minutesOutOfRange));
    expect(validateManualDuration('0000000000001', '', ''), _ok(3600));
  });

  test('isPlausibleRunDuration is 0 up to, not including, the bound', () {
    expect(isPlausibleRunDuration(0), isTrue);
    expect(isPlausibleRunDuration(863999), isTrue);
    expect(isPlausibleRunDuration(864000), isFalse);
    expect(isPlausibleRunDuration(44400094), isFalse);
    expect(isPlausibleRunDuration(-1), isFalse);
    expect(isPlausibleRunDuration(double.nan), isFalse);
  });

  test('isImplausiblySlow flags the typo, not a real slow effort', () {
    expect(isImplausiblySlow(1294, 2000), isFalse);
    expect(isImplausiblySlow(44400094, 2000), isTrue);
    expect(isImplausiblySlow(403200, 386243), isFalse);
    expect(isImplausiblySlow(3600, 1000), isFalse);
    expect(isImplausiblySlow(3601, 1000), isTrue);
  });

  test('isImplausiblySlow has no pace to judge without a distance or a duration',
      () {
    expect(isImplausiblySlow(3600, 0), isFalse);
    expect(isImplausiblySlow(0, 1000), isFalse);
  });

  test('the fastest plausible pace depends on the distance and the activity',
      () {
    // mcp_training_writes_test.sql pins the same cases on the SQL half.
    expect(fastestPlausibleSecPerKm('run', 399), 90);
    expect(fastestPlausibleSecPerKm('run', 400), 103);
    expect(fastestPlausibleSecPerKm('run', 5000), 145);
    expect(fastestPlausibleSecPerKm('stroller', 10000), 150);
    expect(fastestPlausibleSecPerKm('run', 21097.5), 155);
    expect(fastestPlausibleSecPerKm('run', 42195), 163);
    expect(fastestPlausibleSecPerKm('run', 100000), 210);
    expect(fastestPlausibleSecPerKm('run', 386243), 260);
    expect(fastestPlausibleSecPerKm('walk', 5000), 200);
    expect(fastestPlausibleSecPerKm('hike', 50000), 240);
    expect(fastestPlausibleSecPerKm('cycle', 10000), 36);
    expect(fastestPlausibleSecPerKm('cycle', 100000), 60);
  });

  test('isImpossiblyFast refuses a time nobody has run, not the bound itself',
      () {
    expect(isImpossiblyFast('run', 600, 5000), isTrue);
    expect(isImpossiblyFast('run', 724, 5000), isTrue);
    expect(isImpossiblyFast('run', 725, 5000), isFalse);
    expect(isImpossiblyFast('run', 7170, 42195), isFalse);
    expect(isImpossiblyFast('walk', 725, 5000), isTrue);
    expect(isImpossiblyFast('cycle', 600, 5000), isFalse);
    expect(isImpossiblyFast('run', 600, 0), isFalse);
    expect(isImpossiblyFast('run', 0, 5000), isFalse);
  });
}
