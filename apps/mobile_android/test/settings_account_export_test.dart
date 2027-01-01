import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/backup.dart';
import '../lib/backup_server_client.dart';
import '../lib/full_backup_job.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/download_my_data_screen.dart';
import 'supabase_test_init.dart';

/// The queued Art 20 export on Download my data (decisions.md § 724, § 3083).
///
/// The case these pin is the ordinary one on a phone: the runner asks
/// for an export and the screen goes dark. Nothing about the job lives
/// on the device, so every one of these drives the same status endpoint
/// the app would read after being killed.
class _ExportApi extends ApiClient {
  /// What the next reads of the account's runs answer, in order; with none
  /// left a read answers an empty list.
  final List<Future<List<Map<String, dynamic>>> Function()> runRows = [];
  int runRowReads = 0;

  @override
  Future<List<Map<String, dynamic>>> fetchRunRowsRaw() {
    runRowReads++;
    return runRows.isEmpty ? Future.value([]) : runRows.removeAt(0)();
  }

  @override
  String? get userId => 'u1';
  @override
  String? get userEmail => 'runner@test.com';
  @override
  String? get currentAccessToken => 'tok-1';
  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => null;
  @override
  Future<UserProfileRow?> fetchMyProfile() async =>
      UserProfileRow(profilePrivate: false, shadowHidden: false, id: 'u1', displayName: 'Alex');
}

/// A scripted export service. Records every request so a test can say
/// what the screen asked for, not merely what it rendered.
class _FakeExportService {
  _FakeExportService({required this.latest, this.enqueue, this.enqueueError});

  /// Answers for `GET /v1/export/jobs/latest`, consumed in order; the
  /// last one repeats so a poll can settle.
  List<Map<String, dynamic>> latest;
  Map<String, dynamic>? enqueue;
  BackupServerError? enqueueError;

  final List<String> methods = <String>[];
  final List<Uri> urls = <Uri>[];
  final List<Map<String, dynamic>?> bodies = <Map<String, dynamic>?>[];
  int downloads = 0;
  int downloadFailures = 0;
  int _latestReads = 0;

  int get latestReads => _latestReads;

  BackupServerClient get client => BackupServerClient(
        baseUrl: 'https://hub.example',
        requestFetcher: (url, method, token, body) async {
          methods.add(method);
          urls.add(url);
          bodies.add(body);
          if (method == 'POST') {
            final err = enqueueError;
            if (err != null) throw err;
            return ExportHttpResponse(
              statusCode: 202,
              body: enqueue ?? <String, dynamic>{'status': 'queued'},
            );
          }
          final i = _latestReads;
          _latestReads++;
          final idx = i < latest.length ? i : latest.length - 1;
          return ExportHttpResponse(statusCode: 200, body: latest[idx]);
        },
        downloadFetcher: (url, file) async {
          downloads++;
          if (downloadFailures > 0) {
            downloadFailures--;
            throw const SocketException('offline');
          }
          file.writeAsBytesSync(<int>[0x50, 0x4B, 0x05, 0x06]);
          return 4;
        },
        sizeFetcher: (url) async => 2340000,
      );
}

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this._tmp);
  final Directory _tmp;
  @override
  Future<String?> getApplicationDocumentsPath() async => _tmp.path;
  @override
  Future<String?> getApplicationSupportPath() async => _tmp.path;
  @override
  Future<String?> getTemporaryPath() async => _tmp.path;
}

const MethodChannel _shareChannel =
    MethodChannel('dev.fluttercommunity.plus/share');

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

/// A tall surface so the whole ListView builds — the account section
/// sits well below a phone-sized fold and its children would otherwise
/// never be created.
void _tallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 8000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pump(
  WidgetTester tester,
  _FakeExportService service, {
  LocalRunStore? runStore,
  _ExportApi? api,
  Future<bool> Function(String name, File file)? saveFile,
  FullBackupJob? backupJob,
  Future<BackupOutcome> Function(void Function(BackupProgress))? createBackup,
}) async {
  _tallSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DownloadMyDataScreen(
        apiClient: api ?? _ExportApi(),
        preferences: Preferences(),
        runStore: runStore ?? LocalRunStore(),
        exportClient: service.client,
        saveFile: saveFile ?? (name, file) async => true,
        backupJob: backupJob,
        createBackup: createBackup,
      ),
    ),
  );
  // Not pumpAndSettle: showTopBanner leaves a dismissal timer pending.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  late Directory tmp;
  var shares = 0;

  setUp(() async {
    await _ensureSupabase();
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('settings_account_export_');
    PathProviderPlatform.instance = _FakePathProvider(tmp);
    shares = 0;
    // share_plus reads the channel's answer as a string.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_shareChannel, (call) async {
      shares++;
      return 'dev.fluttercommunity.plus/share/success';
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_shareChannel, null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  testWidgets('an export that finished while the app was closed is waiting on mount',
      (tester) async {
    // The resume path, which is the whole reason the rail is queued: the
    // runner asked, the phone went to the lock screen, the app was
    // killed. Nothing was persisted; the status endpoint is asked for
    // their LATEST export and the download is simply there.
    final service = _FakeExportService(latest: [
      <String, dynamic>{
        'job_id': 'exp-1',
        'status': 'ready',
        'format': 'backup',
        'url': 'https://signed.example/a',
        'expires_in': 600,
        'count': 12,
        'total': 12,
        'complete': true,
      },
    ]);
    await _pump(tester, service);

    expect(find.byKey(const Key('account-export-ready')), findsOneWidget);
    expect(find.byKey(const Key('account-export-download')), findsOneWidget);
    expect(service.methods, contains('GET'));
    expect(service.methods, isNot(contains('POST')));
  });

  testWidgets('a subject who never asked for an export is shown nothing about one',
      (tester) async {
    final service = _FakeExportService(
      latest: [<String, dynamic>{'status': 'none'}],
    );
    await _pump(tester, service);

    expect(find.byKey(const Key('account-export-ready')), findsNothing);
    expect(find.byKey(const Key('account-export-building')), findsNothing);
    expect(find.byKey(const Key('account-export-failed')), findsNothing);
    expect(find.byKey(const Key('download-my-data-button')), findsOneWidget);
  });

  testWidgets('asking enqueues and says the app can be closed', (tester) async {
    final service = _FakeExportService(
      latest: [
        <String, dynamic>{'status': 'none'},
        <String, dynamic>{'job_id': 'exp-2', 'status': 'running'},
      ],
      enqueue: <String, dynamic>{
        'job_id': 'exp-2',
        'status': 'queued',
        'format': 'backup',
        'reused': false,
      },
    );
    await _pump(tester, service);

    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(service.methods, contains('POST'));
    expect(service.urls.map((u) => u.path), contains('/v1/export/jobs'));
    expect(find.byKey(const Key('account-export-building')), findsOneWidget);
    // Nothing was downloaded: the archive does not exist yet, and the
    // connection that used to build it is gone.
    expect(service.downloads, 0);
  });

  testWidgets('a refused export is surfaced, never demoted to the on-device archive',
      (tester) async {
    // The rail this replaced swallowed every non-200 and quietly built
    // the narrower local archive instead, so a refused data-rights
    // request reached the subject as a smaller file nobody told them
    // was smaller.
    final service = _FakeExportService(
      latest: [<String, dynamic>{'status': 'none'}],
      enqueueError: const BackupServerError('rate limited',
          statusCode: 429, retryAfterSeconds: 900),
    );
    await _pump(tester, service);

    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('15 minutes'), findsOneWidget);
    expect(find.byKey(const Key('account-export-building')), findsNothing);
    expect(find.byKey(const Key('backup-on-device')), findsNothing);
    expect(service.downloads, 0);
  });

  testWidgets('a refused request stays on the screen with Try again',
      (tester) async {
    final service = _FakeExportService(
      latest: [<String, dynamic>{'status': 'none'}],
      enqueueError: const BackupServerError('rate limited',
          statusCode: 429, retryAfterSeconds: 900),
    );
    await _pump(tester, service);

    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Past a banner's life: the reason is the screen's, not a banner's.
    await tester.pump(const Duration(seconds: 10));
    expect(
      find.descendant(
        of: find.byKey(const Key('account-export-refused')),
        matching: find.textContaining('15 minutes'),
      ),
      findsOneWidget,
    );

    service.enqueueError = null;
    await tester.tap(find.byKey(const Key('account-export-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(service.bodies.last, {'format': 'backup', 'fresh': true});
    expect(find.byKey(const Key('account-export-refused')), findsNothing);
    expect(find.byKey(const Key('account-export-building')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a refusal beside a ready download keeps the download',
      (tester) async {
    final service = _FakeExportService(
      latest: [
        <String, dynamic>{
          'job_id': 'exp-9',
          'status': 'ready',
          'format': 'backup',
          'url': 'https://signed.example/a',
        },
      ],
      enqueueError: const BackupServerError('rate limited',
          statusCode: 429, retryAfterSeconds: 900),
    );
    await _pump(tester, service);

    await tester.tap(find.byKey(const Key('account-export-fresh')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Past a banner's life: the reason is a line under the download.
    await tester.pump(const Duration(seconds: 10));
    expect(
      find.descendant(
        of: find.byKey(const Key('account-export-refused-line')),
        matching: find.textContaining('15 minutes'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('account-export-refused')), findsNothing);
    expect(find.byKey(const Key('account-export-retry')), findsNothing);
    expect(find.byKey(const Key('account-export-download')), findsOneWidget);

    service.enqueueError = null;
    service.enqueue = <String, dynamic>{'status': 'queued'};
    await tester.tap(find.byKey(const Key('account-export-fresh')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('account-export-refused-line')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a list that could not be read stays on the screen with Try again',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{'status': 'none'},
    ]);
    final retry = Completer<List<Map<String, dynamic>>>();
    final api = _ExportApi()
      ..runRows.addAll([
        () => Future.error(StateError('offline')),
        () => retry.future,
      ]);
    await _pump(tester, service, api: api);
    await tester.tap(find.byKey(const Key('download-list')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.pump(const Duration(seconds: 10));
    expect(
      find.descendant(
        of: find.byKey(const Key('account-export-refused')),
        matching: find.text(AppLocalizationsEn().settingsAccountCsvReadFailed),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('list-export-failed')), findsNothing);

    await tester.tap(find.byKey(const Key('account-export-retry')));
    await tester.pump();
    expect(find.byKey(const Key('account-export-refused')), findsNothing);
    await tester.tap(find.byKey(const Key('download-my-data-button')),
        warnIfMissed: false);
    await tester.pump();
    expect(api.runRowReads, 2, reason: 'Try again repeats the list, once');
    expect(service.methods, isNot(contains('POST')));

    retry.completeError(StateError('offline'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('account-export-refused')), findsOneWidget);

    await tester.tap(find.byKey(const Key('download-everything')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('account-export-refused')), findsNothing);
    expect(service.methods, contains('POST'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a failed list beside a ready download is a line under it',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{
        'job_id': 'exp-9',
        'status': 'ready',
        'format': 'backup',
        'url': 'https://signed.example/a',
      },
    ]);
    final api = _ExportApi()
      ..runRows.add(() => Future.error(StateError('offline')));
    await _pump(tester, service, api: api);
    await tester.tap(find.byKey(const Key('download-list')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.pump(const Duration(seconds: 10));
    expect(
      find.descendant(
        of: find.byKey(const Key('list-export-failed')),
        matching: find.text(AppLocalizationsEn().settingsAccountCsvReadFailed),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('account-export-retry')), findsNothing);
    expect(find.byKey(const Key('account-export-download')), findsOneWidget);

    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    expect(find.byKey(const Key('list-export-failed')), findsNothing);
    expect(api.runRowReads, 2);
  });

  const ready = <String, dynamic>{
    'job_id': 'exp-9',
    'status': 'ready',
    'format': 'backup',
    'url': 'https://signed.example/a',
  };

  testWidgets('a save to the phone that fails stays under the download with '
      'Try again', (tester) async {
    final service = _FakeExportService(latest: [ready])..downloadFailures = 1;
    var saves = 0;
    await _pump(tester, service, saveFile: (name, file) async {
      saves++;
      if (saves == 1) throw const FileSystemException('no space');
      return true;
    });
    await tester.tap(find.byKey(const Key('account-export-download')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 10));
    final failed = find.byKey(const Key('account-export-save-failed'));
    expect(failed, findsOneWidget, reason: 'the download itself failed');
    expect(saves, 0);
    expect(find.byKey(const Key('account-export-download')), findsOneWidget);

    await tester.tap(find.byKey(const Key('account-export-save-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 10));
    expect(saves, 1, reason: 'Try again repeats the save, which fails');
    expect(failed, findsOneWidget);

    await tester.tap(find.byKey(const Key('account-export-save-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(saves, 2);
    expect(failed, findsNothing);
    expect(find.byKey(const Key('account-export-save-retry')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a share of a ready download that fails stays on the page, and '
      'Try again shares again', (tester) async {
    final service = _FakeExportService(latest: [ready]);
    var shares = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_shareChannel, (call) async {
      shares++;
      if (shares == 1) throw PlatformException(code: 'share-failed');
      return 'ok';
    });
    var saves = 0;
    await _pump(tester, service, saveFile: (name, file) async {
      saves++;
      return true;
    });
    await tester.tap(find.byKey(const Key('account-export-share')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 10));
    expect(find.byKey(const Key('account-export-save-failed')), findsOneWidget);

    await tester.tap(find.byKey(const Key('account-export-save-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(shares, 2);
    expect(saves, 0, reason: 'a failed share is retried as a share');
    expect(find.byKey(const Key('account-export-save-failed')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a full backup that fails, and one that cannot be shared, each '
      'stay under Other formats with Try again', (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{'status': 'none'},
    ]);
    var shares = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_shareChannel, (call) async {
      shares++;
      if (shares < 3) throw PlatformException(code: 'share-failed');
      return 'ok';
    });
    var builds = 0;
    await _pump(
      tester,
      service,
      backupJob: FullBackupJob(),
      createBackup: (onProgress) async {
        builds++;
        if (builds == 1) throw const SocketException('offline');
        final file = File('${tmp.path}/full.zip')..writeAsBytesSync([1]);
        return BackupOutcome(file);
      },
    );
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(find.byKey(const Key('other-formats')));
    await settle();
    await tester.tap(find.byKey(const Key('account-full-backup')));
    await settle();
    await tester.pump(const Duration(seconds: 10));
    expect(find.byKey(const Key('backup-failed')), findsOneWidget);

    await tester.tap(find.byKey(const Key('backup-retry')));
    await settle();
    await tester.pump(const Duration(seconds: 10));
    expect(builds, 2);
    expect(shares, 1);
    expect(find.byKey(const Key('backup-failed')), findsNothing);
    expect(find.byKey(const Key('backup-share-failed')), findsOneWidget);
    expect(
      find.text(AppLocalizationsEn().settingsAccountBackupShareFailed),
      findsOneWidget,
    );
    expect(find.textContaining('Backup failed'), findsNothing);

    await tester.tap(find.byKey(const Key('backup-share-retry')));
    await settle();
    expect(shares, 2);
    expect(builds, 2, reason: 'the file is there; only the share is repeated');
    expect(find.byKey(const Key('backup-share-failed')), findsOneWidget);

    File('${tmp.path}/full.zip').deleteSync();
    await tester.tap(find.byKey(const Key('backup-share-retry')));
    await settle();
    expect(builds, 3, reason: 'the phone cleared the file, so it is made again');
    expect(shares, 3);
    expect(find.byKey(const Key('backup-share-failed')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  for (final status in ['failed', 'stalled']) {
    testWidgets('a failed list beside a $status download is the failure shown, '
        'and Try again repeats the list', (tester) async {
      final service = _FakeExportService(latest: [
        <String, dynamic>{'job_id': 'exp-9', 'status': status},
      ]);
      final api = _ExportApi()
        ..runRows.add(() => Future.error(StateError('offline')));
      await _pump(tester, service, api: api);
      await tester.tap(find.byKey(const Key('download-list')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('download-my-data-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 10));
      expect(
        find.text(AppLocalizationsEn().settingsAccountCsvReadFailed),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('account-export-retry')));
      await tester.pump();
      expect(api.runRowReads, 2);
      expect(service.methods, isNot(contains('POST')));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('a ready job that arrived with no URL is a failure, not a dead button',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{'job_id': 'exp-3', 'status': 'ready'},
    ]);
    await _pump(tester, service);

    expect(find.byKey(const Key('account-export-download')), findsNothing);
    expect(find.byKey(const Key('account-export-failed')), findsOneWidget);
  });

  testWidgets('a stalled job says so rather than claiming to still be building',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{'job_id': 'exp-4', 'status': 'stalled'},
    ]);
    await _pump(tester, service);

    expect(find.byKey(const Key('account-export-stalled')), findsOneWidget);
    expect(find.byKey(const Key('account-export-building')), findsNothing);

    await tester.tap(find.byKey(const Key('account-export-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.bodies.last, {'format': 'backup', 'fresh': true});
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a truncated export discloses both counts under the tile',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{
        'job_id': 'exp-5',
        'status': 'ready',
        'url': 'https://signed.example/a',
        'count': 5000,
        'total': 7412,
        'complete': false,
      },
    ]);
    await _pump(tester, service);

    expect(find.byKey(const Key('account-export-shortfall')), findsOneWidget);
    expect(find.textContaining('5000'), findsWidgets);
    expect(find.textContaining('7412'), findsWidgets);
  });

  testWidgets('downloading re-reads the status endpoint so the URL is freshly signed',
      (tester) async {
    // The card can sit on screen far longer than the ten minutes a
    // signed URL lives. Reusing the URL it was drawn with would hand
    // the runner a dead link exactly when they finally tapped it.
    final ready = <String, dynamic>{
      'job_id': 'exp-6',
      'status': 'ready',
      'format': 'backup',
      'url': 'https://signed.example/fresh',
      'expires_in': 600,
      'count': 3,
      'total': 3,
      'complete': true,
    };
    final service = _FakeExportService(latest: [ready]);
    await _pump(tester, service);
    final readsAfterMount = service.latestReads;

    await tester.tap(find.byKey(const Key('account-export-download')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(service.latestReads, greaterThan(readsAfterMount));
    expect(service.downloads, 1);
    expect(service.urls.last.path, '/v1/export/jobs/latest');
  });

  testWidgets('an unreachable status endpoint on mount claims nothing',
      (tester) async {
    // A subject who never asked for an export must not be shown an
    // error about one, so a resume read that fails is silent.
    final client = BackupServerClient(
      baseUrl: 'https://hub.example',
      requestFetcher: (_, __, ___, ____) async =>
          throw const SocketException('offline'),
    );
    _tallSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DownloadMyDataScreen(
          apiClient: _ExportApi(),
          preferences: Preferences(),
          runStore: LocalRunStore(),
          exportClient: client,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('account-export-failed')), findsNothing);
    expect(find.byKey(const Key('account-export-status-unreadable')),
        findsNothing);
    expect(find.byKey(const Key('download-my-data-button')), findsOneWidget);
  });

  testWidgets('a build with no export service says so, standing, and disables the tile',
      (tester) async {
    // Discovering there is no complete archive by pressing a tile is
    // not disclosure: the runner would otherwise take the on-device
    // backup below in the belief that it is the same thing.
    _tallSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DownloadMyDataScreen(
          apiClient: _ExportApi(),
          preferences: Preferences(),
          runStore: LocalRunStore(),
          exportClient: const BackupServerClient(baseUrl: ''),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('account-export-unavailable')), findsOneWidget);
    final button = tester
        .widget<FilledButton>(find.byKey(const Key('download-my-data-button')));
    expect(button.onPressed, isNull);
  });

  testWidgets('the on-device disclosure names what that archive does not carry',
      (tester) async {
    // The local writer is not the Art 20 export: runs, routes, profile,
    // prefs, gym and food, but not the account-record set. A runner
    // handed one has to be able to tell which archive they got.
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(l10n.settingsAccountBackupOnDeviceNotice, contains('this device'));
    expect(l10n.settingsAccountBackupOnDeviceNotice.toLowerCase(),
        contains('account records'));
    expect(l10n.settingsAccountBackupOnDeviceNotice, contains('Everything'));
  });

  testWidgets('a queued job says the build survives the app', (tester) async {
    // The killed-app case is the ordinary case, so the standing claim
    // the screen can keep — the archive keeps building without you — is
    // the one it makes. The status is read on mount with nothing stored
    // on the device.
    final service = _FakeExportService(latest: [
      <String, dynamic>{'job_id': 'exp-q', 'status': 'queued'},
    ]);
    await _pump(tester, service);

    expect(find.byKey(const Key('account-export-building')), findsOneWidget);
    expect(find.byKey(const Key('account-export-download')), findsNothing);
    expect(service.latestReads, greaterThanOrEqualTo(1),
        reason: 'the screen reads the status endpoint on mount rather than '
            'resuming from anything it wrote to disk');
  });

  testWidgets('a running job keeps polling until it is ready', (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{'job_id': 'exp-r', 'status': 'running'},
      <String, dynamic>{'job_id': 'exp-r', 'status': 'running'},
      <String, dynamic>{
        'job_id': 'exp-r',
        'status': 'ready',
        'url': 'https://signed.example/r',
      },
    ]);
    await _pump(tester, service);
    expect(find.byKey(const Key('account-export-building')), findsOneWidget);

    // The backoff starts at kExportPollMinMs and doubles every two
    // attempts; well past the cap drains the whole ladder.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 20));
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byKey(const Key('account-export-download')), findsOneWidget,
        reason: 'a job that finished while the screen was open has to become '
            'downloadable without the runner leaving and returning');
    expect(find.byKey(const Key('account-export-building')), findsNothing);
    expect(service.latestReads, greaterThan(1),
        reason: 'a terminal status is what stops the poll — one read and a '
            'permanent "building" is the shape this rail replaced');
  });

  testWidgets('the poll stops once the job turns terminal', (tester) async {
    // Two guards have to hold for this: the mount read only arms a poll
    // for an ACTIVE job, and the poll only re-arms while the job is still
    // active. A client that keeps asking about a finished job asks until
    // the tab closes or the battery dies.
    final service = _FakeExportService(latest: [
      <String, dynamic>{'job_id': 'exp-t', 'status': 'running'},
      <String, dynamic>{
        'job_id': 'exp-t',
        'status': 'ready',
        'url': 'https://signed.example/t',
      },
    ]);
    await _pump(tester, service);

    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const Key('account-export-download')), findsOneWidget);
    final afterReady = service.latestReads;
    expect(afterReady, greaterThan(1),
        reason: 'negative control: the poll did run while the job was active');

    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 30));
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(service.latestReads, afterReady,
        reason: 'the ready job is terminal — nothing may keep asking');
  });

  testWidgets('a terminal job found on mount arms no poll at all',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{'job_id': 'exp-f', 'status': 'failed',
          'error_code': 'storage_unavailable'},
    ]);
    await _pump(tester, service);
    final afterMount = service.latestReads;

    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 20));
    }

    expect(service.latestReads, afterMount,
        reason: 'a failed job is finished; re-reading it changes nothing');
  });

  testWidgets('a failed job says so in words, and a too-large one says why',
      (tester) async {
    final l10n = AppLocalizationsEn();
    for (final (code, text) in [
      ('runs_fetch_failed', l10n.dataDownloadFailed),
      ('too_large', l10n.settingsAccountExportTooLargeNotice),
    ]) {
      final service = _FakeExportService(latest: [
        <String, dynamic>{'job_id': code, 'status': 'failed', 'error_code': code},
      ]);
      await _pump(tester, service);
      expect(find.text(text), findsOneWidget);
      expect(find.textContaining(code), findsNothing);
      expect(find.byKey(const Key('account-export-download')), findsNothing);
      expect(find.byKey(const Key('account-export-retry')), findsOneWidget,
          reason: 'a failure offers Try again');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('while one is ready, the row hands it over and spends nothing',
      (tester) async {
    final ready = <String, dynamic>{
      'job_id': 'exp-7',
      'status': 'ready',
      'format': 'backup',
      'requested_at': '2026-06-03T12:00:00+00:00',
      'url': 'https://signed.example/a',
      'count': 3,
      'total': 3,
      'complete': true,
    };
    final service = _FakeExportService(latest: [ready]);
    await _pump(tester, service);
    expect(find.textContaining('Jun 3, 2026'), findsOneWidget);

    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.downloads, 1);
    expect(service.methods, isNot(contains('POST')),
        reason: 'tapping the same row again must not spend an export');
  });

  testWidgets('asking for another while one is ready says so to the server',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{
        'job_id': 'exp-7',
        'status': 'ready',
        'format': 'backup',
        'url': 'https://signed.example/a',
      },
    ]);
    await _pump(tester, service);
    await tester.tap(find.byKey(const Key('account-export-fresh')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.methods, contains('POST'));
    expect(service.bodies.last, {'format': 'backup', 'fresh': true});
  });

  testWidgets('an export with every run but a missing file does not count runs',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{
        'job_id': 'exp-8',
        'status': 'ready',
        'url': 'https://signed.example/a',
        'count': 8,
        'total': 8,
        'complete': false,
      },
    ]);
    await _pump(tester, service);
    expect(
        find.text(AppLocalizationsEn().settingsAccountExportMissingFilesNotice),
        findsOneWidget);
  });

  testWidgets('an expired job is not offered as a download', (tester) async {
    // The archive is deleted after 7 days. Rendering a download button
    // over a deleted object is the dead-button failure in another guise.
    final service = _FakeExportService(latest: [
      <String, dynamic>{'job_id': 'exp-7', 'status': 'expired'},
    ]);
    await _pump(tester, service);

    expect(find.byKey(const Key('account-export-expired')), findsOneWidget);
    expect(find.byKey(const Key('account-export-download')), findsNothing);
    expect(find.byKey(const Key('account-export-building')), findsNothing);
    expect(find.byKey(const Key('account-export-retry')), findsNothing);

    await tester.tap(find.byKey(const Key('account-export-fresh')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.bodies.last, {'format': 'backup', 'fresh': true});
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('undrained runs are disclosed rather than switching archives',
      (tester) async {
    // § 724: the server cannot see a run that has not synced, so the
    // tile says how many are missing. The rail this replaced quietly
    // built the local archive instead and told the subject nothing.
    final dir = Directory.systemTemp.createTempSync('export_unsynced_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final runStore = LocalRunStore();
    // Real disk I/O: its futures only resolve on the real event loop, so
    // the seeding has to happen inside runAsync or the test hangs.
    await tester.runAsync(() async {
      await runStore.init(overrideDirectory: dir);
      await runStore.save(Run(
        id: 'run-unsynced-1',
        startedAt: DateTime.utc(2026, 5, 1, 7),
        duration: const Duration(minutes: 30),
        distanceMetres: 5000,
        source: RunSource.app,
      ));
    });
    expect(runStore.unsyncedRuns, hasLength(1),
        reason: 'the fixture is the point — with nothing unsynced the '
            'assertion below would pass against a screen that never checks');

    final service = _FakeExportService(
        latest: [<String, dynamic>{'status': 'none'}]);
    await _pump(tester, service, runStore: runStore);

    expect(find.byKey(const Key('account-export-unsynced')), findsOneWidget);
    expect(find.textContaining("1 run hasn't synced"), findsOneWidget);
    // Still an account export, not a switch to the on-device archive.
    expect(find.byKey(const Key('download-my-data-button')), findsOneWidget);
  });

  testWidgets('counts imported runs still queued to upload as not synced',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('export_queued_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final runStore = LocalRunStore();
    await tester.runAsync(() async {
      await runStore.init(overrideDirectory: dir);
      await runStore.saveImportedRuns([
        Run(
          id: 'run-queued-1',
          startedAt: DateTime.utc(2026, 5, 1, 7),
          duration: const Duration(minutes: 30),
          distanceMetres: 5000,
          source: RunSource.strava,
        ),
      ]);
    });
    expect(runStore.unsyncedRuns, isEmpty);
    expect(runStore.queuedImportCount, 1);

    final service = _FakeExportService(
        latest: [<String, dynamic>{'status': 'none'}]);
    await _pump(tester, service, runStore: runStore);

    expect(find.textContaining("1 run hasn't synced"), findsOneWidget);
  });

  testWidgets('a fully synced account is told nothing about undrained runs',
      (tester) async {
    final service = _FakeExportService(
        latest: [<String, dynamic>{'status': 'none'}]);
    await _pump(tester, service);

    expect(find.byKey(const Key('account-export-unsynced')), findsNothing,
        reason: 'a standing notice that is always there stops being read');
  });

  testWidgets('a refusal with no retry window still surfaces', (tester) async {
    // Only a 429 carries a window the subject can act on; every other
    // refusal has to reach them as a failure rather than as silence — in the
    // catalogue's words, not the service's.
    final service = _FakeExportService(
      latest: [<String, dynamic>{'status': 'none'}],
      enqueueError: const BackupServerError('export request failed (status 500)',
          statusCode: 500),
    );
    await _pump(tester, service);

    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(
        find.text(l10n.settingsAccountExportRequestFailed(l10n.authErrorGeneric)),
        findsOneWidget);
    expect(find.textContaining('status 500'), findsNothing);
    expect(find.byKey(const Key('account-export-building')), findsNothing);
    expect(service.downloads, 0);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a ready Everything says its size, when it goes and what is inside, and shares',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{
        'job_id': 'exp-9',
        'status': 'ready',
        'format': 'backup',
        'url': 'https://signed.example/b',
        'count': 3,
        'total': 3,
        'complete': true,
        'finished_at': '2026-06-03T12:00:00Z',
      },
    ]);
    await _pump(tester, service);
    await tester.pump(const Duration(milliseconds: 50));
    final ready = tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('account-export-ready')),
        matching: find.byType(Text)));
    expect(ready.data, contains('2.3'));
    expect(ready.data, contains('Jun 10, 2026'),
        reason: 'kept seven days from when it was built');
    expect(find.byKey(const Key('account-export-inside')), findsOneWidget);

    await tester.tap(find.byKey(const Key('strava-steps')));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.textContaining('15 files'), findsOneWidget);

    await tester.tap(find.byKey(const Key('account-export-share')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.downloads, 1);
    expect(shares, 1);
    expect(find.byKey(const Key('account-export-save-failed')), findsNothing);
  });

  testWidgets('a list of runs is made on the phone and spends no export',
      (tester) async {
    final service = _FakeExportService(latest: [
      <String, dynamic>{'status': 'none'},
    ]);
    await _pump(tester, service);
    await tester.tap(find.byKey(const Key('download-list')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('download-my-data-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(service.methods, isNot(contains('POST')));
  });
}
