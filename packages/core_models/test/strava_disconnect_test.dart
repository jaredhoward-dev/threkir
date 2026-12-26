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

  test('only the two teardown codes leave the link in place', () {
    expect(isStravaDisconnectUnfinished('vault_cleanup_failed'), isTrue);
    expect(isStravaDisconnectUnfinished('stamp_failed'), isTrue);
    for (final code in [null, '', 'unauthorized', 'rate_limit_exceeded']) {
      expect(isStravaDisconnectUnfinished(code), isFalse, reason: '$code');
    }
  });
}
