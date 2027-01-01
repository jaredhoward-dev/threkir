import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/quiet_location.dart' show LocationPermanentlyDeniedException;
import '../lib/screens/privacy_zones_screen.dart';
import '../lib/widgets/map_attribution.dart';
import '../lib/settings_sync.dart';
import 'package:api_client/api_client.dart'
    show SettingsNotAppliedException, SettingsService, zonesChanged;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;
import '../lib/settings_cache.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;
import 'map_page_actions.dart';
import 'map_page_seat.dart';
import 'pump_until.dart';
import 'raced_settings.dart';
import 'worst_case_layout.dart';

Position _fakePosition({double lat = 37.53, double lng = -77.45}) => Position(
  latitude: lat,
  longitude: lng,
  timestamp: DateTime.now(),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

Future<({SettingsSyncService sync})> _makeSync() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  return (sync: _ZonesSync(_ZonesService([])));
}

/// A phone whose settings have not been read: [answers] is what each read of
/// the server finds, null while it cannot be reached.
class _UnreadService extends SettingsService {
  _UnreadService(this.answers) : super(deviceId: 'd', platform: 'android');

  final List<List<Map<String, dynamic>>?> answers;
  List<Map<String, dynamic>>? _zones;
  int writes = 0;

  @override
  Future<SettingsService> load() async {
    _zones = answers.removeAt(0);
    return this;
  }

  @override
  bool get isServerHydrated => _zones != null;

  @override
  bool isUniversalKnown(String key) => _zones != null;

  @override
  bool isUniversalQueued(String key) => false;

  @override
  T? effective<T>(String key, {T? fallback}) =>
      key == 'privacy_zones' && _zones != null ? _zones as T : fallback;

  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) async => writes++;
}

Future<void> _pump(
  WidgetTester tester, {
  required SettingsSyncService sync,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PrivacyZonesScreen(settingsSync: sync),
    ),
  );
  // Drain pending timers from flutter_map_cache + Dio so the
  // post-test "Timer is still pending" guard doesn\'t fire. The
  // May 2026 audit wired the screen onto the shared
  // CachedTileProvider; that provider schedules background timers
  // (cache eviction / Dio interceptor) that the bare single-pump
  // pattern doesn\'t flush.
  await tester.pump(const Duration(seconds: 1));
}

// A map that reaches the screen bottom drew its credit under the system
// navigation bar (route builder field report; same root cause here).
void simulateNavBar(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(bottom: 48);
  tester.view.viewPadding = const FakeViewPadding(bottom: 48);
  addTearDown(tester.view.reset);
}

void expectCreditsAboveNavBar(WidgetTester tester) {
  final credits = find.descendant(
      of: find.byType(MapAttribution), matching: find.byType(Text));
  expect(credits, findsWidgets);
  for (final credit in credits.evaluate()) {
    final rect = tester.getRect(find.byWidget(credit.widget));
    expect(rect.bottom, lessThanOrEqualTo(780 - 48),
        reason: 'credit $rect is under the navigation bar');
  }
}

Future<void> _refuseLocationAndDrawZone(
    WidgetTester tester, Locale locale) async {
  await tester.tap(find.byKey(const ValueKey('privacy-zones-locate')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  expect(find.byKey(const Key('privacy-zones-locate-note')), findsOneWidget);
  await tester.tapAt(
      tester.getTopLeft(find.byType(FlutterMap)) + const Offset(24, 24));
  await tester.pump(const Duration(seconds: 1));
  expect(find.text(l10nFor(locale).privacyZonesClearAll), findsOneWidget);
}

/// Save whole inside the panel as it rests, with no scroll.
void expectSaveInView(WidgetTester tester, String where) {
  final save = find.byKey(const ValueKey('privacy-zones-save'));
  final view = tester.getRect(find.descendant(
      of: find.byKey(const ValueKey('map-first-panel')),
      matching: find.byType(SingleChildScrollView)));
  final rect = tester.getRect(save);
  expect(save.hitTestable(), findsOneWidget,
      reason: '$where: Save $rect is outside the panel $view');
  expect(rect.top, greaterThanOrEqualTo(view.top - 0.5),
      reason: '$where: Save $rect starts above the panel $view');
  expect(rect.bottom, lessThanOrEqualTo(view.bottom + 0.5),
      reason: '$where: Save $rect is cut by the panel $view');
}

void main() {
  group('PrivacyZonesScreen — initial render', () {
    testWidgets('the map credit stays above the navigation bar',
        (tester) async {
      simulateNavBar(tester);
      final s = await _makeSync();
      await _pump(tester, sync: s.sync);
      await tester.pump();
      expectCreditsAboveNavBar(tester);
    });

    testWidgets('the control stack takes the map page seat and nothing is '
        'under a 3-button navigation bar', (tester) async {
      simulateThreeButtonBar(tester);
      final s = await _makeSync();
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PrivacyZonesScreen(settingsSync: s.sync),
      ));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expectMapPageSeat(tester);
    });

    worstCaseTestWidgets('Privacy zones, its stack in the seat',
        (tester, locale) async {
      final s = await _makeSync();
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: PrivacyZonesScreen(settingsSync: s.sync),
      ));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expectMapPageSeat(tester);
    });

    // #1374 A11Y-4: the radius slider read "33%, slider" with no name.
    testWidgets('the radius slider is named Radius and reads its value in metres',
        (tester) async {
      final handle = tester.ensureSemantics();
      final s = await _makeSync();
      await _pump(tester, sync: s.sync);
      await tester.pump();
      final data = tester.getSemantics(find.byType(Slider)).getSemanticsData();
      expect(data.label, contains('Radius'));
      expect(data.value, matches(RegExp(r'^\d+ m$')));
      expect(data.value, isNot(contains('%')));
      expect(data.increasedValue, matches(RegExp(r'^\d+ m$')));
      handle.dispose();
    });

    // #1374 round 3: the phone once offered 50 m; both platforms now offer
    // 100-1000 m, and a zone saved smaller is read as 100 m, never less.
    testWidgets('the slider offers 100-1000 m, as web does', (tester) async {
      final s = await _makeSync();
      await _pump(tester, sync: s.sync);
      await tester.pump();
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.min, 100);
      expect(slider.max, 1000);
      expect(find.byKey(const ValueKey('privacy-zones-raised-to-floor')),
          findsNothing);
    });

    testWidgets('a zone stored under 100 m is drawn at 100 m and says so',
        (tester) async {
      final service = _ZonesService([
        {'lat': 37.53, 'lng': -77.45, 'radius_m': 50},
        {'lat': 37.6, 'lng': -77.5, 'radius_m': 300},
      ]);
      await _pump(tester, sync: _ZonesSync(service));
      await tester.pump();
      final circles = tester
          .widget<CircleLayer>(find.byType(CircleLayer))
          .circles
          .map((c) => c.radius)
          .toList();
      expect(circles, [100, 300]);
      expect(
          find.text('1 zone was smaller than 100 m and now covers 100 m, '
              'the smallest a zone can be.'),
          findsOneWidget);
    });

    testWidgets('renders the Privacy zones app-bar title', (tester) async {
      final s = await _makeSync();
      await _pump(tester, sync: s.sync);
      await tester.pump();
      expect(find.text('Privacy zones'), findsOneWidget);
    });

    // Edits to the zone list are not stored until Save, so it is there with
    // no zone drawn too (the way to store an emptied list).
    testWidgets('Save is the one filled button, in the panel, and the bar '
        'holds no button (rules 5 and 6)', (tester) async {
      simulateThreeButtonBar(tester);
      final s = await _makeSync();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PrivacyZonesScreen(settingsSync: s.sync),
      ));
      await tester.pump(const Duration(seconds: 1));
      final save = find.byKey(const ValueKey('privacy-zones-save'));
      Finder inBar() => find.descendant(
            of: find.byType(AppBar),
            matching: find.byWidgetPredicate((w) =>
                w is TextButton ||
                w is FilledButton ||
                w is OutlinedButton ||
                w is ElevatedButton),
          );
      expectMapPageActions(tester, filled: save);
      expect(inBar(), findsNothing);
      expect(find.descendant(of: save, matching: find.text('Save')),
          findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

      await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
          const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Clear all'), findsOneWidget);
      expectMapPageActions(tester, filled: save);
      expect(inBar(), findsNothing);
      expect(save.hitTestable(), findsOneWidget);
    });

    worstCaseTestWidgets('Privacy zones, Save in view with a zone and the '
        'location note', (tester, locale) async {
      final s = await _makeSync();
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: PrivacyZonesScreen(
          settingsSync: s.sync,
          locateFn: () async =>
              throw const LocationPermanentlyDeniedException(),
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      expectSaveInView(tester, 'upright at 2x, no zone');
      await _refuseLocationAndDrawZone(tester, locale);
      expectSaveInView(tester, 'upright at 2x');
      await tester.pump(const Duration(seconds: 1));
    });

    for (final locale in kWorstCaseLocales) {
      testWidgets('Save stays in view on a phone on its side, at 1x and 2x '
          'text [${locale.toLanguageTag()}]', (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final s = await _makeSync();
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PrivacyZonesScreen(
            settingsSync: s.sync,
            locateFn: () async =>
                throw const LocationPermanentlyDeniedException(),
          ),
        ));
        await tester.pump(const Duration(seconds: 1));

        Future<void> walk(String state) async {
          for (final (name, bars) in const [
            ('beside a side bar', FakeViewPadding(top: 24, right: 48)),
            ('over a gesture bar', FakeViewPadding(top: 24, bottom: 24)),
          ]) {
            for (final scale in const [1.0, 2.0]) {
              tester.view.physicalSize = const Size(780, 360);
              tester.view.padding = bars;
              tester.view.viewPadding = bars;
              tester.platformDispatcher.textScaleFactorTestValue = scale;
              await tester.pump();
              await tester.pump(const Duration(seconds: 1));
              final where = '$state, on its side $name at ${scale}x';
              expect(tester.takeException(), isNull, reason: where);
              expectSaveInView(tester, where);
            }
          }
          tester.view.physicalSize = const Size(360, 780);
          tester.view.resetPadding();
          tester.view.resetViewPadding();
          tester.platformDispatcher.textScaleFactorTestValue = 1;
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        }

        await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
            const Offset(24, 24));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(l10nFor(locale).privacyZonesClearAll), findsOneWidget);
        expectSaveInView(tester, 'one zone, upright');
        await walk('one zone');

        await tester.tap(find.byKey(const ValueKey('privacy-zones-locate')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.byKey(const Key('privacy-zones-locate-note')),
            findsOneWidget);
        expectSaveInView(tester, 'one zone and the note, upright');
        await walk('one zone and the note');
      });
    }

    testWidgets('renders a place-search field + the round Locate button', (
      tester,
    ) async {
      // Both were missing — the picker had no way to navigate to the
      // user's area, so on a self-hosted-tiles setup it opened on a
      // far-away default and looked like a blank map.
      final s = await _makeSync();
      await _pump(tester, sync: s.sync);
      await tester.pump();
      expect(find.widgetWithText(TextField, 'Search places…'), findsOneWidget);
      expect(find.byKey(const ValueKey('privacy-zones-locate')), findsOneWidget);
      expect(find.byIcon(Icons.my_location), findsOneWidget);
    });

    testWidgets('typing surfaces place results (Nominatim fallback)', (
      tester,
    ) async {
      final s = await _makeSync();
      Future<String> stub(Uri _) async => jsonEncode([
        {
          'display_name': 'Richmond, Virginia',
          'lat': '37.5407',
          'lon': '-77.4360',
        },
      ]);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PrivacyZonesScreen(
            settingsSync: s.sync,
            geocodingFetcher: stub,
          ),
        ),
      );
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(TextField, 'Search places…'),
        'Richmond',
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Richmond, Virginia'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Locate invokes the locate seam without crashing', (
      tester,
    ) async {
      final s = await _makeSync();
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PrivacyZonesScreen(
            settingsSync: s.sync,
            locateFn: () async {
              calls++;
              return _fakePosition();
            },
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('privacy-zones-locate')));
      await tester.pump();
      expect(calls, greaterThanOrEqualTo(1));
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('PrivacyZonesScreen — the shared control stack', () {
    Future<MapController> pumpWith(WidgetTester tester,
        Future<Position> Function() locateFn) async {
      final s = await _makeSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PrivacyZonesScreen(settingsSync: s.sync, locateFn: locateFn),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      return tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
    }

    testWidgets('the zoom pair zooms, the map is north-up, and Locate marks '
        'the place and never zooms out', (tester) async {
      final map = await pumpWith(tester, () async => _fakePosition());
      final options = tester.widget<FlutterMap>(find.byType(FlutterMap)).options;
      expect(options.interactionOptions.flags & InteractiveFlag.rotate, 0);
      final start = map.camera.zoom;
      await tester.tap(find.byKey(const ValueKey('privacy-zones-zoom-in')));
      await tester.pump();
      expect(map.camera.zoom, start + 1);
      await tester.tap(find.byKey(const ValueKey('privacy-zones-zoom-in')));
      await tester.tap(find.byKey(const ValueKey('privacy-zones-zoom-in')));
      await tester.pump();
      final close = map.camera.zoom;
      expect(close, greaterThan(15));
      await tester.tap(find.byKey(const ValueKey('privacy-zones-locate')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(map.camera.zoom, close, reason: 'a closer view keeps its zoom');
      expect(find.byKey(const ValueKey('privacy-zones-reader-place')),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('a refused location is a note under the map with Open '
        'settings, not a banner', (tester) async {
      await pumpWith(tester,
          () async => throw const LocationPermanentlyDeniedException());
      await tester.tap(find.byKey(const ValueKey('privacy-zones-locate')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('privacy-zones-locate-note')), findsOneWidget);
      expect(find.text('Open settings'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('PrivacyZonesScreen — unsaved-changes guard', () {
    // Pushes the screen over a root route so a guarded pop can be observed
    // returning to the root. pumpAndSettle hangs on the map, so pump fixed
    // durations instead (per the mobile-test gotcha).
    Future<void> pushScreen(
      WidgetTester tester,
      SettingsSyncService sync, {
      ThemeData? theme,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => PrivacyZonesScreen(settingsSync: sync),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('back with a freshly drawn zone shows the discard confirm', (
      tester,
    ) async {
      final s = await _makeSync();
      await pushScreen(tester, s.sync);

      // Drawing a zone (map tap) marks the editor dirty.
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));

      // System back is intercepted by the PopScope guard.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Discard changes?'), findsOneWidget);
      // Cancelling keeps the editor mounted (nothing discarded).
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(PrivacyZonesScreen), findsOneWidget);
      expect(find.text('Discard changes?'), findsNothing);
    });

    testWidgets('confirming discard leaves the editor', (tester) async {
      final s = await _makeSync();
      await pushScreen(tester, s.sync);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.text('Discard'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // Popped back to the root route.
      expect(find.byType(PrivacyZonesScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('Save stores the drawn zone, waits disabled with a spinner, '
        'and back then pops with no confirm', (tester) async {
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));

      final save = find.byKey(const ValueKey('privacy-zones-save'));
      await tester.tap(save);
      await tester.pump();
      expect(service.saved, hasLength(1));
      final zones = service.saved.single['privacy_zones'] as List;
      expect(zones, hasLength(1));
      expect((zones.single as Map)['radius_m'], 250);
      expect((zones.single as Map).keys,
          containsAll(<String>['lat', 'lng', 'radius_m']));
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      expect(
          find.descendant(
              of: save, matching: find.byType(CircularProgressIndicator)),
          findsOneWidget);
      await tester.tap(save, warnIfMissed: false);
      await tester.pump();
      expect(service.saved, hasLength(1));

      service.pending.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(
          find.descendant(
              of: save, matching: find.byType(CircularProgressIndicator)),
          findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    List<CircleMarker> drawn(WidgetTester tester) =>
        tester.widget<CircleLayer>(find.byType(CircleLayer)).circles;

    Future<void> land(WidgetTester tester, Completer<void> call,
        {Object? error}) async {
      error == null ? call.complete() : call.completeError(error);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    void expectSaving(WidgetTester tester, {required bool saving}) {
      final save = find.byKey(const ValueKey('privacy-zones-save'));
      expect(tester.widget<FilledButton>(save).onPressed,
          saving ? isNull : isNotNull);
      expect(
          find.descendant(
              of: save, matching: find.byType(CircularProgressIndicator)),
          saving ? findsOneWidget : findsNothing);
    }

    List<dynamic> zonesOf(Map<String, dynamic> write) =>
        write['privacy_zones'] as List;

    testWidgets('a zone drawn while a save is in flight is saved by a second '
        'write, and saved is said only once that one lands', (tester) async {
      final handle = tester.ensureSemantics();
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));

      final save = find.byKey(const ValueKey('privacy-zones-save'));
      await tester.tap(save);
      await tester.pump();
      expect(
          tester
              .getSemantics(find.descendant(
                  of: save, matching: find.byType(CircularProgressIndicator)))
              .label,
          contains('Saving privacy zones…'));
      handle.dispose();

      await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
          const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(tester), hasLength(2));

      await land(tester, service.calls[0]);
      expect(service.saved, hasLength(2),
          reason: 'the change made during the first save was never sent');
      expect(zonesOf(service.saved[0]), hasLength(1));
      expect(zonesOf(service.saved[1]), hasLength(2));
      expect(find.text('Privacy zones saved.'), findsNothing);
      expectSaving(tester, saving: true);

      await land(tester, service.calls[1]);
      expect(service.saved, hasLength(2));
      expect(find.text('Privacy zones saved.'), findsOneWidget);
      expectSaving(tester, saving: false);

      await back(tester);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('back is refused for the whole of a save, so a change made '
        'during it cannot be discarded and then sent', (tester) async {
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();

      await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
          const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(tester), hasLength(2));

      await back(tester);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsOneWidget);
      expect(find.text('Still saving. You can leave when it finishes.'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 10));

      await land(tester, service.calls[0]);
      expect(service.saved, hasLength(2));
      expectSaving(tester, saving: true);

      await back(tester);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));

      await land(tester, service.calls[1]);
      expect(service.saved, hasLength(2));
      expect(zonesOf(service.saved[1]), hasLength(2));
      expect(find.text('Privacy zones saved.'), findsOneWidget);
      expectSaving(tester, saving: false);

      await back(tester);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a change made during the second write gets a third',
        (tester) async {
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();

      final corner = tester.getTopLeft(find.byType(FlutterMap));
      await tester.tapAt(corner + const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));
      await land(tester, service.calls[0]);
      await tester.tapAt(corner + const Offset(24, 120));
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(tester), hasLength(3));

      await land(tester, service.calls[1]);
      expect(service.saved, hasLength(3));
      expect(zonesOf(service.saved[2]), hasLength(3));
      expect(find.text('Privacy zones saved.'), findsNothing);

      await land(tester, service.calls[2]);
      expect(service.saved, hasLength(3));
      expect(find.text('Privacy zones saved.'), findsOneWidget);
      await back(tester);
      expect(find.byType(PrivacyZonesScreen), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a zone removed while a save is in flight is removed by a '
        'second write before saved is said', (tester) async {
      final service = _ZonesService([
        {'lat': 37.53, 'lng': -77.45, 'radius_m': 300},
      ]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      expect(drawn(tester), hasLength(1));

      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();
      expectSaving(tester, saving: true);

      await tester.tap(find.byIcon(Icons.cancel_outlined));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Remove privacy zone'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(tester), isEmpty);

      await land(tester, service.calls[0]);
      expect(service.saved, hasLength(2));
      expect(zonesOf(service.saved[0]), hasLength(1));
      expect(zonesOf(service.saved[1]), isEmpty);
      expect(find.text('Privacy zones saved.'), findsNothing);
      expectSaving(tester, saving: true);

      await land(tester, service.calls[1]);
      expect(find.text('Privacy zones saved.'), findsOneWidget);
      await back(tester);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('Clear all while a save is in flight is stored by a second '
        'write before saved is said', (tester) async {
      final service = _ZonesService([
        {'lat': 37.53, 'lng': -77.45, 'radius_m': 300},
      ]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      expect(drawn(tester), hasLength(1));

      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();
      expectSaving(tester, saving: true);

      await tester.ensureVisible(find.text('Clear all'));
      await tester.pump();
      await tester.tap(find.text('Clear all'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Clear all privacy zones?'), findsOneWidget);
      await tester.tap(find.text('Clear all').last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(tester), isEmpty);

      await land(tester, service.calls[0]);
      expect(service.saved, hasLength(2));
      expect(zonesOf(service.saved[1]), isEmpty);
      expect(find.text('Privacy zones saved.'), findsNothing);

      await land(tester, service.calls[1]);
      expect(find.text('Privacy zones saved.'), findsOneWidget);
      await back(tester);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('when the second write fails the page says the latest change '
        'was not saved, keeps it, and Save sends it again', (tester) async {
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));

      final save = find.byKey(const ValueKey('privacy-zones-save'));
      await tester.tap(save);
      await tester.pump();
      await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
          const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));

      await land(tester, service.calls[0]);
      expect(service.saved, hasLength(2));
      await land(tester, service.calls[1], error: Exception('offline'));
      expect(find.textContaining('Your latest change was not saved'),
          findsOneWidget);
      expect(find.text('Privacy zones saved.'), findsNothing);
      expect(find.textContaining('Save failed'), findsNothing);
      expect(drawn(tester), hasLength(2));
      expectSaving(tester, saving: false);

      await back(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(save);
      await tester.pump();
      expect(service.saved, hasLength(3));
      expect(zonesOf(service.saved[2]), hasLength(2));
      await land(tester, service.calls[2]);
      expect(find.text('Privacy zones saved.'), findsOneWidget);
      await back(tester);
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('when the first write fails with a later change on screen '
        'nothing more is sent, and the page says the save failed',
        (tester) async {
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();
      await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
          const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));

      await land(tester, service.calls[0], error: Exception('offline'));
      expect(service.saved, hasLength(1));
      expect(find.textContaining('Save failed'), findsOneWidget);
      expect(find.textContaining('Your latest change was not saved'),
          findsNothing);
      expect(find.text('Privacy zones saved.'), findsNothing);
      expect(drawn(tester), hasLength(2));
      expectSaving(tester, saving: false);

      await back(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a save the store only queued says saved on this phone, '
        'and keeps saying so until the queue has gone', (tester) async {
      final service = _ZonesService([]);
      final sync = _ZonesSync(service);
      await pushScreen(tester, sync, theme: AppTheme.light);
      final status = find.byKey(const Key('privacy-zones-status'));
      expect(status, findsNothing);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();
      service.queued = true;
      await land(tester, service.calls[0]);
      expect(find.text('Privacy zones saved.'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      expect(tester.widget<Text>(status).data,
          l10nFor(const Locale('en')).privacyZonesSavedOnPhone);

      sync.synced_();
      await tester.pump();
      expect(status, findsOneWidget, reason: 'still queued');

      service.queued = false;
      sync.synced_();
      await tester.pump();
      expect(status, findsNothing);
    });

    group('against the store itself', () {
      final status = find.byKey(const Key('privacy-zones-status'));
      final onPhone = l10nFor(const Locale('en')).privacyZonesSavedOnPhone;

      Future<(_MergeServer, _ZonesSync)> open(WidgetTester tester) async {
        final server = _MergeServer();
        late SettingsService service;
        await tester.runAsync(() async {
          SharedPreferences.setMockInitialValues({});
          final client = SupabaseClient('http://127.0.0.1:24321', 'anon',
              httpClient: server);
          await client.auth.setInitialSession(jsonEncode({
            'access_token': 'fake-token',
            'token_type': 'bearer',
            'user': {
              'id': 'user-1',
              'aud': 'authenticated',
              'app_metadata': <String, dynamic>{},
              'user_metadata': <String, dynamic>{},
              'created_at': '2026-01-01T00:00:00Z',
            },
          }));
          service = SettingsService.withClient(
            client,
            deviceId: 'device-1',
            platform: 'android',
            cache: SharedPrefsSettingsCache(
                await SharedPreferences.getInstance()),
          );
          await service.load();
        });
        final sync = _ZonesSync(service);
        await pushScreen(tester, sync, theme: AppTheme.light);
        await tester.tap(find.byType(FlutterMap));
        await tester.pump(const Duration(seconds: 1));
        return (server, sync);
      }

      Future<void> answered(WidgetTester tester, bool Function() done) async {
        await pumpUntil(tester, done, describe: 'the server was asked');
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      testWidgets('a save still being sent shows saving, and never that the '
          'zones are on this phone only', (tester) async {
        final (server, sync) = await open(tester);
        final answer = server.hold = Completer<void>();

        await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
        await tester.pump();
        await answered(tester, () => server.merges == 1);
        expectSaving(tester, saving: true);
        expect(sync.service!.isUniversalQueued('privacy_zones'), isFalse);
        expect(find.text(onPhone), findsNothing);
        // A sync that finishes meanwhile redraws nothing either.
        sync.synced_();
        await tester.pump();
        expectSaving(tester, saving: true);
        expect(find.text(onPhone), findsNothing);

        answer.complete();
        await answered(tester, () => server.answered == 1);
        expectSaving(tester, saving: false);
        expect(find.text(onPhone), findsNothing);
        expect(status, findsNothing);
        expect(find.text('Privacy zones saved.'), findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('a save that could not be sent then says the zones are on '
          'this phone only', (tester) async {
        final (server, sync) = await open(tester);
        server.offline = true;

        await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
        await tester.pump();
        await answered(tester, () => server.answered == 1);
        expectSaving(tester, saving: false);
        expect(sync.service!.isUniversalQueued('privacy_zones'), isTrue);
        expect(tester.widget<Text>(status).data, onPhone);
        expect(find.text('Privacy zones saved.'), findsNothing);
        await tester.pump(const Duration(seconds: 10));
      });
    });

    testWidgets('a zone changed elsewhere is shown on an open page, and one '
        'drawn here is not lost to it', (tester) async {
      Map<String, dynamic> zone(double lat) =>
          {'lat': lat, 'lng': -0.12, 'radius_m': 250};
      final stored = [zone(51.5)];
      final sync = _ZonesSync(_ZonesService(stored));
      await pushScreen(tester, sync, theme: AppTheme.light);
      expect(drawn(tester), hasLength(1));

      stored.add(zone(51.501));
      sync.synced_();
      await tester.pump();
      expect(drawn(tester), hasLength(2));

      await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
          const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(tester), hasLength(3));
      stored.removeAt(0);
      sync.synced_();
      await tester.pump();
      expect(drawn(tester), hasLength(3));
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('Remove takes the zone it asked about when the list changed '
        'meanwhile', (tester) async {
      Map<String, dynamic> zone(double lat) =>
          {'lat': lat, 'lng': -0.12, 'radius_m': 250};
      final stored = [zone(51.5), zone(51.501)];
      final sync = _ZonesSync(_ZonesService(stored));
      await pushScreen(tester, sync, theme: AppTheme.light);
      final l10n = l10nFor(const Locale('en'));
      final remove = find.byIcon(Icons.cancel_outlined).last;
      await tester.tap(remove);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      stored.insert(0, zone(51.499));
      sync.synced_();
      await tester.pump();
      await tester.tap(find.text(l10n.privacyZonesRemoveSemantics));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect([for (final c in drawn(tester)) c.point.latitude], [51.499, 51.5]);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('Clear all leaves a zone added elsewhere while it was asked',
        (tester) async {
      Map<String, dynamic> zone(double lat) =>
          {'lat': lat, 'lng': -0.12, 'radius_m': 250};
      final stored = [zone(51.5)];
      final sync = _ZonesSync(_ZonesService(stored));
      await pushScreen(tester, sync, theme: AppTheme.light);
      final l10n = l10nFor(const Locale('en'));
      await tester.ensureVisible(find.text(l10n.privacyZonesClearAll));
      await tester.pump();
      await tester.tap(find.text(l10n.privacyZonesClearAll));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      stored.add(zone(51.501));
      sync.synced_();
      await tester.pump();
      await tester.tap(find.text(l10n.privacyZonesClearAll).last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(tester), hasLength(1));
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('zones the account holds are kept by a save after a setting '
        'changed during the first read', (tester) async {
      final home = {'lat': 51.5, 'lng': -0.12, 'radius_m': 250};
      final server = BagServer(
        universal: {
          'privacy_zones': [home],
        },
        device: {},
      );
      late SettingsService service;
      await tester.runAsync(() async {
        service = await settingsChangedDuringFirstRead(server);
      });
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      expect(drawn(tester), hasLength(1));
      await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
          const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();
      await pumpUntil(
          tester, () => find.text('Privacy zones saved.').evaluate().isNotEmpty,
          describe: 'the save');
      final stored = server.universal['privacy_zones'] as List;
      expect(stored, hasLength(2));
      expect((stored.first as Map)['lat'], 51.5);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('zones still queued from an earlier visit are said on open',
        (tester) async {
      final service = _ZonesService([])..queued = true;
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      expect(find.text(l10nFor(const Locale('en')).privacyZonesSavedOnPhone),
          findsOneWidget);
    });

    testWidgets('when the server kept other zones the page shows those, not the '
        'ones it was asked to save', (tester) async {
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));
      int drawn() => tester
          .widgetList<CircleLayer>(find.byType(CircleLayer))
          .fold(0, (n, l) => n + l.circles.length);
      expect(drawn(), 1);
      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();
      service.pending.completeError(
          const SettingsNotAppliedException(['privacy_zones']));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(), 0);
      expect(find.textContaining('Save failed'), findsOneWidget);
      expect(find.text('Privacy zones saved.'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('an edit made while the save was out stays when the server '
        'kept other zones, beside the ones it holds', (tester) async {
      final held = <Map<String, dynamic>>[];
      final service = _ZonesService(held);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      int drawn() => tester
          .widgetList<CircleLayer>(find.byType(CircleLayer))
          .fold(0, (n, l) => n + l.circles.length);
      final map = find.byType(FlutterMap);
      await tester.tap(map);
      await tester.pump(const Duration(seconds: 1));
      final save = find.byKey(const ValueKey('privacy-zones-save'));
      await tester.tap(save);
      await tester.pump();
      await tester.tapAt(tester.getCenter(map) + const Offset(40, 40));
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(), 2);
      held.add({'lat': 1.0, 'lng': 1.0, 'radius_m': 200.0});
      service.pending.completeError(
          const SettingsNotAppliedException(['privacy_zones']));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(drawn(), 2,
          reason: 'the one just drawn and the one the server holds, not the '
              'one it says it did not take');
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      await tester.pump(const Duration(seconds: 10));
      await back(tester);
      expect(find.text('Discard changes?'), findsOneWidget,
          reason: 'the edit is still unsaved');
    });

    testWidgets('zones that waited show what the server kept once sent',
        (tester) async {
      final held = <Map<String, dynamic>>[];
      final service = _ZonesService(held)..queued = true;
      final sync = _ZonesSync(service);
      await pushScreen(tester, sync, theme: AppTheme.light);
      held.add({'lat': 1.0, 'lng': 1.0, 'radius_m': 200.0});
      service.queued = false;
      sync.synced_();
      await tester.pump();
      expect(
          tester
              .widgetList<CircleLayer>(find.byType(CircleLayer))
              .fold(0, (n, l) => n + l.circles.length),
          1);
    });

    testWidgets('an edit open while an earlier save was sent keeps the zones '
        'the server held beside it', (tester) async {
      final held = <Map<String, dynamic>>[];
      final service = _ZonesService(held)..queued = true;
      final sync = _ZonesSync(service);
      await pushScreen(tester, sync, theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));
      held.add({'lat': 1.0, 'lng': 1.0, 'radius_m': 200.0});
      service.queued = false;
      sync.synced_();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();
      expect(service.saved.single['privacy_zones_from'], isEmpty);
      expect(service.saved.single['privacy_zones'], hasLength(1));
      service.pending.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(held, hasLength(2));
      expect(
          tester
              .widgetList<CircleLayer>(find.byType(CircleLayer))
              .fold(0, (n, l) => n + l.circles.length),
          2,
          reason: 'the page shows both once saved');
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a failed save says so and back still asks', (tester) async {
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));

      final save = find.byKey(const ValueKey('privacy-zones-save'));
      await tester.tap(save);
      await tester.pump();
      service.pending.completeError(Exception('offline'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('Save failed'), findsOneWidget);
      expect(find.text('Privacy zones saved.'), findsNothing);
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

      await back(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      // Past a banner's life: the failure is the page's own line.
      await tester.pump(const Duration(seconds: 10));
      final status = find.byKey(const Key('privacy-zones-status'));
      expect(tester.widget<Text>(status).data, startsWith('Save failed'));
      expect(tester.widget<Text>(status).style?.color,
          AppTheme.light.colorScheme.error);

      await tester.tap(save);
      await tester.pump();
      expect(status, findsNothing);
      await land(tester, service.calls[1]);
      expect(status, findsNothing);
      expect(find.text('Privacy zones saved.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a changed list says it has unsaved changes until it is saved',
        (tester) async {
      final service = _ZonesService([]);
      await pushScreen(tester, _ZonesSync(service), theme: AppTheme.light);
      final status = find.byKey(const Key('privacy-zones-status'));
      expect(status, findsNothing);
      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 10));
      expect(tester.widget<Text>(status).data,
          l10nFor(const Locale('en')).privacyZonesUnsaved);
      expect(
          tester.getSemantics(status).flagsCollection.isLiveRegion, isTrue);

      await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
      await tester.pump();
      expect(status, findsNothing);
      await land(tester, service.calls[0]);
      expect(status, findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('back with no edits pops without a confirm', (tester) async {
      final s = await _makeSync();
      await pushScreen(tester, s.sync);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Discard changes?'), findsNothing);
      expect(find.byType(PrivacyZonesScreen), findsNothing);
    });
  });

  group('PrivacyZonesScreen — zones that were not read', () {
    final save = find.byKey(const ValueKey('privacy-zones-save'));
    const home = {'lat': 37.5, 'lng': -77.4, 'radius_m': 300};

    testWidgets('says so and offers no map to draw on and no Save, which would '
        'replace the zones the account has', (tester) async {
      final service = _UnreadService([null, [home]]);
      await _pump(tester, sync: _ZonesSync(service));
      expect(save, findsNothing);
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text("Couldn't load this section."), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(save, findsOneWidget);
      expect(
          tester.widget<CircleLayer>(find.byType(CircleLayer)).circles.single
              .radius,
          300);
      expect(service.writes, 0);
    });

    testWidgets('are drawn when another read of the settings lands',
        (tester) async {
      final service = _UnreadService([null, [home]]);
      final sync = _ZonesSync(service);
      await _pump(tester, sync: sync);
      expect(save, findsNothing);
      await service.load();
      sync.synced_();
      await tester.pump(const Duration(seconds: 1));
      expect(save, findsOneWidget);
      expect(find.byType(CircleLayer), findsOneWidget);
    });
  });

  testWidgets('Save says the zones were not saved when the account went away '
      'while editing', (tester) async {
    final sync = _ZonesSync(_ZonesService([]));
    await _pump(tester, sync: sync);
    await tester.tap(find.byType(FlutterMap));
    await tester.pump(const Duration(seconds: 1));
    sync.signedOut = true;
    await tester.tap(find.byKey(const ValueKey('privacy-zones-save')));
    await tester.pump();
    expect(
        find.text('Save failed: You need to be signed in to do that. '
            'Sign in and try again.'),
        findsOneWidget);
    expect(find.byType(CircleLayer), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  // Locate me is MapFirstPage's map control, above the zone footer: as a
  // Scaffold FAB it sat on Clear all (issue #1374 IK-3).
  group('PrivacyZonesScreen — insets', () {
    Future<void> pumpOn(WidgetTester tester, Size size, FakeViewPadding bar,
        {double textScale = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = bar;
      tester.view.viewPadding = bar;
      addTearDown(tester.view.reset);
      final s = await _makeSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: PrivacyZonesScreen(settingsSync: s.sync),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      // Draw a zone so the count + Clear all footer shows.
      await tester.tapAt(tester.getTopLeft(find.byType(FlutterMap)) +
          const Offset(24, 24));
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> expectClearAllReachable(WidgetTester tester, Size size,
        {double bottomBar = 0, double sideBar = 0}) async {
      expect(tester.takeException(), isNull);
      final clear = find.text('Clear all');
      await tester.ensureVisible(clear);
      await tester.pump();
      expect(clear.hitTestable(), findsOneWidget);
      final rect = tester.getRect(clear);
      final locate =
          tester.getRect(find.byKey(const ValueKey('privacy-zones-locate')));
      expect(locate.overlaps(rect), isFalse,
          reason: 'Locate me $locate covers Clear all $rect');
      expect(rect.bottom, lessThanOrEqualTo(size.height - bottomBar));
      expect(rect.right, lessThanOrEqualTo(size.width - sideBar));
      expect(locate.right, lessThanOrEqualTo(size.width - sideBar));
    }

    testWidgets('320 dp, 2x text, 3-button bar: Locate me sits above Clear all',
        (tester) async {
      const size = Size(320, 640);
      await pumpOn(tester, size, const FakeViewPadding(bottom: 48),
          textScale: 2);
      await expectClearAllReachable(tester, size, bottomBar: 48);
    });

    testWidgets('landscape: the controls and the footer clear a side bar',
        (tester) async {
      const size = Size(780, 360);
      await pumpOn(tester, size, const FakeViewPadding(right: 48));
      await expectClearAllReachable(tester, size, sideBar: 48);
    });
  });
}

/// The server behind a real [SettingsService]: answers each merge with what
/// was sent, once [hold] completes, or not at all while [offline].
class _MergeServer extends http.BaseClient {
  Completer<void>? hold;
  bool offline = false;
  int merges = 0;
  int answered = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    Object body = <String, dynamic>{};
    final clockUs = DateTime.now().microsecondsSinceEpoch;
    if (request.url.path.endsWith('/rpc/settings_clock_us')) {
      body = clockUs;
    } else if (request.url.path.contains('/rpc/merge_')) {
      merges++;
      await hold?.future;
      answered++;
      if (offline) throw http.ClientException('Failed host lookup');
      final sent = jsonDecode((request as http.Request).body) as Map;
      body = {'clock_us': clockUs, 'prefs': sent['p_changes']};
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

class _ZonesService extends SettingsService {
  _ZonesService(this._zones)
      : super(deviceId: 'test-device', platform: 'android');
  final List<Map<String, dynamic>> _zones;
  final List<Map<String, dynamic>> saved = [];
  final List<Completer<void>> calls = [];
  Completer<void> get pending => calls.last;

  /// Whether the store holds the zones in its queue, unsent.
  bool queued = false;

  @override
  bool isUniversalKnown(String key) => true;

  @override
  bool isUniversalQueued(String key) => key == 'privacy_zones' && queued;

  @override
  T? effective<T>(String key, {T? fallback}) =>
      key == 'privacy_zones' ? _zones as T : fallback;

  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) {
    saved.add(changes);
    calls.add(Completer<void>());
    return calls.last.future.then((_) {
      final stored = zonesChanged(_zones, changes['privacy_zones_from'],
              changes['privacy_zones'])
          .cast<Map<String, dynamic>>();
      _zones
        ..clear()
        ..addAll(stored);
    });
  }
}

class _ZonesSync extends SettingsSyncService {
  _ZonesSync(this._service) : super(preferences: Preferences());
  final SettingsService _service;
  bool signedOut = false;

  @override
  bool get synced => true;

  @override
  SettingsService? get service => signedOut ? null : _service;

  @override
  Future<SettingsService> reloadedService() => _service.load();

  void synced_() => notifyListeners();
}
