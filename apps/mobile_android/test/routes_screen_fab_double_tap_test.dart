// The Build FAB and the Import action are one-shot entry points with a transition long
// enough to tap twice. Neither carried an in-flight guard, so a double-tap on
// Build stacked two route builders — build and save in the top one, it pops,
// and you land on a second empty builder as though the save was discarded.

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show EmptyState;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/route_builder_screen.dart';
import '../lib/screens/routes_screen.dart';
import 'pump_until.dart';

class _FakeApi extends ApiClient {}

/// Holds the system picker open until the test releases it, so the in-flight
/// window can be inspected the way a real picker's would be.
class _HeldFilePicker {
  static const _channel =
      MethodChannel('miguelruivo.flutter.plugins.filepicker');

  final completer = Completer<List<Object?>?>();
  int calls = 0;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) {
      calls++;
      return completer.future;
    });
  }

  void remove() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  }
}

Future<Preferences> _makePrefs() async {
  SharedPreferences.setMockInitialValues({});
  final p = Preferences();
  await p.init();
  return p;
}

Future<void> _pump(WidgetTester tester, Preferences prefs) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RoutesScreen(
        apiClient: _FakeApi(),
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ),
  );
}

Future<void> _pickImport(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('hub-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Import'));
  await tester.pumpAndSettle();
}

void main() {
  late _HeldFilePicker picker;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    picker = _HeldFilePicker()..install();
  });

  tearDown(() => picker.remove());

  testWidgets('picking Import twice opens exactly one picker', (tester) async {
    final prefs = await _makePrefs();
    await _pump(tester, prefs);
    await tester.pump();

    await _pickImport(tester);
    await _pickImport(tester);

    expect(picker.calls, 1);

    picker.completer.complete(null);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  });

  testWidgets('Build does nothing while the Import picker is open',
      (tester) async {
    final prefs = await _makePrefs();
    await _pump(tester, prefs);
    await tester.pump();

    await _pickImport(tester);
    final build = find.descendant(
        of: find.byType(EmptyState), matching: find.text('Build'));
    await tester.tap(build);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RouteBuilderScreen), findsNothing,
        reason: 'the builder must not stack on top of an open picker');

    picker.completer.complete(null);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    await tester.tap(build);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RouteBuilderScreen), findsOneWidget,
        reason: 'closing the picker re-arms Build');
  });

  group('import failures say what happened', () {
    const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');

    void answerPicker(Future<Object?> Function() answer) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) => answer());
    }

    testWidgets('a picker the OS refuses shows a banner and re-arms Import',
        (tester) async {
      answerPicker(() async =>
          throw PlatformException(code: 'already_active', message: 'busy'));
      final prefs = await _makePrefs();
      await _pump(tester, prefs);
      await tester.pump();

      await _pickImport(tester);
      await pumpUntil(tester,
          () => find.textContaining('Import failed').evaluate().isNotEmpty,
          describe: 'the refused-import banner');
      expect(tester.takeException(), isNull);
      // The banner sits over the ⋮ until it times out.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      final retry = _HeldFilePicker()..install();
      await _pickImport(tester);
      expect(retry.calls, 1, reason: 'the refusal released the busy flag');
      retry.completer.complete(null);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a file with no two-point line says so', (tester) async {
      final dir = Directory.systemTemp.createTempSync('routes_import_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/one_point.gpx')
        ..writeAsStringSync('<?xml version="1.0"?>'
            '<gpx version="1.1" creator="t"><trk><trkseg>'
            '<trkpt lat="51.5" lon="-0.12"></trkpt>'
            '</trkseg></trk></gpx>');
      answerPicker(() async => [
            {
              'name': 'one_point.gpx',
              'path': file.path,
              'size': file.lengthSync(),
            },
          ]);
      final prefs = await _makePrefs();
      await _pump(tester, prefs);
      await tester.pump();

      await _pickImport(tester);
      await pumpUntil(
          tester,
          () => find
              .text('Import failed: that file holds no route with at least '
                  'two points.')
              .evaluate()
              .isNotEmpty,
          describe: 'the no-route banner');
      expect(find.textContaining('cloud-only'), findsNothing,
          reason: 'the file came from local storage; blaming the picker '
              'sends the runner to fix the wrong thing');
      await tester.pump(const Duration(seconds: 10));
    });
  });
}
