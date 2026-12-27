import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

void main() {
  test('only a confirmed or needless revoke is a plain disconnect', () {
    for (final deauth in ['ok', 'skipped']) {
      expect(stravaDisconnectOutcome({'ok': true, 'strava_deauth': deauth}),
          DisconnectOutcome.done);
    }
    expect(stravaDisconnectOutcome({'ok': true, 'strava_deauth': 'failed'}),
        DisconnectOutcome.grantMayRemain);
  });

  test('an answer that does not say is not read as confirmed', () {
    for (final data in [
      null,
      '',
      <Object>[],
      <String, Object>{},
      {'ok': true},
      {'strava_deauth': true},
      {'strava_deauth': 'OK'},
    ]) {
      expect(stravaDisconnectOutcome(data), DisconnectOutcome.grantMayRemain,
          reason: '$data');
    }
  });

  test('an end is told unless the runner made it, or has closed its notice',
      () {
    const at = '2026-12-20T10:00:00.123456+00:00';
    Map<String, dynamic> row(String? reason, {String? closed}) => {
          'disconnected_at': at,
          'disconnected_reason': reason,
          'end_dismissed_for': closed,
        };
    for (final reason in [
      'athlete_deauthorized',
      'invalid_grant',
      'unauthorized'
    ]) {
      expect(stravaEndToTell(row(reason)), (at: at, heldElsewhere: false));
    }
    expect(stravaEndToTell(row('duplicate_athlete')),
        (at: at, heldElsewhere: true));
    for (final reason in ['user_initiated', null]) {
      expect(stravaEndToTell(row(reason)), isNull, reason: '$reason');
    }
    expect(stravaEndToTell(row('invalid_grant', closed: at)), isNull);
    expect(
        stravaEndToTell(
            row('invalid_grant', closed: '2026-11-01T00:00:00+00:00')),
        (at: at, heldElsewhere: false),
        reason: 'a later end is told again');
    expect(stravaEndToTell({...row('invalid_grant'), 'disconnected_at': null}),
        isNull,
        reason: 'a live link has not ended');
    expect(stravaEndToTell(null), isNull);
  });

  test('only the two teardown codes leave the link in place', () {
    expect(isStravaDisconnectUnfinished('vault_cleanup_failed'), isTrue);
    expect(isStravaDisconnectUnfinished('stamp_failed'), isTrue);
    for (final code in [null, '', 'unauthorized', 'rate_limit_exceeded']) {
      expect(isStravaDisconnectUnfinished(code), isFalse, reason: '$code');
    }
  });
}
