import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../lib/l10n/date_format.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/local_run_store.dart';
import '../lib/run_notice_log.dart';
import '../lib/strava_import_service.dart';
import '../lib/widgets/strava_import_status.dart';

/// The result card over a finished import read back from disk, as it is when
/// the app is opened again after the import ended.

Map<String, Object?> _unreadable(String name, String? startedAt) => {
      'name': name,
      'started_at': startedAt,
      'reason': 'unparseable',
      'detail': '',
    };

void main() {
  final l10n = AppLocalizationsEn();
  late Directory dir;
  late LocalRunStore store;

  setUpAll(initializeDateFormatting);
  setUp(() => dir = Directory.systemTemp.createTempSync('strava_status_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<StravaImportService> pumpResult(
    WidgetTester tester, {
    List<Map<String, Object?>> unreadable = const [],
    int truncated = 0,
    int filled = 0,
    int shown = 0,
    int filledPhotos = 0,
    int missingPhotos = 0,
    List<String> photosHeld = const [],
    List<Map<String, Object?>> missing = const [],
    List<Map<String, Object?>> tooLarge = const [],
    List<Map<String, Object?>> unfit = const [],
    List<Map<String, Object?>> shared = const [],
    List<String> inTrash = const [],
  }) async {
    final service = (await tester.runAsync(() async {
      final state = File('${dir.path}/strava_import.json')
        ..writeAsStringSync(jsonEncode({
          'v': 1,
          'path': null,
          'owner': null,
          'phase': 'done',
          'tries': 0,
          'rows': 4,
          'next_row': 4,
          'added': 4,
          'already_here': 0,
          'left_out': <String, int>{},
          'photos': 0,
          'heart_rate_dropped': 0,
          'first_run': null,
          'last_run': null,
          'failures': <Object>[],
          'failures_truncated': 0,
          'unreadable_maps': unreadable,
          'unreadable_maps_truncated': truncated,
          'filled_maps': filled,
          'shown_maps': shown,
          'filled_photos': filledPhotos,
          'missing_photos': missingPhotos,
          'photos_held': photosHeld,
          'missing_maps': missing,
          'too_large_maps': tooLarge,
          'unfit_maps': unfit,
          'shared_maps': shared,
          'extras': <Object>[],
        }));
      store = LocalRunStore();
      await store.init(overrideDirectory: Directory('${dir.path}/runs'));
      store
        ..currentUserIdProvider = (() => 'me')
        ..addNotice(RunNotice.leftOutOfStrava, inTrash, 'me');
      StravaImportService.debugUseStateFile(store, state);
      final service = StravaImportService.of(store);
      await service.resume();
      return service;
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: StravaImportStatus(service: service, onSeeRuns: () {}),
          ),
        ),
      ),
    );
    await tester.pump();
    return service;
  }

  const line = Key('strava-import-unreadable-maps');

  testWidgets('a run whose map holds its photos back says what to do first',
      (tester) async {
    await pumpResult(tester, photosHeld: ['big']);
    final held = l10n.importResultPhotosHeld(1, l10n.runDetailBlockedDropTrack);
    expect(held, contains('Upload without the trace'));
    expect(find.text(held), findsNothing, reason: 'no such run is here');

    await tester.runAsync(() async {
      await store.save(Run(
        id: 'big',
        startedAt: DateTime.utc(2024, 3, 1),
        duration: const Duration(minutes: 30),
        distanceMetres: 5000,
        track: const [],
        source: RunSource.strava,
        externalId: 'strava:1',
      ));
      await store.markBlocked({'big': RunPushBlockReason.trackTooLarge});
    });
    await tester.pump();
    expect(find.text(held), findsOneWidget);
    expect(find.text(l10n.importResultMissingPhotos(1)), findsNothing);

    await tester.runAsync(() => store.clearBlocked(['big']));
    await tester.pump();
    expect(find.text(held), findsNothing);
    expect(find.text(l10n.importResultMissingPhotos(1)), findsOneWidget);
  });

  testWidgets('two runs kept without their map are counted and named',
      (tester) async {
    await pumpResult(tester, unreadable: [
      _unreadable('Morning Run', '2024-03-17T06:30:00.000Z'),
      _unreadable('9000000002', null),
    ]);

    expect(find.text(l10n.importResultAdded(4)), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(line)).data,
        l10n.importResultUnreadableMaps(2));
    expect(l10n.importResultUnreadableMaps(2), startsWith('2 runs are here'));
    expect(find.text('Morning Run'), findsNothing);

    await tester.tap(find.text(l10n.importResultUnreadableMapsShow));
    await tester.pumpAndSettle();

    expect(find.text('Morning Run'), findsOneWidget);
    expect(
        find.text(formatDateMed(DateTime.utc(2024, 3, 17, 6, 30), 'en')),
        findsOneWidget);
    expect(find.text('9000000002'), findsOneWidget);
    expect(find.text(l10n.importFailuresNoDate), findsOneWidget);
    expect(find.textContaining('not listed'), findsNothing);
  });

  testWidgets('runs left out because they were deleted are said, not counted as '
      'added', (tester) async {
    await pumpResult(tester, inTrash: ['a']);
    expect(find.text(l10n.importResultAdded(3)), findsOneWidget);
    expect(find.text(l10n.recentlyDeletedRunsNotAdded(1)), findsOneWidget);
    await tester.tap(find.text(l10n.importResultClose));
    await tester.pumpAndSettle();
    expect(find.text(l10n.recentlyDeletedRunsNotAdded(1)), findsNothing);

    await pumpResult(tester, inTrash: ['a', 'b', 'c', 'd']);
    expect(find.text(l10n.importResultAdded(0)), findsOneWidget);
    expect(find.text(l10n.importResultPrivate), findsNothing);
    expect(find.text(l10n.importResultSeeRuns), findsNothing);
  });

  testWidgets('one run kept without its map reads in the singular',
      (tester) async {
    await pumpResult(tester,
        unreadable: [_unreadable('Lunch Run', '2024-03-18T12:00:00.000Z')]);

    expect(tester.widget<Text>(find.byKey(line)).data,
        l10n.importResultUnreadableMaps(1));
    expect(l10n.importResultUnreadableMaps(1), startsWith('1 run is here'));
  });

  testWidgets('runs past what the list holds are counted, not dropped',
      (tester) async {
    await pumpResult(tester,
        unreadable: [
          _unreadable('Morning Run', '2024-03-17T06:30:00.000Z'),
          _unreadable('Evening Run', '2024-03-17T18:30:00.000Z'),
        ],
        truncated: 3);

    expect(tester.widget<Text>(find.byKey(line)).data,
        l10n.importResultUnreadableMaps(5));
    await tester.tap(find.text(l10n.importResultUnreadableMapsShow));
    await tester.pumpAndSettle();
    expect(find.text(l10n.importResultUnreadableMapsMore(3)), findsOneWidget);
  });

  testWidgets('maps given to runs that had none, and ones to try again, are said',
      (tester) async {
    await pumpResult(tester,
        filled: 2, missing: [_unreadable('Canal run', '2024-03-17T06:30:00Z')]);
    expect(find.text(l10n.importResultFilledMaps(2)), findsOneWidget);
    expect(find.textContaining('privacy zones'), findsNothing);
    expect(find.byKey(const Key('strava-import-missing-maps')), findsOneWidget);
    expect(find.text(l10n.importResultMissingMaps(1)), findsOneWidget);
    expect(find.byKey(line), findsNothing);
  });

  testWidgets('a map other people can now see is said, with the privacy zones '
      'and where to change it', (tester) async {
    await pumpResult(tester, filled: 2, shown: 1);
    final said = l10n.importResultShownMaps(1);
    expect(said, contains('privacy zones are applied'));
    expect(find.text(said), findsOneWidget);
  });

  testWidgets('a map too large for the account is said apart, and named',
      (tester) async {
    await pumpResult(tester,
        tooLarge: [_unreadable('Ten years', '2024-03-17T06:30:00Z')]);
    final text = tester
        .widget<Text>(find.byKey(const Key('strava-import-too-large-maps')))
        .data!;
    expect(text, l10n.importResultTooLargeMaps(1));
    expect(text, isNot(contains('Choose the same file again')));
    expect(find.byKey(const Key('strava-import-missing-maps')), findsNothing);
    expect(find.byKey(line), findsNothing);

    await tester.tap(find.text(l10n.importResultUnreadableMapsShow));
    await tester.pumpAndSettle();
    expect(find.text('Ten years'), findsOneWidget);
  });

  testWidgets('photos given to runs owed them, and ones to try again, are said',
      (tester) async {
    await pumpResult(tester, filledPhotos: 3, missingPhotos: 1);
    expect(find.text(l10n.importResultFilledPhotos(3)), findsOneWidget);
    expect(find.text(l10n.importResultMissingPhotos(1)), findsOneWidget);
  });

  testWidgets('a result with every map read says nothing about maps',
      (tester) async {
    await pumpResult(tester);

    expect(find.text(l10n.importResultAdded(4)), findsOneWidget);
    expect(find.byKey(line), findsNothing);
    expect(find.text(l10n.importResultUnreadableMapsShow), findsNothing);
  });

  testWidgets('runs whose map was not theirs are counted and named',
      (tester) async {
    const said = Key('strava-import-unfit-maps');
    await pumpResult(tester);
    expect(find.byKey(said), findsNothing);

    await pumpResult(tester,
        unfit: [_unreadable('Canal run', '2024-03-17T06:30:00Z')]);
    expect(
        tester.widget<Text>(find.byKey(said)).data,
        "1 run is here without its map, because the track in the file did "
        "not match the run's time or distance.");
    await tester.tap(find.text(l10n.importResultUnreadableMapsShow));
    await tester.pumpAndSettle();
    expect(find.text('Canal run'), findsOneWidget);
    expect(l10n.importResultUnfitMaps(2), startsWith('2 runs are here without their maps'));
  });

  testWidgets('runs that keep a short map because others see them are counted',
      (tester) async {
    const said = Key('strava-import-shared-maps');
    await pumpResult(tester);
    expect(find.byKey(said), findsNothing);

    await pumpResult(tester,
        shared: [_unreadable('Canal run', '2024-03-17T06:30:00Z')]);
    expect(tester.widget<Text>(find.byKey(said)).data,
        l10n.importResultSharedMaps(1));
    await tester.tap(find.text(l10n.importResultUnreadableMapsShow));
    await tester.pumpAndSettle();
    expect(find.text('Canal run'), findsOneWidget);
  });

  testWidgets('closing the result puts the unreadable maps away',
      (tester) async {
    final service = await pumpResult(tester,
        unreadable: [_unreadable('Lunch Run', '2024-03-18T12:00:00.000Z')]);

    await tester.runAsync(service.dismiss);
    await tester.pump();

    expect(find.byKey(line), findsNothing);
    expect(service.unreadableMaps.isEmpty, isTrue);
  });
}
