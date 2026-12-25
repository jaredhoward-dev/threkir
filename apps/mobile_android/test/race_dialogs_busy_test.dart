import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/race_service.dart';
import '../lib/screens/races_screen.dart';

RaceListingView _listing() => const RaceListingView(
      id: 'r1',
      provider: 'manual',
      providerRaceId: null,
      name: 'Spring Half',
      raceDate: '2020-05-10',
      distanceM: 21097,
      locationLabel: null,
      entryUrl: null,
      resultsUrl: null,
      isVerified: true,
      distanceMAway: null,
    );

class _SlowRaceService extends RaceService {
  final submit = Completer<RaceListingView>();
  final import = Completer<ImportRaceResultOutcome>();
  int? submittedDistanceM;
  bool submitted = false;

  @override
  Future<RaceListingView> submitRaceListing({
    required String name,
    required String raceDate,
    int? distanceM,
    String? locationLabel,
    String? entryUrl,
    String? resultsUrl,
  }) {
    submitted = true;
    submittedDistanceM = distanceM;
    return submit.future;
  }

  @override
  Future<ImportRaceResultOutcome> importRaceResult({
    required String provider,
    required String listingId,
    String? bib,
    String? matchRunId,
    PastedRaceResult? result,
  }) =>
      import.future;
}

Widget _host(Future<bool?> Function(BuildContext) open,
        void Function(bool?) onResult) =>
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => onResult(await open(context)),
            child: const Text('open'),
          ),
        ),
      ),
    );

Finder _field(int index) => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(TextField))
    .at(index);

Future<void> _tryToDismiss(WidgetTester tester) async {
  await tester.tapAt(const Offset(4, 4));
  await tester.pumpAndSettle();
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _fillAndSave(WidgetTester tester, {String? distance}) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.enterText(_field(0), 'Spring Half');
  await tester.tap(_field(1));
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  if (distance != null) await tester.enterText(_field(2), distance);
  await tester.pump();
  await tester.tap(find.widgetWithText(FilledButton, 'Save'));
  await tester.pump();
}

void main() {
  testWidgets('submit a race stays up on the scrim and Back while it saves',
      (tester) async {
    final service = _SlowRaceService();
    bool? result;
    var closed = false;
    await tester.pumpWidget(_host(
        (context) => showRaceListingForm(context, service), (r) {
      result = r;
      closed = true;
    }));
    await _fillAndSave(tester);
    expect(service.submitted, isTrue);

    await _tryToDismiss(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(closed, isFalse);

    service.submit.complete(_listing());
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(result, isTrue);
  });

  testWidgets('submit a race closes on the scrim when nothing is being sent',
      (tester) async {
    final service = _SlowRaceService();
    var closed = false;
    await tester.pumpWidget(_host(
        (context) => showRaceListingForm(context, service),
        (_) => closed = true));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(closed, isTrue);
  });

  testWidgets('import a result stays up on the scrim and Back while it sends',
      (tester) async {
    final service = _SlowRaceService();
    bool? result;
    var closed = false;
    await tester.pumpWidget(_host(
        (context) =>
            showRaceImportSheet(context, service: service, race: _listing()),
        (r) {
      result = r;
      closed = true;
    }));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(_field(1), '1:47:23');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Import result'));
    await tester.pump();

    await _tryToDismiss(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(closed, isFalse);

    service.import.complete(const ImportRaceResultOutcome(
        imported: 1, skipped: 0, enriched: 0, complete: true));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(result, isTrue);
  });

  group('submit a race reads the distance as typed', () {
    testWidgets('a decimal with a comma, in kilometres', (tester) async {
      final service = _SlowRaceService();
      await tester.pumpWidget(_host(
          (context) => showRaceListingForm(context, service), (_) {}));
      await _fillAndSave(tester, distance: '21,1');
      expect(service.submittedDistanceM, 21100);
      service.submit.complete(_listing());
      await tester.pumpAndSettle();
    });

    testWidgets('a decimal in miles for a runner who reads miles',
        (tester) async {
      SharedPreferences.setMockInitialValues({'use_miles': true});
      final prefs = Preferences();
      await prefs.init();
      registerActivePreferences(prefs);
      addTearDown(resetActivePreferencesForTest);

      final service = _SlowRaceService();
      await tester.pumpWidget(_host(
          (context) => showRaceListingForm(context, service), (_) {}));
      await _fillAndSave(tester, distance: '13.1');
      expect(service.submittedDistanceM, 21082);
      service.submit.complete(_listing());
      await tester.pumpAndSettle();
    });
  });
}
