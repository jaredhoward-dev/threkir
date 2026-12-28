import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:archive/archive.dart';
import 'package:core_models/core_models.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show ListCard;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/health_connect_importer.dart';
import '../lib/import_failures.dart';
import '../lib/imported_run_id.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_run_store.dart';
import '../lib/screens/import_screen.dart';
import '../lib/strava_import_service.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';

/// Behavioural cover for the three file-picked import paths — Strava export
/// ZIP, CSV summary, full-backup ZIP.
///
/// § 659 seamed the four Health Connect platform calls but not `FilePicker`,
/// so these three could only ever be driven as far as their parser; the
/// screen's own reading, error handling and reporting around it were
/// untested. `pickFilesFn` is the same nullable-`…Fn`-defaulting-to-the-real-
/// static seam, so each path runs end to end against a file on disk.
///
/// What is deliberately NOT re-tested here is the shared `_saveImportedRuns`
/// push loop — `import_cloud_push_deferred_test.dart` owns that.

late Directory _tmp;

Future<LocalRunStore> _makeStore() async {
  final store = LocalRunStore();
  await store.init(
      overrideDirectory: Directory('${_tmp.path}/runs')..createSync());
  return store;
}

File _write(String name, List<int> bytes) =>
    File('${_tmp.path}/$name')..writeAsBytesSync(bytes);

Future<FilePickerResult?> Function({
  FileType type,
  List<String>? allowedExtensions,
}) _picks(File? file, {bool withoutPath = false}) =>
    ({FileType type = FileType.any, List<String>? allowedExtensions}) async =>
        file == null
            ? null
            : FilePickerResult([
                PlatformFile(
                  path: withoutPath ? null : file.path,
                  name: file.uri.pathSegments.last,
                  size: file.lengthSync(),
                ),
              ]);

const _gpx = '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="Strava"><trk><name>Morning Run</name><trkseg>
<trkpt lat="51.5000" lon="-0.1000"><ele>10</ele><time>2026-04-09T07:30:00Z</time></trkpt>
<trkpt lat="51.5090" lon="-0.1000"><ele>12</ele><time>2026-04-09T07:35:00Z</time></trkpt>
<trkpt lat="51.5180" lon="-0.1000"><ele>11</ele><time>2026-04-09T07:40:00Z</time></trkpt>
</trkseg></trk></gpx>''';

Uint8List _stravaZip({String? csv, bool withTrack = true}) {
  final archive = Archive();
  final body = csv ??
      'Activity ID,Activity Date,Activity Name,Activity Type,Elapsed Time,Distance,Filename\n'
          '778899,"Apr 9, 2026, 7:30:00 AM",Morning Run,Run,1800,2,activities/778899.gpx\n';
  final csvBytes = utf8.encode(body);
  archive.addFile(ArchiveFile('activities.csv', csvBytes.length, csvBytes));
  if (withTrack) {
    final gpx = utf8.encode(_gpx);
    archive.addFile(ArchiveFile('activities/778899.gpx', gpx.length, gpx));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void _addJson(Archive archive, String path, Object body) {
  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(body)));
  archive.addFile(ArchiveFile(path, bytes.length, bytes));
}

/// An account a backup restores into, whose health-data consent is [consent],
/// or cannot be read when that is null.
class _Account extends ApiClient {
  _Account(this.consent);
  final bool? consent;

  @override
  String? get userId => 'user-1';
  @override
  Future<bool> fetchHealthDataConsented() async =>
      consent ?? (throw const SocketException('offline'));
  @override
  Future<OwnedRows> fetchOwnedRows() async => const OwnedRows();
  @override
  Future<Map<String, DeletedRun>> trashedRuns() async => const {};
  @override
  Future<bool> upsertRunRowRaw(Map<String, dynamic> row) async => true;
  @override
  Future<void> uploadHrSeriesBytes(
      {required String userId,
      required String runId,
      required Uint8List gzippedBytes}) async {}
}

/// An account a CSV of runs is imported into. Its own runs can be read only
/// while [readable].
class _CsvAccount extends ApiClient {
  _CsvAccount({
    this.readable = true,
    this.trashed = const {},
    this.events = const {},
  });
  final bool readable;
  final Set<String> trashed;
  final Set<String> events;
  final List<Run> pushed = [];

  T _read<T>(T value) =>
      readable ? value : throw const SocketException('offline');

  @override
  String? get userId => 'ben';
  @override
  Future<bool> fetchHealthDataConsented() async => _read(true);
  @override
  Future<Set<String>> fetchOwnedRunIds() async => _read(const {});
  @override
  Future<Set<String>> trashedRunIds() async => _read(trashed);
  @override
  Future<Set<String>> fetchExistingEventIds(List<String> ids) async =>
      _read(ids.toSet().intersection(events));
  @override
  Future<RunPushOutcome> saveImportedRuns(List<Run> runs,
      {void Function(int saved)? onProgress}) async {
    _read(null);
    pushed.addAll(runs);
    return const RunPushOutcome();
  }
}

String _fileRunId(int n) => '22222222-2222-4222-8222-00000000000$n';
const _seenEvent = '11111111-1111-4111-8111-00000000000a';
const _unseenEvent = '11111111-1111-4111-8111-00000000000b';
const _listing = '11111111-1111-4111-8111-00000000000c';

/// The server's `runs.csv`, cut to the columns these cases turn on.
File _serverCsv() => _write(
    'runs.csv',
    utf8.encode('id,started_at,distance_m,duration_s,source,event_id,'
        'race_listing_id,external_id\n'
        '${_fileRunId(1)},2026-04-09T07:30:00Z,5000,1800,app,$_seenEvent,'
        '$_listing,\n'
        '${_fileRunId(2)},2026-04-10T07:30:00Z,10000,3600,app,$_unseenEvent,,\n'
        '${_fileRunId(3)},2026-04-11T07:30:00Z,8000,2900,app,,,\n'));

Uint8List _backupZip({Map<String, dynamic>? manifest, bool heartRate = false}) {
  final archive = Archive();
  if (heartRate) _addJson(archive, 'hr/backup-run-1.hr.json.gz', const []);
  _addJson(
      archive,
      'manifest.json',
      manifest ??
          {
            'format': 'run-app-backup',
            'version': 1,
            'exported_at': '2026-04-09T00:00:00Z',
          });
  _addJson(archive, 'runs.json', [
    {
      'id': 'backup-run-1',
      'started_at': '2026-04-09T07:30:00Z',
      'duration_s': 1800,
      'distance_m': 5000,
      'source': 'app',
      'metadata': {'activity_type': 'run'},
    },
  ]);
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Future<void> _pump(
  WidgetTester tester,
  LocalRunStore store,
  File? picked, {
  bool withoutPath = false,
  ApiClient? api,
}) async {
  await tester.binding.setSurfaceSize(const Size(800, 2400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ImportScreen(
          runStore: store,
          apiClient: api,
          pickFilesFn: _picks(picked, withoutPath: withoutPath)),
    ),
  );
  await tester.pump();
}

/// Drives a tap through real disk I/O and `compute` — neither can be advanced
/// by the fake clock — and waits for [until], the status the import settles on.
Future<void> _tapUntil(
  WidgetTester tester,
  Finder button, {
  required bool Function() until,
  required String describe,
}) async {
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.runAsync(() async {
    await tester.tap(button);
    await tester.pump();
  });
  await pumpUntil(tester, until, describe: describe);
}

/// [_tapUntil] for the one case that asserts an ABSENCE.
///
/// A pick carrying no readable path returns before the screen sets any state
/// at all, so there is no condition to poll: the window is deliberately fixed
/// and generous, to give a wrong outcome every chance to appear before it is
/// asserted absent.
Future<void> _tapAndDrain(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.runAsync(() async {
    await tester.tap(button);
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 600));
  });
  await tester.pump();
}

Finder get _stravaButton =>
    find.widgetWithText(FilledButton, 'Import Strava ZIP');
Finder get _csvButton => find.widgetWithText(FilledButton, 'Import CSV');
Finder get _backupButton =>
    find.widgetWithText(FilledButton, 'Restore backup ZIP');

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    _tmp = Directory.systemTemp.createTempSync('import_paths_test_');
  });
  tearDown(() {
    if (_tmp.existsSync()) _tmp.deleteSync(recursive: true);
  });

  group('Strava export ZIP', () {
    testWidgets('a well-formed export imports its activities', (tester) async {
      final store = await _makeStore();
      await _pump(tester, store, _write('strava.zip', _stravaZip()));

      await _tapUntil(tester, _stravaButton,
          until: () => tester.any(find.text(l10n.importResultAdded(1))),
          describe: 'the Strava import to report one activity imported');

      expect(store.summaryRuns, hasLength(1));
      // An imported run is not held in memory, so this reads its file.
      final saved = await tester
          .runAsync(() => store.runById(store.summaryRuns.single.id));
      expect(saved!.externalId, 'strava:778899');
      expect(saved.track, hasLength(3));
      expect(saved.metadata?['title'], 'Morning Run');
      expect(find.text(l10n.importResultAdded(1)), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
    });

    testWidgets('a ZIP that is not a Strava export says so', (tester) async {
      final store = await _makeStore();
      final archive = Archive();
      final junk = utf8.encode('nothing here');
      archive.addFile(ArchiveFile('readme.txt', junk.length, junk));
      await _pump(
          tester, store, _write('other.zip', ZipEncoder().encode(archive)));

      await _tapUntil(tester, _stravaButton,
          until: () => tester.any(find.text(
              l10n.importStravaFailed(l10n.importRefusedNotStravaExport))),
          describe: 'the archive to be rejected as not a Strava export');

      expect(store.summaryRuns, isEmpty);
      expect(
          find.text(l10n.importStravaFailed(l10n.importRefusedNotStravaExport)),
          findsOneWidget);
      expect(find.textContaining('activities.csv found'), findsNothing);
      // In the card it was started from, and drawn as a failure.
      final card = find.ancestor(
          of: _stravaButton, matching: find.byType(ListCard));
      final status = find.descendant(
          of: card, matching: find.byKey(const Key('strava-import-result')));
      expect(status, findsOneWidget);
      expect(find.descendant(of: status, matching: find.byIcon(Icons.error_outline)),
          findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
    });

    testWidgets('a file that is not a ZIP fails visibly rather than silently',
        (tester) async {
      final store = await _makeStore();
      await _pump(tester, store,
          _write('corrupt.zip', utf8.encode('this is not a zip archive')));

      await _tapUntil(tester, _stravaButton,
          until: () => tester.any(find.textContaining('Import failed:')),
          describe: 'the unreadable file to surface an import failure');

      expect(store.summaryRuns, isEmpty);
      // Something failure-shaped must show — a silent "nothing happened" is
      // the outcome the report exists to stop. The decoder reads the bytes as
      // an empty archive, so the refusal is the missing activities.csv, in
      // the catalogue's words.
      expect(
          find.text(l10n.importStravaFailed(l10n.importRefusedNotStravaExport)),
          findsOneWidget);
    });

    testWidgets('a row whose track file is missing is reported, not dropped',
        (tester) async {
      final store = await _makeStore();
      await _pump(
          tester, store, _write('strava.zip', _stravaZip(withTrack: false)));

      await _tapUntil(tester, _stravaButton,
          until: () => tester.any(find.text(l10n.importFailuresHeading(1))),
          describe: 'the missing track file to be reported as an error');

      expect(store.summaryRuns, isEmpty);
      expect(find.text(l10n.importFailuresHeading(1)), findsOneWidget);
      expect(find.text(l10n.importResultAdded(0)), findsOneWidget);
    });

    testWidgets('a manual activity with no track file still imports',
        (tester) async {
      // Strava leaves `Filename` empty for a manually-entered or indoor
      // activity. Mobile used to `continue` past those rows before any
      // counter, so a migrating runner's treadmill history vanished from a
      // ZIP that reported a clean import — while web imported the same rows
      // trackless off the CSV's own numbers.
      final store = await _makeStore();
      await _pump(
        tester,
        store,
        _write(
            'manual.zip',
            _stravaZip(
                csv:
                    'Activity ID,Activity Date,Activity Name,Activity Type,Elapsed Time,Distance,Filename\n'
                    '4242,"Apr 9, 2026, 6:00:00 AM",Treadmill 8k,Run,2400,8,\n',
                withTrack: false)),
      );

      await _tapUntil(tester, _stravaButton,
          until: () => tester.any(find.text(l10n.importResultAdded(1))),
          describe: 'the track-less manual activity to import');

      expect(store.summaryRuns, hasLength(1));
      // An imported run is not held in memory, so this reads its file.
      final saved = await tester
          .runAsync(() => store.runById(store.summaryRuns.single.id));
      expect(saved!.externalId, 'strava:4242');
      expect(saved.track, isEmpty);
      expect(saved.distanceMetres, 8000);
      expect(saved.duration, const Duration(seconds: 2400));
      expect(find.text(l10n.importResultAdded(1)), findsOneWidget);
    });

    testWidgets('a short row missing its Filename cell still imports',
        (tester) async {
      final store = await _makeStore();
      await _pump(
        tester,
        store,
        _write(
            'short.zip',
            _stravaZip(
                csv:
                    'Activity ID,Activity Date,Activity Name,Activity Type,Elapsed Time,Distance,Filename\n'
                    '5151,"Apr 9, 2026, 6:00:00 AM",Rowing erg,Run,1200,5\n',
                withTrack: false)),
      );

      await _tapUntil(tester, _stravaButton,
          until: () => tester.any(find.text(l10n.importResultAdded(1))),
          describe: 'the Strava import to report one activity imported');

      expect(store.summaryRuns, hasLength(1));
      expect(find.text(l10n.importResultAdded(1)), findsOneWidget);
    });

    testWidgets('a cancelled pick changes nothing', (tester) async {
      final store = await _makeStore();
      await _pump(tester, store, null);

      await _tapAndDrain(tester, _stravaButton);

      expect(store.summaryRuns, isEmpty);
      expect(find.text(l10n.importStatusReadingExport), findsNothing);
    });
  
    testWidgets('leaving the screen does not stop the import, and coming back '
        'shows the result until it is closed', (tester) async {
      final store = await _makeStore();
      await _pump(tester, store, _write('strava.zip', _stravaZip()));
      final service = StravaImportService.of(store);
      await tester.ensureVisible(_stravaButton);
      await tester.runAsync(() async {
        await tester.tap(_stravaButton);
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        expect(service.progress.phase, isNot(StravaImportPhase.done));
        await service.debugRunning;
      });
      expect(store.summaryRuns, hasLength(1));

      await _pump(tester, store, null);
      expect(find.text(l10n.importResultAdded(1)), findsOneWidget);
      expect(find.text(l10n.importResultPrivate), findsOneWidget);
      expect(find.text(l10n.importResultToUpload(1)), findsOneWidget);
      await tester.ensureVisible(find.text(l10n.importResultClose));
      await tester.runAsync(() => tester.tap(find.text(l10n.importResultClose)));
      await tester.pump();
      expect(find.byKey(const Key('strava-import-result')), findsNothing);
    });

    testWidgets('what was left out is counted by kind', (tester) async {
      final store = await _makeStore();
      await _pump(
        tester,
        store,
        _write(
            'mixed.zip',
            _stravaZip(
                csv:
                    'Activity ID,Activity Date,Activity Name,Activity Type,Elapsed Time,Distance,Filename\n'
                    '1,"Apr 9, 2026, 6:00:00 AM",Run,Run,1200,5,\n'
                    '2,"Apr 10, 2026, 6:00:00 AM",Ride,Ride,1200,9,\n'
                    '3,"Apr 11, 2026, 6:00:00 AM",Ride,E-Bike Ride,1200,9,\n'
                    '4,"Apr 12, 2026, 6:00:00 AM",Swim,Swim,1200,1,\n',
                withTrack: false)),
      );
      await _tapUntil(tester, _stravaButton,
          until: () => tester.any(find.text(l10n.importResultAdded(1))),
          describe: 'the Strava import to finish');
      expect(
          find.text(l10n.importResultLeftOut(
              '${l10n.importLeftOutRide(2)}, ${l10n.importLeftOutSwim(1)}')),
          findsOneWidget);
      expect(store.summaryRuns, hasLength(1));
    });
  });

  group('CSV summary', () {
    testWidgets('a well-formed CSV imports its rows', (tester) async {
      final store = await _makeStore();
      await _pump(
        tester,
        store,
        _write(
            'runs.csv',
            utf8.encode('date,distance_m,duration_s,pace_s_per_km,source\n'
                '2026-04-09T07:30:00Z,5000,1800,360,app\n'
                '2026-04-10T07:30:00Z,10000,3600,360,app\n')),
      );

      await _tapUntil(tester, _csvButton,
          until: () => tester.any(find.text(l10n.importStatusImported(2, 'CSV'))),
          describe: 'the CSV import to report both rows imported');

      expect(store.summaryRuns, hasLength(2));
      expect(find.text(l10n.importStatusImported(2, 'CSV')), findsOneWidget);
    });

    testWidgets('a run already here is skipped, and the screen says so',
        (tester) async {
      final store = await _makeStore();
      final mine = Run(
        id: 'mine',
        startedAt: DateTime.utc(2026, 4, 9, 7, 30),
        duration: const Duration(seconds: 1800),
        distanceMetres: 5000.4,
        track: const [],
        source: RunSource.app,
        metadata: const {'activity_type': 'cycle'},
      );
      await tester.runAsync(() => store.save(mine));
      await _pump(
        tester,
        store,
        _write(
            'again.csv',
            utf8.encode('date,distance_m,duration_s,pace_s_per_km,source\n'
                '2026-04-09T07:30:00Z,5000,1800,360,app\n'
                '2026-04-10T07:30:00Z,10000,3600,360,app\n')),
      );

      await _tapUntil(tester, _csvButton,
          until: () => tester
              .any(find.textContaining(l10n.importStatusAlreadyHere(1))),
          describe: 'the CSV import to report the run it skipped');

      expect(store.summaryRuns, hasLength(2));
    });

    testWidgets('a lap that began after one from another source had ended is '
        'added', (tester) async {
      final store = await _makeStore();
      await tester.runAsync(() => store.save(Run(
            id: 'watch-lap',
            startedAt: DateTime.utc(2026, 4, 9, 7, 30),
            duration: const Duration(seconds: 60),
            distanceMetres: 300,
            track: const [],
            source: RunSource.garmin,
          )));
      await _pump(
        tester,
        store,
        _write(
            'laps.csv',
            utf8.encode('date,distance_m,duration_s,pace_s_per_km,source\n'
                '2026-04-09T07:30:05Z,302,58,192,app\n'
                '2026-04-09T07:31:30Z,300,60,200,app\n')),
      );

      await _tapUntil(tester, _csvButton,
          until: () => tester.any(find.textContaining(
              l10n.importStatusImported(1, 'CSV'))),
          describe: 'the CSV import to add the second lap');

      expect(store.summaryRuns.map((r) => r.startedAt), unorderedEquals([
        DateTime.utc(2026, 4, 9, 7, 30),
        DateTime.utc(2026, 4, 9, 7, 31, 30),
      ]));
    });

    testWidgets('another account\'s runs come in under ids of their own',
        (tester) async {
      final store = await _makeStore();
      final api = _CsvAccount(
          trashed: {_fileRunId(3)}, events: const {_seenEvent});
      await _pump(tester, store, _serverCsv(), api: api);

      await _tapUntil(tester, _csvButton,
          until: () => tester
              .any(find.textContaining(l10n.recentlyDeletedRunsNotAdded(1))),
          describe: 'the CSV import to name the run in Recently deleted');

      expect(api.pushed.map((r) => r.id), [
        restoredCopyId('ben', _fileRunId(1)),
        restoredCopyId('ben', _fileRunId(2)),
      ]);
      expect(api.pushed[0].metadata![MetadataKeys.eventId], _seenEvent);
      expect(api.pushed[0].metadata![MetadataKeys.raceListingId], _listing);
      expect(api.pushed[1].metadata, isNot(contains(MetadataKeys.eventId)));
      expect(store.summaryRuns, hasLength(2));
    });

    testWidgets('with the account out of reach, no copy takes a server run\'s '
        'id', (tester) async {
      final store = await _makeStore();
      await _pump(tester, store, _serverCsv(),
          api: _CsvAccount(readable: false));

      await _tapUntil(tester, _csvButton,
          until: () => tester
              .any(find.text(l10n.importStatusCloudPushDeferred(3))),
          describe: 'the CSV import to say the upload waits');

      final ids = store.summaryRuns.map((r) => r.id).toSet();
      expect(ids, {
        for (final n in [1, 2, 3]) restoredCopyId('ben', _fileRunId(n)),
      });
      expect(store.unsyncedRuns, hasLength(3));
    });

    testWidgets('a header missing required columns is reported',
        (tester) async {
      final store = await _makeStore();
      await _pump(
        tester,
        store,
        _write('bad.csv', utf8.encode('name,notes\nMorning run,felt good\n')),
      );

      await _tapUntil(tester, _csvButton,
          until: () => tester.any(find.text(l10n.importFailuresHeading(1))),
          describe: 'the bad CSV header to be reported as a failure');

      expect(store.summaryRuns, isEmpty);
      expect(find.text(l10n.importFailuresHeading(1)), findsOneWidget);
      await tester.tap(find.text(l10n.importFailuresShowDetail));
      await tester.pumpAndSettle();
      expect(find.textContaining(l10n.importFailuresReasonUnparseable),
          findsWidgets);
    });

    testWidgets('an unreadable row fails alone, not the whole file',
        (tester) async {
      final store = await _makeStore();
      await _pump(
        tester,
        store,
        _write(
            'mixed.csv',
            utf8.encode('date,distance_m,duration_s\n'
                '2026-04-09T07:30:00Z,5000,1800\n'
                'not-a-date,5000,1800\n')),
      );

      await _tapUntil(tester, _csvButton,
          until: () => tester.any(find.text(l10n.importStatusImportedWithErrors(1, 1))),
          describe: 'the CSV import to report one row in and one failed');

      expect(store.summaryRuns, hasLength(1));
      expect(
          find.text(l10n.importStatusImportedWithErrors(1, 1)), findsOneWidget);
      expect(find.text(l10n.importFailuresHeading(1)), findsOneWidget);
    });
  });

  group('backup ZIP', () {
    testWidgets('a well-formed backup restores its runs', (tester) async {
      final store = await _makeStore();
      await _pump(tester, store, _write('backup.zip', _backupZip()));

      await _tapUntil(tester, _backupButton,
          until: () => tester.any(find.text(l10n.importStatusBackupRestored(1, 0, 0))),
          describe: 'the backup to report its restore');

      expect(store.summaryRuns.single.id, 'backup-run-1');
      expect(
          find.text(l10n.importStatusBackupRestored(1, 0, 0)), findsOneWidget);
      expect(find.text(l10n.importErrorsHeader), findsOneWidget);
    });

    testWidgets('a restore that left health data out says why, and offers '
        'consent only when it was not given', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.runAsync(initializeTestSupabase);
      final store = await _makeStore();
      final zip = _write('hr.zip', _backupZip(heartRate: true));
      final notAgreed = find.text(l10n.importRestoreWarnHealthNoConsent);
      final unchecked = find.text(l10n.importRestoreWarnHealthUnchecked);
      final review = find.text(l10n.healthConsentGiveAction);
      for (final consent in [false, null, true]) {
        await tester.pumpWidget(const SizedBox());
        await _pump(tester, store, zip, api: _Account(consent));
        await _tapUntil(tester, _backupButton,
            until: () => tester
                .any(find.text(l10n.importStatusBackupRestored(1, 0, 0))),
            describe: 'the backup to report its restore');
        expect(notAgreed, consent == false ? findsOneWidget : findsNothing);
        expect(review, consent == false ? findsOneWidget : findsNothing);
        expect(unchecked, consent == null ? findsOneWidget : findsNothing);
      }
    });

    testWidgets('an archive that is not a backup says so', (tester) async {
      final store = await _makeStore();
      await _pump(
        tester,
        store,
        _write('notbackup.zip',
            _backupZip(manifest: {'format': 'something-else', 'version': 1})),
      );

      await _tapUntil(tester, _backupButton,
          until: () => tester.any(find.text(
              l10n.importBackupFailed(l10n.importRefusedNotBackup))),
          describe: 'the archive to be rejected as not a backup');

      expect(store.summaryRuns, isEmpty);
      expect(find.text(l10n.importBackupFailed(l10n.importRefusedNotBackup)),
          findsOneWidget);
      expect(find.textContaining('manifest.json'), findsNothing);
    });

    testWidgets('a backup from a newer app version refuses', (tester) async {
      final store = await _makeStore();
      await _pump(
        tester,
        store,
        _write('newer.zip',
            _backupZip(manifest: {'format': 'run-app-backup', 'version': 99})),
      );

      await _tapUntil(tester, _backupButton,
          until: () => tester.any(find.text(
              l10n.importBackupFailed(l10n.importRefusedBackupTooNew))),
          describe: 'the newer-version backup to be refused');

      expect(store.summaryRuns, isEmpty);
      expect(
          find.text(l10n.importBackupFailed(l10n.importRefusedBackupTooNew)),
          findsOneWidget);
    });

    testWidgets('a pick with no readable path is a no-op on all three paths',
        (tester) async {
      // A `FilePickerResult` can carry a `PlatformFile` with a null `path`.
      // The CSV and backup paths guarded it; the Strava path dereferenced it
      // with `!`, so the runner was shown a Dart null-check error instead.
      final store = await _makeStore();
      await _pump(tester, store, _write('any.zip', _stravaZip()),
          withoutPath: true);

      for (final button in [_stravaButton, _csvButton, _backupButton]) {
        await _tapAndDrain(tester, button);
        expect(find.textContaining('Null check operator'), findsNothing);
      }
      expect(store.summaryRuns, isEmpty);
    });

    testWidgets('a file that is not a ZIP fails visibly', (tester) async {
      final store = await _makeStore();
      await _pump(tester, store,
          _write('corrupt2.zip', utf8.encode('definitely not a zip')));

      await _tapUntil(tester, _backupButton,
          until: () => tester.any(find.textContaining('Backup restore failed:')),
          describe: 'the corrupt archive to surface a restore failure');

      expect(store.summaryRuns, isEmpty);
      expect(find.textContaining('Backup restore failed:'), findsOneWidget);
    });
  });

  // Health Connect hands back records, never a file the runner picked, so a
  // FormatException on these paths is a parsing bug of ours — it must not
  // tell the runner their file is unreadable.
  group('Health Connect', () {
    Future<void> pumpHealth(
      WidgetTester tester,
      LocalRunStore store, {
      required Future<HealthConnectImport> Function() workouts,
      Future<HealthConnectRoutes> Function()? routes,
      ApiClient? api,
    }) async {
      await tester.binding.setSurfaceSize(const Size(800, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ImportScreen(
            runStore: store,
            apiClient: api,
            requestHealthPermissionFn: () async => true,
            fetchHealthWorkoutsFn: workouts,
            requestHealthRoutePermissionFn: () async => true,
            fetchHealthRoutesFn: routes,
          ),
        ),
      );
      await tester.pump();
    }

    final label = healthLabelFor(l10n, isIOS: Platform.isIOS);
    final failed = l10n.importHealthFailed(label, l10n.authErrorGeneric);

    testWidgets('a run two apps wrote to the health store is imported once',
        (tester) async {
      final store = await _makeStore();
      Run copy(String id, int day, int startSecond, double metres) => Run(
            id: id,
            startedAt: DateTime.utc(2026, 4, day, 7, 0, startSecond),
            duration: const Duration(minutes: 50),
            distanceMetres: metres,
            track: const [],
            source: Platform.isIOS
                ? RunSource.healthkit
                : RunSource.healthconnect,
            externalId: 'health:$id',
          );
      await pumpHealth(
        tester,
        store,
        workouts: () async => (
          runs: [
            copy('from-watch-app', 15, 0, 10000),
            copy('from-other-app', 15, 20, 10090),
            copy('next-day', 16, 0, 10000),
          ],
          withheldSessionIds: <String>{},
          failures: newImportFailureLog(),
        ),
      );

      await _tapUntil(
          tester, find.widgetWithText(FilledButton, 'Import from $label'),
          until: () => tester
              .any(find.textContaining(RegExp(r'Imported \d+ runs? from'))),
          describe: 'the health import to finish');

      expect([for (final r in store.summaryRuns) r.id],
          unorderedEquals(['from-watch-app', 'next-day']));
      expect(find.textContaining(l10n.importStatusImported(2, label)),
          findsOneWidget);
      expect(
          find.textContaining(l10n.importHealthCopiesAddedOnce(1, label)),
          findsOneWidget);
    });

    testWidgets(
        'a run that was there twice and is already stored is not reported as '
        'added once', (tester) async {
      final store = await _makeStore();
      final source =
          Platform.isIOS ? RunSource.healthkit : RunSource.healthconnect;
      Run copy(String id, int startSecond, double metres) => Run(
            id: id,
            startedAt: DateTime.utc(2026, 4, 15, 7, 0, startSecond),
            duration: const Duration(minutes: 50),
            distanceMetres: metres,
            track: const [],
            source: source,
            externalId: 'health:$id',
          );
      await tester.runAsync(() => store.save(copy('from-watch-app', 0, 10000)));
      await pumpHealth(
        tester,
        store,
        workouts: () async => (
          runs: [
            copy('from-watch-app', 0, 10000),
            copy('from-other-app', 20, 10090),
          ],
          withheldSessionIds: <String>{},
          failures: newImportFailureLog(),
        ),
      );

      await _tapUntil(
          tester, find.widgetWithText(FilledButton, 'Import from $label'),
          until: () => tester
              .any(find.textContaining(RegExp(r'Imported \d+ runs? from'))),
          describe: 'the health import to finish');

      expect(store.summaryRuns, hasLength(1));
      expect(find.textContaining('twice'), findsNothing);
    });

    testWidgets(
        'a heart rate taken from the copy left out is not kept without '
        'health-data consent', (tester) async {
      final store = await _makeStore();
      Run copy(String id, int startSecond, double? bpm) => Run(
            id: id,
            startedAt: DateTime.utc(2026, 4, 15, 7, 0, startSecond),
            duration: const Duration(minutes: 50),
            distanceMetres: 10000,
            track: const [],
            source: Platform.isIOS
                ? RunSource.healthkit
                : RunSource.healthconnect,
            externalId: 'health:$id',
            metadata: {if (bpm != null) MetadataKeys.avgBpm: bpm},
          );
      await pumpHealth(
        tester,
        store,
        api: _Account(false),
        workouts: () async => (
          runs: [copy('kept', 0, null), copy('left-out', 20, 151)],
          withheldSessionIds: <String>{},
          failures: newImportFailureLog(),
        ),
      );

      await _tapUntil(
          tester, find.widgetWithText(FilledButton, 'Import from $label'),
          until: () => tester
              .any(find.textContaining(RegExp(r'Imported \d+ runs? from'))),
          describe: 'the health import to finish');

      final stored = await tester.runAsync(() => store.runById('kept'));
      expect(stored, isNotNull);
      expect(runHasHeartRate(stored!), isFalse);
      expect(find.text(l10n.importHeartRateNotKept(1)), findsOneWidget);
    });

    Run session(String id, int startSecond, double metres,
            {List<Waypoint> track = const []}) =>
        Run(
          id: id,
          startedAt: DateTime.utc(2026, 4, 15, 7, 0, startSecond),
          duration: const Duration(minutes: 50),
          distanceMetres: metres,
          track: track,
          source: RunSource.healthconnect,
          externalId: 'healthconnect:$id',
        );
    final route = [
      Waypoint(lat: 51.5, lng: -0.1, timestamp: DateTime.utc(2026, 4, 15, 7)),
      Waypoint(
          lat: 51.501, lng: -0.1, timestamp: DateTime.utc(2026, 4, 15, 7, 1)),
    ];

    for (final withheldFirst in [false, true]) {
      testWidgets(
          'the route of a copy that was withheld reaches the stored run after '
          'the grant (withheld copy ${withheldFirst ? 'first' : 'second'})',
          (tester) async {
        final store = await _makeStore();
        var granted = false;
        final bare = session('no-route', withheldFirst ? 20 : 0, 10000);
        Run withheld() => session('has-route', withheldFirst ? 0 : 20, 10090,
            track: granted ? route : const []);
        await pumpHealth(
          tester,
          store,
          workouts: () async => (
            runs: withheldFirst ? [withheld(), bare] : [bare, withheld()],
            withheldSessionIds: granted ? <String>{} : {'has-route'},
            failures: newImportFailureLog(),
          ),
          routes: () async => (
            tracks: {'has-route': route},
            withheldSessionIds: <String>{},
            readFailure: null,
          ),
        );
        await _tapUntil(
            tester, find.widgetWithText(FilledButton, 'Import from $label'),
            until: () =>
                tester.any(find.text(l10n.importHealthRoutesAllowButton)),
            describe: 'the route offer to appear');
        expect(store.summaryRuns, hasLength(1));

        granted = true;
        await _tapUntil(tester, find.text(l10n.importHealthRoutesAllowButton),
            until: () => tester.any(find.text(l10n.importHealthRoutesAdded(1))),
            describe: 'the route to be added');

        expect(store.summaryRuns, hasLength(1));
        final stored = await tester
            .runAsync(() => store.runById(store.summaryRuns.single.id));
        expect(stored!.track, hasLength(2));
      });
    }

    testWidgets(
        'a route left with a copy that was not stored is still found when the '
        'workouts are read again', (tester) async {
      // What an install that imported before the withheld copy was preferred
      // holds: the copy with no route, and the route under the other session.
      final store = await _makeStore();
      await tester.runAsync(() => store.save(session('no-route', 0, 10000)));
      await pumpHealth(
        tester,
        store,
        workouts: () async => (
          runs: [
            session('no-route', 0, 10000),
            session('has-route', 20, 10090),
          ],
          withheldSessionIds: {'has-route'},
          failures: newImportFailureLog(),
        ),
        routes: () async => (
          tracks: {'has-route': route},
          withheldSessionIds: <String>{},
          readFailure: null,
        ),
      );
      await _tapUntil(
          tester, find.widgetWithText(FilledButton, 'Import from $label'),
          until: () => tester.any(find.text(l10n.importHealthRoutesAllowButton)),
          describe: 'the route offer to appear');
      await _tapUntil(tester, find.text(l10n.importHealthRoutesAllowButton),
          until: () => tester.any(find.text(l10n.importHealthRoutesAdded(1))),
          describe: 'the route to be added');

      expect([for (final r in store.summaryRuns) r.id], ['no-route']);
      final stored = await tester.runAsync(() => store.runById('no-route'));
      expect(stored!.track, hasLength(2));
    });

    testWidgets(
        'importing again after a copy with no map was stored gives it the map',
        (tester) async {
      final store = await _makeStore();
      await tester.runAsync(() => store.save(session('no-route', 0, 10000)));
      await pumpHealth(
        tester,
        store,
        workouts: () async => (
          runs: [
            session('no-route', 0, 10000),
            session('has-route', 20, 10090, track: route),
          ],
          withheldSessionIds: <String>{},
          failures: newImportFailureLog(),
        ),
      );
      await _tapUntil(
          tester, find.widgetWithText(FilledButton, 'Import from $label'),
          until: () => tester.any(
              find.textContaining(l10n.importHealthRoutesAdded(1))),
          describe: 'the stored run to take the map');

      final stored = await tester.runAsync(() => store.runById('no-route'));
      expect(stored!.track, hasLength(2));
      expect([for (final r in store.summaryRuns) r.id], ['no-route']);
    });

    testWidgets('a read that throws a FormatException is not a bad file',
        (tester) async {
      final store = await _makeStore();
      await pumpHealth(tester, store,
          workouts: () async => throw const FormatException('bad record'));

      await _tapUntil(
          tester, find.widgetWithText(FilledButton, 'Import from $label'),
          until: () => tester.any(find.text(failed)),
          describe: 'the read failure to surface');

      expect(find.textContaining(l10n.importFileUnreadable), findsNothing);
    });

    for (final (owner, reader, left) in [
      ('ben', 'ben', 1),
      ('alice', 'ben', 2),
      ('alice', null, 1),
    ]) {
      testWidgets('a workout $owner has, corrected, read by '
          '${reader ?? 'nobody signed in'}, is left as it is', (tester) async {
        const external = 'healthconnect:w';
        final shared = stableRunIdFromExternalId(external);
        Run workout(String? user, {double metres = 5000, String? title}) =>
            Run(
              id: importedRunId(user, external),
              startedAt: DateTime.utc(2026, 6, 1, 6),
              duration: const Duration(minutes: 30),
              distanceMetres: metres,
              track: const [],
              source: RunSource.healthconnect,
              externalId: external,
              metadata: {'imported_from': 'health_connect', 'title': ?title},
            );
        String? user = owner;
        final store = await _makeStore();
        store.currentUserIdProvider = () => user;
        await tester.runAsync(() async {
          await store.save(workout(null, metres: 8000, title: 'Corrected'));
          await store.markManySynced(store.unsyncedRuns);
        });
        user = reader;
        await pumpHealth(tester, store,
            workouts: () async => (
                  runs: [workout(reader)],
                  withheldSessionIds: <String>{},
                  failures: newImportFailureLog(),
                ));
        final button = find.widgetWithText(FilledButton, 'Import from $label');
        await _tapUntil(tester, button,
            until: () => tester.widget<FilledButton>(button).enabled,
            describe: 'the import to finish');
        expect(store.knownIds, hasLength(left));
        user = owner;
        final kept = store.summaryRuns.single;
        expect(kept.id, shared);
        expect(kept.metadata!['title'], 'Corrected');
      });
    }

    testWidgets('a route backfill that throws a FormatException is not a bad '
        'file', (tester) async {
      final store = await _makeStore();
      await pumpHealth(
        tester,
        store,
        workouts: () async => (
          runs: <Run>[],
          withheldSessionIds: {'s1'},
          failures: newImportFailureLog(),
        ),
        routes: () async => throw const FormatException('bad route'),
      );
      await _tapUntil(
          tester, find.widgetWithText(FilledButton, 'Import from $label'),
          until: () => tester.any(find.text(l10n.importHealthRoutesAllowButton)),
          describe: 'the route offer to appear');

      await _tapUntil(tester, find.text(l10n.importHealthRoutesAllowButton),
          until: () => tester.any(find.text(failed)),
          describe: 'the backfill failure to surface');

      expect(find.textContaining(l10n.importFileUnreadable), findsNothing);
    });
  });
}
