import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show UserProfileRow;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/backup.dart';
import '../lib/full_backup_job.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/download_my_data_screen.dart';
import 'supabase_test_init.dart';

class _Api extends ApiClient {
  @override
  String? get userId => 'u1';
  @override
  String? get userEmail => 'runner@test.com';
  @override
  String? get currentAccessToken => null;
  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => null;
  @override
  Future<UserProfileRow?> fetchMyProfile() async => null;
}

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.dir);
  final Directory dir;
  @override
  Future<String?> getTemporaryPath() async => dir.path;
}

const _share = MethodChannel('dev.fluttercommunity.plus/share');

void main() {
  late Directory dir;
  final l10n = AppLocalizationsEn();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('full_backup_'));
  tearDown(() => dir.deleteSync(recursive: true));

  BackupOutcome outcome() =>
      BackupOutcome(File('${dir.path}/b.zip')..writeAsStringSync('zip'));

  group('the job', () {
    test('keeps the finished file until the account changes', () async {
      final job = FullBackupJob();
      final out = await job.start((_) async => outcome());
      expect(job.ready, same(out));
      expect(job.running, isFalse);
      job.clear();
      expect(job.ready, isNull);
      expect(out!.file.existsSync(), isFalse);
    });

    test('a backup still running for a departed account is thrown away',
        () async {
      final job = FullBackupJob();
      final gate = Completer<BackupOutcome>();
      final started = job.start((_) => gate.future);
      job.clear();
      final late = outcome();
      gate.complete(late);
      expect(await started, isNull);
      expect(job.ready, isNull);
      expect(late.file.existsSync(), isFalse);
    });

    test('a failure is kept to show, and the next start clears it', () async {
      final job = FullBackupJob();
      expect(await job.start((_) async => throw const SocketException('x')),
          isNull);
      expect(job.error, isA<SocketException>());
      await job.start((_) async => outcome());
      expect(job.error, isNull);
    });

    test('one at a time', () async {
      final job = FullBackupJob();
      final gate = Completer<BackupOutcome>();
      final first = job.start((_) => gate.future);
      expect(await job.start((_) async => fail('started twice')), isNull);
      gate.complete(outcome());
      await first;
    });
  });

  testWidgets('a backup survives leaving the screen and is offered on return',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 8000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    PathProviderPlatform.instance = _Paths(dir);
    var shares = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_share,
        (call) async {
      shares++;
      return 'ok';
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(_share, null));

    final job = FullBackupJob();
    final gate = Completer<BackupOutcome>();
    late void Function(BackupProgress) report;
    final nav = GlobalKey<NavigatorState>();
    Route<void> account() => MaterialPageRoute<void>(
          builder: (_) => DownloadMyDataScreen(
            apiClient: _Api(),
            preferences: Preferences(),
            runStore: LocalRunStore(),
            backupJob: job,
            createBackup: (onProgress) {
              report = onProgress;
              return gate.future;
            },
          ),
        );
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const SizedBox(),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    unawaited(nav.currentState!.push(account()));
    await settle();
    await tester.tap(find.byKey(const Key('other-formats')));
    await settle();
    await tester.tap(find.text(l10n.settingsAccountFullBackup));
    await settle();
    report(const BackupProgress.tracks(120, 500));
    await tester.pump();
    expect(find.text(l10n.settingsAccountBackupProgress(120, 500)),
        findsOneWidget);

    nav.currentState!.pop();
    await settle();
    gate.complete(outcome());
    await settle();
    expect(shares, 0, reason: 'nobody is there to see a share sheet');
    expect(job.ready, isNotNull);

    unawaited(nav.currentState!.push(account()));
    await settle();
    await tester.tap(find.text(l10n.settingsAccountBackupSave));
    await settle();
    expect(shares, 1);
  });
}
