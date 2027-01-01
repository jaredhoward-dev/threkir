import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show UserDeviceSettingRow;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppMenuButton, AppTheme, EmptyState, ListSkeleton, PageHeader;
import 'package:shared_preferences/shared_preferences.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/screens/devices_screen.dart';
import '../lib/settings_sync.dart';
import 'app_font.dart';
import 'prompt_whole.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

Future<void> _pump(WidgetTester tester) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DevicesScreen(
        api: ApiClient(),
        currentDeviceId: 'this-device-id',
      ),
    ),
  );
}

class _DevicesApi extends ApiClient {
  @override
  Future<List<UserDeviceSettingRow>> fetchMyDevices() async => [
        UserDeviceSettingRow(
          userId: 'u',
          deviceId: 'this-device-id',
          platform: 'android',
          label: 'Pixel 9 Pro XL with a very long custom device name',
          prefs: const {
            'preferred_unit': 'mi',
            'push_subscription': {'endpoint': 'https://push.test/secret'},
            'not_in_this_build': 'x',
          },
          lastSeenAt: DateTime.now().subtract(const Duration(hours: 3)),
          updatedAt: DateTime.now(),
        ),
        UserDeviceSettingRow(
          userId: 'u',
          deviceId: 'watch',
          platform: 'wear_os',
          prefs: const {},
          lastSeenAt: DateTime.now().subtract(const Duration(days: 2)),
          updatedAt: DateTime.now(),
        ),
      ];
}

class _SwitchDevicesApi extends _DevicesApi {
  String? user = 'u';
  final Map<String, Object?> saved = {};
  List<String> get written => [...saved.keys];

  @override
  String? get userId => user;

  @override
  Future<void> setDeviceOverride({
    required String deviceId,
    required String platform,
    String? label,
    required String key,
    required Object? value,
  }) async =>
      saved[key] = value;
}

class _ThisPhoneApi extends _SwitchDevicesApi {
  int reads = 0;

  @override
  Future<List<UserDeviceSettingRow>> fetchMyDevices() {
    reads++;
    return super.fetchMyDevices();
  }
}

class _PhoneSettings extends SettingsService {
  _PhoneSettings({required this.offline})
      : super(deviceId: 'this-device-id', platform: 'android');

  final bool offline;
  final List<Map<String, dynamic>> writes = [];

  @override
  Future<void> updateDevice(Map<String, dynamic> changes) async =>
      writes.add(changes);

  @override
  bool isDeviceQueued(String key) =>
      offline && writes.any((w) => w.containsKey(key));
}

class _FailingDevicesApi extends ApiClient {
  bool fails = true;

  @override
  Future<List<UserDeviceSettingRow>> fetchMyDevices() async =>
      fails ? throw Exception('offline') : const [];
}

class _NoDevicesApi extends ApiClient {
  @override
  Future<List<UserDeviceSettingRow>> fetchMyDevices() async => const [];
}

void main() {
  setUpAll(_ensureSupabase);

  // decisions § 3524
  testWidgets('overrides saved after the account changed are not written to '
      'the next one\'s device', (tester) async {
    final api = _SwitchDevicesApi();
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DevicesScreen(api: api, currentDeviceId: 'this-device-id'),
    ));
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.tap(find.byType(AppMenuButton).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.devicesEditOverrides));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.settingsDevicesRemoveOverride));
    await tester.pump();
    api.user = 'v';
    await tester.tap(find.text(l10n.devicesSave));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(api.written, isEmpty);
    expect(find.text(l10n.devicesSaveFailed(l10n.accountChangedNotSaved)),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  for (final offline in [false, true]) {
    testWidgets(
        'an override cleared for this phone ${offline ? 'offline is said to '
            'wait here, and leaves the list' : 'goes through its own settings'}',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      final settings = _PhoneSettings(offline: offline);
      final sync = SettingsSyncService(
          preferences: prefs, serviceLoader: () async => settings);
      final api = _ThisPhoneApi();
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DevicesScreen(
            api: api, currentDeviceId: 'this-device-id', settingsSync: sync),
      ));
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(
          find.textContaining(l10n.devicesOverrideCount(1)), findsOneWidget);
      await tester.tap(find.byType(AppMenuButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.devicesEditOverrides));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.settingsDevicesRemoveOverride));
      await tester.pump();
      await tester.tap(find.text(l10n.devicesSave));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(settings.writes, [
        {'preferred_unit': null},
      ]);
      expect(api.written, isEmpty);
      expect(find.text(l10n.commonSavedOnPhone),
          offline ? findsOneWidget : findsNothing);
      expect(api.reads, offline ? 1 : 2);
      if (offline) {
        expect(
            find.textContaining(l10n.devicesOverrideCount(1)), findsNothing);
      }
      await tester.pump(const Duration(seconds: 7));
    });
  }

  testWidgets('a failed read is an error with Retry, never "no devices"',
      (tester) async {
    final api = _FailingDevicesApi();
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DevicesScreen(api: api, currentDeviceId: 'this-device-id'),
    ));
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.devicesLoadError), findsOneWidget);
    expect(find.byType(EmptyState), findsNothing);

    api.fails = false;
    await tester.tap(find.text(l10n.errorStateRetry));
    await tester.pumpAndSettle();
    expect(find.byType(EmptyState), findsOneWidget);
  });

  testWidgets('only settings with a name are counted and listed',
      (tester) async {
    final api = _SwitchDevicesApi();
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DevicesScreen(api: api, currentDeviceId: 'this-device-id'),
    ));
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.textContaining(l10n.devicesOverrideCount(1)), findsOneWidget);
    await tester.tap(find.byType(AppMenuButton).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.devicesEditOverrides));
    await tester.pumpAndSettle();
    expect(find.text(l10n.devicesKeyPreferredUnitLabel), findsOneWidget);
    expect(find.textContaining('push'), findsNothing);
    expect(find.textContaining('not_in_this_build'), findsNothing);

    await tester.tap(find.byTooltip(l10n.settingsDevicesRemoveOverride));
    await tester.pump();
    await tester.tap(find.text(l10n.devicesSave));
    await tester.pumpAndSettle();
    expect(api.written, ['preferred_unit']);
  });

  for (final (miles, unit, typed, stored, shown, max) in [
    (false, 'km', '0.5', 0.5, '0.50 km', '10'),
    (true, 'mi', '1', 1.609344, '1.00 mi', '6.2'),
  ]) {
    testWidgets('the voice interval is typed and read in $unit, stored in km',
        (tester) async {
      SharedPreferences.setMockInitialValues({'use_miles': miles});
      final prefs = Preferences();
      await prefs.init();
      registerActivePreferences(prefs);
      addTearDown(() async {
        SharedPreferences.setMockInitialValues({});
        final plain = Preferences();
        await plain.init();
        registerActivePreferences(plain);
      });
      final api = _SwitchDevicesApi();
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DevicesScreen(api: api, currentDeviceId: 'this-device-id'),
      ));
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(const Locale('en'));
      await tester.tap(find.byType(AppMenuButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.devicesEditOverrides));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.devicesAddOverride));
      await tester.pumpAndSettle();
      final interval = find.text('Voice feedback interval');
      await tester.ensureVisible(interval);
      await tester.tap(interval);
      await tester.pumpAndSettle();
      final shownUnit = find.ancestor(
          of: find.descendant(
              of: find.byType(TextField), matching: find.text(unit)),
          matching: find.byType(AnimatedOpacity));
      expect(tester.widget<AnimatedOpacity>(shownUnit.first).opacity, 1,
          reason: 'the unit is hidden until the field is tapped');
      for (final refused in ['0', '-1', '0.05', miles ? '6.3' : '10.1']) {
        await tester.enterText(find.byType(TextField), refused);
        await tester.tap(find.text(l10n.devicesAdd));
        await tester.pumpAndSettle();
        expect(find.text(l10n.prefsValueOutOfRange('0.1', max)), findsOneWidget,
            reason: '$refused $unit');
      }
      await tester.enterText(find.byType(TextField), typed);
      await tester.tap(find.text(l10n.devicesAdd));
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
      await tester.tap(find.text(l10n.devicesSave));
      await tester.pumpAndSettle();
      expect(api.saved['voice_feedback_interval_km'],
          moreOrLessEquals(stored, epsilon: 1e-9));
    });
  }

  // Issue #1374: a device row is a ListCard.row; a long name, the "this
  // device" pill and the last-seen line fit at the worst case.
  worstCaseTestWidgets('Devices', (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: DevicesScreen(api: _DevicesApi(), currentDeviceId: 'this-device-id'),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Pixel 9 Pro XL with a very long custom device name'),
        findsOneWidget);
  });

  group('DevicesScreen — initial render', () {
    testWidgets('renders the Signed-in devices app-bar title', (tester) async {
      await _pump(tester);
      expect(find.widgetWithText(PageHeader, 'Signed-in devices'),
          findsOneWidget);
    });

    testWidgets('first frame shows the list skeleton', (tester) async {
      await _pump(tester);
      expect(find.byType(ListSkeleton), findsOneWidget);
    });

    testWidgets('no devices is the shared EmptyState, not bare centred text',
        (tester) async {
      // Issue #1374 finding 5.
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DevicesScreen(
            api: _NoDevicesApi(), currentDeviceId: 'this-device-id'),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.byIcon(Icons.watch_outlined), findsOneWidget);
    });
  });

  group('overrideKeyRegistry', () {
    test('covers exactly the D + UD scoped keys from docs/backend/settings.md', () {
      // UD scope.
      final ud = [
        'preferred_unit',
        'default_activity_type',
        'map_style',
        'units_pace_format',
      ];
      // D scope.
      final d = [
        'voice_feedback_enabled',
        'voice_feedback_interval_km',
        'haptic_feedback_enabled',
        'keep_screen_on',
      ];
      final expected = {...ud, ...d};
      final actual = overrideKeyRegistry.map((s) => s.key).toSet();
      expect(actual, expected,
          reason: 'registry must include every D/UD key from settings.md '
              'and exclude purely-universal keys (hr_zones, weekly goal, '
              'privacy_default, etc.) that have no device-scope semantics');
    });

    test('every setting the registry scopes to a device has a name', () {
      const notASetting = {'push_subscription', 'safety_nudge_dismissed_at'};
      final scoped = {
        for (final line
            in File('../../docs/backend/settings.md').readAsLinesSync())
          if (line.split(RegExp(r'(?<!\\)\|')) case final cells
              when cells.length > 3 &&
                  const {'D', 'UD'}.contains(cells[3].trim()))
            cells[1].trim().replaceAll('`', ''),
      };
      expect(scoped.length, greaterThan(10));
      for (final locale in AppLocalizations.supportedLocales) {
        final l10n = lookupAppLocalizations(locale);
        expect({
          for (final key in scoped)
            if (devicePrefName(l10n, key) == null) key
        }, notASetting);
      }
    });

    test('the spoken cues say how many are off', () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      String cues(Map<String, dynamic> v) =>
          overrideValueLabel(l10n, 'voice_cue_types', v);
      expect(cues({}), 'On');
      expect(cues({'splits': true}), 'On');
      expect(cues({'splits': false, 'off_route': true, 'guided_run': false}),
          '2 off');
    });

    test('a stored value reads as Settings names it', () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(overrideValueLabel(l10n, 'voice_feedback_enabled', true), 'On');
      expect(overrideValueLabel(l10n, 'keep_screen_on', false), 'Off');
      expect(overrideValueLabel(l10n, 'preferred_unit', 'mi'), 'Miles');
      for (final locale in AppLocalizations.supportedLocales) {
        final l = lookupAppLocalizations(locale);
        for (final s in overrideKeyRegistry) {
          for (final o in s.options ?? const <String>[]) {
            if (o == 'mph') continue; // its own name everywhere
            expect(overrideValueLabel(l, s.key, o), isNot(o),
                reason: '${s.key}: $o has no name in $locale');
          }
        }
      }
    });

    test('a setting nothing reads is not offered', () {
      expect([for (final s in overrideKeyRegistry) if (!s.offered) s.key],
          ['units_pace_format']);
    });

    test('every spec resolves a non-empty localized label + hint in every '
        'locale', () {
      // The registry carries l10n key identifiers, not strings (issue #666
      // U4). overrideKeyText falls back to the raw identifier for an unknown
      // key, so equality with the identifier means the switch is missing a
      // case — an untranslatable spec.
      for (final locale in AppLocalizations.supportedLocales) {
        final l10n = lookupAppLocalizations(locale);
        for (final s in overrideKeyRegistry) {
          final label = overrideKeyLabel(l10n, s);
          expect(label.trim(), isNotEmpty,
              reason: '${s.key} must resolve a UI label in $locale');
          expect(label, isNot(s.labelKey),
              reason: '${s.key} labelKey "${s.labelKey}" fell back to the '
                  'raw identifier in $locale — add it to overrideKeyText');
          final hint = overrideKeyHint(l10n, s);
          expect(hint.trim(), isNotEmpty,
              reason: '${s.key} must resolve a hint in $locale');
          expect(hint, isNot(s.hintKey),
              reason: '${s.key} hintKey "${s.hintKey}" fell back to the '
                  'raw identifier in $locale — add it to overrideKeyText');
        }
      }
    });

    test('enum specs always declare a non-empty options list', () {
      for (final s in overrideKeyRegistry.where((s) => s.kind == 'enum')) {
        expect(s.options, isNotNull,
            reason: 'enum-kind spec ${s.key} must declare options');
        expect(s.options, isNotEmpty,
            reason: 'enum-kind spec ${s.key} must have at least one option');
      }
    });

    test('non-enum specs do not declare options', () {
      for (final s in overrideKeyRegistry.where((s) => s.kind != 'enum')) {
        expect(s.options, isNull,
            reason: '${s.kind}-kind spec ${s.key} should not declare options');
      }
    });

    test('every spec.kind is one of the editor-supported types', () {
      const supported = {'bool', 'enum', 'int', 'distance'};
      for (final s in overrideKeyRegistry) {
        expect(supported.contains(s.kind), isTrue,
            reason: '${s.key} kind="${s.kind}" must be one of $supported '
                '(those are the only branches _AddOverrideSheet._buildEditor '
                'handles)');
      }
    });
  });

  for (final scale in kPromptTextScales) {
    testWidgets('a device row shows its whole name and last-seen line in '
        'German at ${scale}x text', (tester) async {
      await loadAppFont();
      useSmallPhone(tester, scale);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DevicesScreen(
            api: _DevicesApi(), currentDeviceId: 'this-device-id'),
      ));
      await tester.pumpAndSettle();
      expectPromptWhole(
          tester, 'Pixel 9 Pro XL with a very long custom device name');
      final seen = find.textContaining('Zuletzt gesehen', skipOffstage: false);
      for (final line in tester.widgetList<Text>(seen).toList()) {
        expectPromptWhole(tester, line.data!);
      }
    });
  }
}
