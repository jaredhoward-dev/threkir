import 'package:flutter_test/flutter_test.dart';

import '../lib/app_version_policy.dart';

void main() {
  group('parseAppVersion', () {
    test('reads major, minor and patch, a missing part reading 0', () {
      expect(parseAppVersion('1.37.0'), [1, 37, 0]);
      expect(parseAppVersion('1.37'), [1, 37, 0]);
      expect(parseAppVersion('2'), [2, 0, 0]);
      expect(parseAppVersion(' 1.0.35 '), [1, 0, 35]);
    });

    test('ignores a build number and a pre-release tag', () {
      expect(parseAppVersion('1.37.0+45'), [1, 37, 0]);
      expect(parseAppVersion('1.37.0-beta.1'), [1, 37, 0]);
      expect(parseAppVersion('1.37.0-rc1+9'), [1, 37, 0]);
    });

    test('anything else is unreadable', () {
      for (final bad in [
        null,
        '',
        'latest',
        'v1.37.0',
        '1.37.0.1',
        '1..0',
        '1.x',
        '+45',
        '1234567.0.0',
      ]) {
        expect(parseAppVersion(bad), isNull, reason: '$bad');
      }
    });
  });

  group('compareAppVersions', () {
    test('compares as numbers, not as text', () {
      expect(compareAppVersions('1.10.0', '1.9.0'), greaterThan(0));
      expect(compareAppVersions('1.9.9', '1.10.0'), lessThan(0));
      expect(compareAppVersions('1.37', '1.37.0'), 0);
      expect(compareAppVersions('1.37.0+50', '1.37.0'), 0);
      expect(compareAppVersions('2.0.0', '1.99.99'), greaterThan(0));
    });

    test('is null when either side is unreadable', () {
      expect(compareAppVersions('1.0.0', 'garbage'), isNull);
      expect(compareAppVersions(null, '1.0.0'), isNull);
    });
  });

  group('appUpdateRequirement', () {
    test('below the minimum is required', () {
      expect(
        appUpdateRequirement(
          installed: '1.29.4',
          minimum: '1.30.0',
          recommended: '1.37.0',
        ),
        AppUpdateRequirement.required,
      );
    });

    test('at or above the minimum and below the recommended is recommended',
        () {
      expect(
        appUpdateRequirement(
          installed: '1.30.0',
          minimum: '1.30.0',
          recommended: '1.37.0',
        ),
        AppUpdateRequirement.recommended,
      );
      expect(
        appUpdateRequirement(installed: '1.36.9', recommended: '1.37.0'),
        AppUpdateRequirement.recommended,
      );
    });

    test('at or above the recommended asks for nothing', () {
      expect(
        appUpdateRequirement(
          installed: '1.37.0',
          minimum: '1.30.0',
          recommended: '1.37.0',
        ),
        AppUpdateRequirement.none,
      );
      expect(
        appUpdateRequirement(installed: '1.38.0+12', recommended: '1.37.0'),
        AppUpdateRequirement.none,
      );
    });

    test('no policy asks for nothing', () {
      expect(
        appUpdateRequirement(installed: '0.1.0'),
        AppUpdateRequirement.none,
      );
    });

    test('malformed input never blocks', () {
      expect(
        appUpdateRequirement(installed: 'dev', minimum: '9.0.0'),
        AppUpdateRequirement.none,
        reason: 'an unreadable installed version',
      );
      expect(
        appUpdateRequirement(installed: null, minimum: '9.0.0'),
        AppUpdateRequirement.none,
        reason: 'no installed version',
      );
      expect(
        appUpdateRequirement(installed: '1.0.0', minimum: 'v9'),
        AppUpdateRequirement.none,
        reason: 'an unreadable minimum',
      );
      expect(
        appUpdateRequirement(
          installed: '1.0.0',
          minimum: 'v9',
          recommended: '1.2.0',
        ),
        AppUpdateRequirement.recommended,
        reason: 'an unreadable minimum still lets a readable recommendation through',
      );
    });
  });
}
