import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ui_kit/ui_kit.dart'
    show ListRow, PageHeader, PushedPage, SettingsList, SettingsSection;

import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../backup.dart';
import '../backup_server_client.dart';
import '../download_my_data.dart';
import '../download_screen.dart';
import '../export_file_name.dart';
import '../export_job.dart';
import '../full_backup_job.dart';
import '../health_consent_gate.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_food_store.dart';
import '../local_gym_store.dart';
import '../local_run_store.dart';
import '../loggable_message.dart';
import '../preferences.dart';
import '../runs_csv.dart';
import '../runs_csv_export.dart';
import '../share_sheet.dart';
import '../widgets/top_banner.dart';

/// Download my data (issue #1638, owner decisions 2026-12-17, decisions
/// § 3083): two choices and one button. Everything is the server's account
/// archive, built off a job the runner may leave; a list of runs is a
/// spreadsheet file made here at once. The full backup made on this device
/// stays under Other formats. Twin of web `/settings/account/data`.
class DownloadMyDataScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final Preferences preferences;
  final LocalRunStore? runStore;
  final LocalGymStore? gymStore;
  final LocalFoodStore? foodStore;

  /// Transport for the queued Art 20 export rail. Production resolves
  /// it from `LIVE_HUB_URL`; tests inject a fake so the whole
  /// enqueue → poll → resume path can be driven without sockets.
  final BackupServerClient? exportClient;

  /// Test seam: the backup in progress, and the build behind it. Production
  /// leaves both null and uses the app-wide job and [BackupService].
  final FullBackupJob? backupJob;
  final Future<BackupOutcome> Function(void Function(BackupProgress))?
      createBackup;

  /// Test seam for Save to my phone. Production uses the system save dialog.
  final Future<bool> Function(String name, File file)? saveFile;

  const DownloadMyDataScreen({
    super.key,
    required this.apiClient,
    required this.preferences,
    this.runStore,
    this.gymStore,
    this.foodStore,
    this.exportClient,
    this.backupJob,
    this.createBackup,
    this.saveFile,
  });

  @override
  State<DownloadMyDataScreen> createState() => _DownloadMyDataScreenState();
}

enum _Choice { everything, list }

class _DownloadMyDataScreenState extends State<DownloadMyDataScreen>
    with AuthChangeAware<DownloadMyDataScreen> {
  _Choice _choice = _Choice.everything;

  // In-flight guard for the multi-second local actions (full backup, CSV), so
  // a double-tap can't fire two builds or two share sheets.
  bool _busy = false;

  /// The subject's most recent queued Art 20 export, or null when they
  /// have never asked for one. Nothing about it is persisted on the
  /// device: the status endpoint answers for their LATEST export, so an
  /// app killed between asking and finishing finds its way back with no
  /// local state at all (decisions.md § 724).
  ExportJob? _exportJob;
  ExportShortfall? _exportShortfall;
  bool _exportStatusUnreadable = false;
  bool _exportBusy = false;
  int _exportPollFailures = 0;
  Timer? _exportPollTimer;
  BackupServerClient? _resolvedExportClient;
  bool _exportClientResolved = false;
  int? _size;
  String? _sizeFor;

  /// The last request the service refused before a job existed, in the
  /// runner's words. It stays on the screen with Try again until the next
  /// request.
  ({String format, String reason})? _refused;

  /// Why the last "A list of my runs" was not made. It stays on the screen,
  /// with Try again repeating the list, until the next request.
  String? _listFailed;

  /// Why the last Save to my phone or Share of a ready download failed, and
  /// which of the two it was. It stays under the download, with Try again
  /// repeating it, until the next request.
  ({bool share, String reason})? _handOverFailed;

  /// Why the finished full backup could not be handed to the share sheet. It
  /// stays under the backup, with Try again, until the next try.
  String? _backupShareFailed;

  FullBackupJob get _backupJob => widget.backupJob ?? FullBackupJob.instance;

  @override
  void initState() {
    super.initState();
    _backupJob.addListener(_onChange);
    unawaited(_resumeExportJob());
  }

  @override
  void dispose() {
    _backupJob.removeListener(_onChange);
    _exportPollTimer?.cancel();
    _exportPollTimer = null;
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  ApiClient? get authApi => widget.apiClient;

  /// One subject's data-rights request; leaving it up across a sign-out
  /// would show the next account someone else's export and offer its
  /// download.
  @override
  void onAuthUserChanged(String? userId) {
    _exportPollTimer?.cancel();
    _exportPollTimer = null;
    setState(() {
      _exportJob = null;
      _exportShortfall = null;
      _exportStatusUnreadable = false;
      _exportPollFailures = 0;
      _size = null;
      _sizeFor = null;
      _refused = null;
      _listFailed = null;
      _handOverFailed = null;
      _backupShareFailed = null;
    });
    _backupJob.clear();
    unawaited(_resumeExportJob());
  }

  /// The one button: Everything asks the server for the archive, or hands
  /// over the one that is ready; a list of runs is written here.
  Future<void> _download() async {
    if (_choice == _Choice.list) return _exportRunsCsv();
    if (_exportJob?.status == ExportJobStatus.ready) {
      return _handOver(share: false);
    }
    return _requestAccountExport();
  }

  /// Transport for the queued export rail, or null when this build has
  /// no service configured. An unconfigured build says so on the
  /// surface rather than quietly handing over the on-device archive as
  /// though it were the Art 20 export.
  ///
  /// Resolved once and kept: `build` consults it to decide what the
  /// export section may say, and neither the injected client nor the
  /// env it falls back to can change under a mounted screen.
  BackupServerClient? _resolveExportClient() {
    if (_exportClientResolved) return _resolvedExportClient;
    _exportClientResolved = true;
    final injected = widget.exportClient;
    if (injected != null) {
      _resolvedExportClient = injected.isConfigured ? injected : null;
      return _resolvedExportClient;
    }
    String base;
    try {
      base = dotenv.env['LIVE_HUB_URL']?.trim() ?? '';
    } catch (e) {
      debugPrint('DownloadMyDataScreen export client unavailable: $e');
      return null;
    }
    if (base.isNotEmpty) {
      _resolvedExportClient = BackupServerClient(baseUrl: base);
    }
    return _resolvedExportClient;
  }

  String? get _exportToken {
    final token = widget.apiClient?.currentAccessToken;
    return (token == null || token.isEmpty) ? null : token;
  }

  /// Pick up an export that was already building — or has since
  /// finished — when this screen mounts.
  ///
  /// A phone that queues an export and then goes to the lock screen is
  /// the normal case, not the edge case, so this is the whole resume
  /// mechanism: the status endpoint answers for the subject's LATEST
  /// export, and the one-in-flight index makes that unambiguous, so
  /// nothing has to survive on the device. A read that fails is silent
  /// — a subject who never asked for an export must not be shown an
  /// error about one.
  Future<void> _resumeExportJob() async {
    final client = _resolveExportClient();
    final token = _exportToken;
    if (client == null || token == null) return;
    try {
      final job = await client.fetchLatestExportJob(accessToken: token);
      if (!mounted || job.status == ExportJobStatus.none) return;
      setState(() {
        _exportJob = job;
        _exportShortfall = exportJobShortfall(job);
      });
      if (job.status == ExportJobStatus.ready) unawaited(_readSize(job));
      if (isExportJobActive(job.status)) _scheduleExportPoll(0);
    } catch (e) {
      debugPrint('DownloadMyDataScreen export resume failed: $e');
    }
  }

  /// Ask the server to build the Art 20 archive. Returns as soon as the
  /// job is queued — the build no longer rides this phone's connection,
  /// so the app may be backgrounded or killed from here on.
  Future<void> _requestAccountExport({
    bool fresh = false,
    String format = 'backup',
  }) async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    if (api == null || api.userId == null) {
      showTopBanner(context, l10n.settingsAccountBackupSignInFirst);
      return;
    }
    final client = _resolveExportClient();
    final token = _exportToken;
    if (client == null || token == null) {
      showTopBanner(context, l10n.settingsAccountExportUnavailable);
      return;
    }
    if (_exportBusy) return;
    setState(() {
      _exportBusy = true;
      _refused = null;
      _listFailed = null;
      _handOverFailed = null;
    });
    try {
      final job = await client.enqueueExport(
        accessToken: token,
        format: format,
        fresh: fresh,
      );
      if (!mounted) return;
      setState(() {
        _exportJob = job;
        _exportShortfall = exportJobShortfall(job);
        _exportStatusUnreadable = false;
        _exportPollFailures = 0;
      });
      if (job.status == ExportJobStatus.ready) unawaited(_readSize(job));
      // The server answers with the last one when it is recent and the same.
      showTopBanner(
        context,
        job.status == ExportJobStatus.ready
            ? l10n.settingsAccountExportReadyBanner(job.count ?? 0)
            : l10n.settingsAccountExportQueued,
      );
      _scheduleExportPoll(0);
    } on BackupServerError catch (e) {
      debugPrint('[DownloadMyDataScreen] export request failed: $e');
      // Surfaced, never swallowed: the rail this replaced fell through
      // to the on-device writer on any non-200, so a refused Art 20
      // request reached the subject as a narrower archive they were
      // never told was narrower.
      if (!mounted) return;
      final retry = e.retryAfterSeconds;
      _showRefusal(
        format,
        e.isRateLimited && retry != null
            ? l10n.settingsAccountExportRateLimited(
                (retry / 60).ceil().clamp(1, 60))
            : l10n.settingsAccountExportRequestFailed(friendlyError(l10n, e)),
      );
    } catch (e) {
      if (mounted) {
        debugPrint('export request failed: $e');
        _showRefusal(
          format,
          l10n.settingsAccountExportRequestFailed(friendlyError(l10n, e)),
        );
      }
    } finally {
      if (mounted) setState(() => _exportBusy = false);
    }
  }

  /// A refused request stays on the screen until the next one: with Try again
  /// when nothing else is there, and as a line under a download that is
  /// building or ready, which the screen keeps showing.
  void _showRefusal(String format, String reason) {
    setState(() => _refused = (format: format, reason: reason));
  }

  void _tryAgain() {
    if (_busy || _exportBusy) return;
    if (_listFailed != null) {
      unawaited(_exportRunsCsv());
    } else {
      _askAgain();
    }
  }

  void _askAgain() {
    unawaited(_requestAccountExport(
      fresh: true,
      format: downloadAgainFormat(_exportJob, _refused?.format),
    ));
  }

  void _scheduleExportPoll(int attempt) {
    _exportPollTimer?.cancel();
    _exportPollTimer = null;
    final job = _exportJob;
    if (job == null || !isExportJobActive(job.status)) return;
    _exportPollTimer = Timer(
      Duration(milliseconds: exportPollDelayMs(attempt)),
      () {
        _exportPollTimer = null;
        unawaited(_readExportJob(attempt + 1));
      },
    );
  }

  Future<void> _readExportJob(int attempt) async {
    final client = _resolveExportClient();
    final token = _exportToken;
    if (client == null || token == null) return;
    ExportJob job;
    try {
      job = await client.fetchLatestExportJob(accessToken: token);
    } catch (e) {
      // A status read that failed is not an export that failed. Try a
      // few more times before saying anything, and never rewrite the
      // job the screen is showing on the strength of one lost request.
      if (!mounted) return;
      _exportPollFailures += 1;
      if (_exportPollFailures >= 5) {
        setState(() => _exportStatusUnreadable = true);
        return;
      }
      _scheduleExportPoll(attempt);
      return;
    }
    if (!mounted) return;
    final wasBuilding = isExportJobActive(
      _exportJob?.status ?? ExportJobStatus.none,
    );
    setState(() {
      _exportPollFailures = 0;
      _exportStatusUnreadable = false;
      _exportJob = job;
      _exportShortfall = exportJobShortfall(job);
    });
    if (job.status == ExportJobStatus.ready) unawaited(_readSize(job));
    if (wasBuilding && job.status == ExportJobStatus.ready) {
      // Deliberately no share sheet: this runs on a timer, not on a
      // tap, and a share sheet that opens itself while the phone is in
      // a pocket is worse than a card. The runner taps Download, which
      // also makes the resume case and the finished-while-watching case
      // the same code path.
      showTopBanner(
        context,
        AppLocalizations.of(
          context,
        ).settingsAccountExportReadyBanner(job.count ?? 0),
      );
    }
    _scheduleExportPoll(attempt);
  }

  /// Download a ready export, then save it where the runner picks or hand it
  /// to the share sheet.
  ///
  /// The URL is minted HERE rather than reused from the card: it is
  /// signed for ten minutes from the read that produced it, and a card
  /// left on screen outlives that window.
  Future<void> _handOver({required bool share}) async {
    final l10n = AppLocalizations.of(context);
    final client = _resolveExportClient();
    final token = _exportToken;
    if (client == null || token == null || _exportBusy) return;
    setState(() {
      _exportBusy = true;
      _refused = null;
      _listFailed = null;
      _handOverFailed = null;
    });
    try {
      final job = await client.fetchLatestExportJob(accessToken: token);
      if (!mounted) return;
      setState(() {
        _exportJob = job;
        _exportShortfall = exportJobShortfall(job);
      });
      final url = job.url;
      if (job.status != ExportJobStatus.ready || url == null) return;
      final tmp = await getTemporaryDirectory();
      final (what, ext) = switch (job.format) {
        'csv' => ('runs', 'csv'),
        'gpx' => ('gpx', 'zip'),
        _ => ('account', 'zip'),
      };
      final name = exportFileName(what, ext);
      final file = File('${tmp.path}/$name');
      await client.downloadToFile(url: Uri.parse(url), outputFile: file);
      if (!mounted) return;
      if (share) {
        await shareFilesFrom(
          context,
          files: [
            XFile(file.path,
                mimeType: ext == 'csv' ? 'text/csv' : 'application/zip'),
          ],
          text: l10n.settingsAccountBackupShareText,
        );
      } else {
        final saved = await (widget.saveFile ?? _saveWithPicker)(name, file);
        if (mounted && saved) showTopBanner(context, l10n.dataDownloadSaved);
      }
      final short = _exportShortfall;
      if (mounted && short != null && short.count < short.total) {
        showTopBanner(
          context,
          l10n.settingsAccountBackupPartial(short.count, short.total),
        );
      }
    } catch (e) {
      if (mounted) {
        debugPrint('export download failed: $e');
        setState(() => _handOverFailed = (
              share: share,
              reason: l10n
                  .settingsAccountExportDownloadFailed(friendlyError(l10n, e)),
            ));
      }
    } finally {
      if (mounted) setState(() => _exportBusy = false);
    }
  }

  /// The system's own save dialog: the runner picks where the file goes.
  /// False when they backed out of it.
  static Future<bool> _saveWithPicker(String name, File file) async {
    final path = await FilePicker.saveFile(
      fileName: name,
      bytes: await file.readAsBytes(),
    );
    return path != null;
  }

  /// The size a signed link answers with, read once per ready link. Left off
  /// when it cannot be read.
  Future<void> _readSize(ExportJob job) async {
    final url = job.url;
    final client = _resolveExportClient();
    if (url == null || client == null || _sizeFor == url) return;
    _sizeFor = url;
    final size = await client.sizeOf(Uri.parse(url));
    if (mounted && _sizeFor == url) setState(() => _size = size);
  }

  Future<void> _exportRunsCsv() async {
    final l10n = AppLocalizations.of(context);
    final store = widget.runStore;
    if (store == null || _busy) return;
    setState(() {
      _busy = true;
      _refused = null;
      _listFailed = null;
      _handOverFailed = null;
    });
    try {
      final api = widget.apiClient;
      final rows = await runRowsForCsv(api: api, store: store);
      if (!mounted) return;
      if (rows.isEmpty) {
        showTopBanner(context, l10n.settingsAccountNoRunsToExport);
        return;
      }
      final csv = buildRunsCsv(
        rows,
        includeHeartRate:
            api?.userId == null || await healthDataConsented(api) == true,
        local: RunsCsvLocal(unit: widget.preferences.unit.name),
      );
      final tmp = await getTemporaryDirectory();
      final file = File('${tmp.path}/${exportFileName('runs', 'csv')}');
      // The byte-order mark is what makes Excel read a title's accents.
      await file.writeAsString('\uFEFF$csv');
      if (!mounted) return;
      await shareFilesFrom(
        context,
        files: [XFile(file.path, mimeType: 'text/csv')],
        text: l10n.settingsAccountCsvShareText,
      );
    } on AccountRunsUnread catch (e) {
      debugPrint('[DownloadMyDataScreen] CSV export: ${loggableMessage('$e')}');
      if (mounted) {
        setState(() => _listFailed = l10n.settingsAccountCsvReadFailed);
      }
    } catch (e) {
      debugPrint('[DownloadMyDataScreen] CSV export failed: $e');
      if (mounted) {
        setState(() => _listFailed =
            l10n.settingsAccountCsvExportFailed(friendlyError(l10n, e)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportBackup() async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    if (api == null || api.userId == null) {
      showTopBanner(context, l10n.settingsAccountBackupSignInFirst);
      return;
    }
    if (_backupShareFailed != null) setState(() => _backupShareFailed = null);
    final outcome = await _backupJob.start((onProgress) async {
      final tmp = await getTemporaryDirectory();
      return widget.createBackup?.call(onProgress) ??
          BackupService(api: api).createBackup(
            outputFile:
                File('${tmp.path}/${exportFileName('full-backup', 'zip')}'),
            runStore: widget.runStore,
            gymStore: widget.gymStore,
            foodStore: widget.foodStore,
            onProgress: onProgress,
          );
    });
    // Left the screen: the file waits in the job, and the row offers it on the
    // way back.
    if (outcome != null && mounted) await _shareBackup(outcome);
  }

  Future<void> _shareBackup(BackupOutcome outcome) async {
    final l10n = AppLocalizations.of(context);
    if (_backupShareFailed != null) setState(() => _backupShareFailed = null);
    try {
      await shareFilesFrom(
        context,
        files: [XFile(outcome.file.path, mimeType: 'application/zip')],
        text: l10n.settingsAccountBackupShareText,
      );
      // After the share sheet closes, not before — a banner raised
      // underneath it is a disclosure nobody reads.
      final short = outcome.localShortfall;
      if (mounted && short != null && short.blobsMissing > 0) {
        showTopBanner(
          context,
          l10n.settingsAccountBackupTracksPartial(
            short.blobsMissing,
            short.blobsWanted,
          ),
        );
      }
    } catch (e) {
      debugPrint('[DownloadMyDataScreen] backup share failed: $e');
      if (mounted) {
        setState(() =>
            _backupShareFailed = l10n.settingsAccountBackupShareFailed);
      }
    }
  }

  /// What Everything holds, and the steps for putting its GPX files into
  /// Strava, which takes them fifteen at a time.
  Widget _inside(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall;
    return Padding(
      key: const Key('account-export-inside'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.dataDownloadInsideHeading,
              style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          for (final line in [
            l10n.dataDownloadInsideStart,
            l10n.dataDownloadInsideList,
          ])
            Text('• $line', style: style),
          ExpansionTile(
            key: const Key('strava-steps'),
            tilePadding: EdgeInsets.zero,
            childrenPadding:
                const EdgeInsetsDirectional.only(start: 12, bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text('• ${l10n.dataDownloadInsideGpx}', style: style),
            children: [
              for (final (i, step) in [
                l10n.dataDownloadStravaStep1,
                l10n.dataDownloadStravaStep2,
                l10n.dataDownloadStravaStep3(kStravaFilesPerUpload),
              ].indexed)
                Text('${i + 1}. $step', style: style),
            ],
          ),
          Text('• ${l10n.dataDownloadInsideCopy}', style: style),
        ],
      ),
    );
  }

  /// A state's own button: filled when it is the one thing to do next.
  Widget _stateButton({
    required Key key,
    required IconData icon,
    required String label,
    required bool filled,
    required VoidCallback onTap,
  }) {
    final onPressed = _exportBusy || _busy ? null : onTap;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: SizedBox(
        width: double.infinity,
        child: filled
            ? FilledButton.icon(
                key: key,
                onPressed: onPressed,
                icon: Icon(icon),
                label: Text(label),
              )
            : OutlinedButton.icon(
                key: key,
                onPressed: onPressed,
                icon: Icon(icon),
                label: Text(label),
              ),
      ),
    );
  }

  bool get _exportJobBuilding =>
      isExportJobActive(_exportJob?.status ?? ExportJobStatus.none);

  Widget _accountNotice({
    required Key key,
    required String text,
    bool emphasis = true,
  }) {
    final theme = Theme.of(context);
    final color = emphasis
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            emphasis ? Icons.warning_amber_rounded : Icons.info_outline,
            size: 18,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }

  /// A failure that stays on the page beside what it was about, announced
  /// once, with its own outlined Try again.
  List<Widget> _failureWithRetry(
    AppLocalizations l10n, {
    required Key key,
    required Key retryKey,
    required String text,
    required VoidCallback onRetry,
  }) =>
      [
        Semantics(
          liveRegion: true,
          child: _accountNotice(key: key, text: text),
        ),
        _stateButton(
          key: retryKey,
          icon: Icons.refresh,
          label: l10n.dataDownloadTryAgain,
          filled: false,
          onTap: onRetry,
        ),
      ];

  /// How far the full backup is, or where its finished file is.
  List<Widget> _fullBackupState(AppLocalizations l10n) {
    final job = _backupJob;
    if (job.running) {
      final p = job.progress;
      return [
        _accountNotice(
          key: const Key('backup-progress'),
          text: p != null && p.stage == 'tracks' && p.total > 0
              ? l10n.settingsAccountBackupProgress(p.current, p.total)
              : l10n.settingsAccountBackupWorking,
          emphasis: false,
        ),
      ];
    }
    final error = job.error;
    if (error != null) {
      return _failureWithRetry(
        l10n,
        key: const Key('backup-failed'),
        retryKey: const Key('backup-retry'),
        text: l10n.settingsAccountBackupFailed(friendlyError(l10n, error)),
        onRetry: _exportBackup,
      );
    }
    final ready = job.ready;
    if (ready == null) return const [];
    final short = ready.localShortfall;
    final shareFailed = _backupShareFailed;
    return [
      ListRow.action(
        key: const Key('backup-share'),
        icon: Icons.ios_share,
        title: l10n.settingsAccountBackupSave,
        onTap: () => _shareBackup(ready),
      ),
      if (shareFailed != null)
        ..._failureWithRetry(
          l10n,
          key: const Key('backup-share-failed'),
          retryKey: const Key('backup-share-retry'),
          text: shareFailed,
          // The file is in the system's temporary folder, which the phone may
          // empty at any time.
          onRetry: () =>
              ready.file.existsSync() ? _shareBackup(ready) : _exportBackup(),
        ),
      _accountNotice(
        key: const Key('backup-on-device'),
        text: l10n.settingsAccountBackupOnDeviceNotice,
        emphasis: false,
      ),
      if (short != null && short.blobsMissing > 0)
        _accountNotice(
          key: const Key('backup-tracks-shortfall'),
          text: l10n.settingsAccountBackupTracksPartialNotice(
            short.blobsMissing,
            short.blobsWanted,
          ),
        ),
      // A list that could not be read has no count to give, so it is named.
      if (short != null && short.blobsMissing <= 0)
        _accountNotice(
          key: const Key('backup-sections-short'),
          text: l10n.settingsAccountBackupSectionsShort,
        ),
    ];
  }

  /// What the screen may say about the subject's most recent export.
  ///
  /// Every branch is a claim about their data-rights request, so an
  /// unrecognised state has already been turned into `failed` by
  /// `exportJobFromResponse` — there is no branch here that renders a
  /// download for a job with no URL, and none that leaves a job the
  /// client cannot read looking like one still building.
  List<Widget> _accountExportState(AppLocalizations l10n) {
    final widgets = <Widget>[];
    if (_resolveExportClient() == null) {
      // Standing, not a banner on tap. A build with no export service
      // has no complete Art 20 archive to offer, and the runner has to
      // be able to read that rather than discover it by pressing a tile
      // — the alternative is them taking the on-device backup below in
      // the belief that it is the same thing.
      widgets.add(
        _accountNotice(
          key: const Key('account-export-unavailable'),
          text: l10n.settingsAccountExportUnavailable,
        ),
      );
      return widgets;
    }
    final store = widget.runStore;
    final unsynced = store == null
        ? 0
        : store.unsyncedRuns.length + store.queuedImportCount;
    if (unsynced > 0) {
      // The server builds from the cloud rows, so a run still sitting
      // on this device cannot be in the archive. Standing fact about
      // the account, so it is a notice rather than a banner. Imported runs
      // still queued to upload are on this device only too.
      widgets.add(
        _accountNotice(
          key: const Key('account-export-unsynced'),
          text: l10n.settingsAccountExportUnsyncedWarning(unsynced),
        ),
      );
    }
    final job = _exportJob;
    final unmade = _listFailed ?? _refused?.reason;
    final screen = downloadScreen(job, unmade != null);
    final primary = downloadPrimary(screen);
    switch (screen.kind) {
      case DownloadScreenKind.idle:
        break;
      case DownloadScreenKind.gettingReady:
        final runs = widget.runStore?.summaries.length;
        widgets.add(
          _accountNotice(
            key: const Key('account-export-building'),
            text: [
              runs == null || runs == 0
                  ? l10n.dataDownloadGettingReadyUncounted
                  : l10n.dataDownloadGettingReady(runs),
              l10n.dataDownloadGettingReadyHint,
            ].join('\n'),
            emphasis: false,
          ),
        );
      case DownloadScreenKind.ready:
        final kept = exportKeptUntil(job?.finishedAt);
        final size = _size;
        widgets.add(
          _accountNotice(
            key: const Key('account-export-ready'),
            text: [
              switch (job?.requestedAt) {
                final at? => l10n.settingsAccountExportReadyDated(
                    formatIsoInstantDay(at, l10n.localeName)),
                null => l10n.dataDownloadReady,
              },
              if (size != null)
                l10n.dataDownloadSize(formatExportSize(size, l10n.localeName)),
              if (kept != null)
                l10n.dataDownloadKeptUntil(formatIsoInstantDay(
                    kept.toIso8601String(), l10n.localeName)),
            ].join(' · '),
            emphasis: false,
          ),
        );
        widgets.add(
          _stateButton(
            key: const Key('account-export-download'),
            icon: Icons.download_outlined,
            label: l10n.dataDownloadSavePhone,
            filled: primary == DownloadPrimary.save,
            onTap: () => _handOver(share: false),
          ),
        );
        widgets.add(
          ListRow.action(
            key: const Key('account-export-share'),
            icon: Icons.ios_share,
            title: l10n.dataDownloadShare,
            enabled: !_exportBusy,
            onTap: () => _handOver(share: true),
          ),
        );
        final handOver = _handOverFailed;
        if (handOver != null) {
          widgets.addAll(_failureWithRetry(
            l10n,
            key: const Key('account-export-save-failed'),
            retryKey: const Key('account-export-save-retry'),
            text: handOver.reason,
            onRetry: () => _handOver(share: handOver.share),
          ));
        }
        if (screen.everything) widgets.add(_inside(l10n));
        widgets.add(
          ListRow.action(
            key: const Key('account-export-fresh'),
            icon: Icons.refresh,
            title: l10n.dataDownloadMakeNew,
            enabled: !_exportBusy,
            onTap: _askAgain,
          ),
        );
      case DownloadScreenKind.expired:
        widgets.add(
          _accountNotice(
            key: const Key('account-export-expired'),
            text: l10n.settingsAccountExportExpiredNotice,
            emphasis: false,
          ),
        );
        widgets.add(
          ListRow.action(
            key: const Key('account-export-fresh'),
            icon: Icons.refresh,
            title: l10n.dataDownloadMakeNew,
            enabled: !_exportBusy,
            onTap: _askAgain,
          ),
        );
      case DownloadScreenKind.failed:
        final why = screen.why;
        widgets.add(
          Semantics(
            liveRegion: true,
            child: _accountNotice(
              key: Key(switch (why) {
                DownloadFailure.notStarted => 'account-export-refused',
                DownloadFailure.stalled => 'account-export-stalled',
                _ => 'account-export-failed',
              }),
              text: switch (why) {
                DownloadFailure.notStarted =>
                  unmade ?? l10n.dataDownloadFailed,
                DownloadFailure.tooLarge =>
                  l10n.settingsAccountExportTooLargeNotice,
                DownloadFailure.stalled =>
                  l10n.settingsAccountExportStalledNotice,
                _ => l10n.dataDownloadFailed,
              },
            ),
          ),
        );
        widgets.add(
          _stateButton(
            key: const Key('account-export-retry'),
            icon: Icons.refresh,
            label: l10n.dataDownloadTryAgain,
            filled: primary == DownloadPrimary.retry,
            onTap: _tryAgain,
          ),
        );
    }
    if (unmade != null && !refusalShownOnScreen(job)) {
      widgets.add(
        Semantics(
          liveRegion: true,
          child: _accountNotice(
            key: Key(_listFailed != null
                ? 'list-export-failed'
                : 'account-export-refused-line'),
            text: unmade,
          ),
        ),
      );
    }
    if (_exportStatusUnreadable) {
      widgets.add(
        _accountNotice(
          key: const Key('account-export-status-unreadable'),
          text: l10n.settingsAccountExportStatusUnavailable,
        ),
      );
    }
    final short = _exportShortfall;
    if (short != null) {
      widgets.add(
        _accountNotice(
          key: const Key('account-export-shortfall'),
          text: short.count < short.total
              ? l10n.settingsAccountBackupPartialNotice(
                  short.count,
                  short.total,
                )
              : l10n.settingsAccountExportMissingFilesNotice,
        ),
      );
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final downloadIsPrimary =
        downloadPrimary(downloadScreen(
                _exportJob, _refused != null || _listFailed != null)) ==
            DownloadPrimary.download;
    final onDownload = _busy ||
            _exportBusy ||
            _exportJobBuilding ||
            (_choice == _Choice.everything && _resolveExportClient() == null)
        ? null
        : _download;
    return PushedPage(
      title: l10n.dataDownloadTitle,
      body: SafeArea(
        child: SettingsList(
          header: [
            PageHeader(
              title: l10n.dataDownloadTitle,
              subtitle: l10n.dataDownloadSubtitle,
            ),
          ],
          sections: [
            SettingsSection(
              rows: [
                RadioGroup<_Choice>(
                  groupValue: _choice,
                  onChanged: (v) => setState(() => _choice = v ?? _choice),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RadioListTile<_Choice>(
                        key: const Key('download-everything'),
                        value: _Choice.everything,
                        title: Text(l10n.dataDownloadEverything),
                        subtitle: Text(l10n.dataDownloadEverythingHint),
                      ),
                      RadioListTile<_Choice>(
                        key: const Key('download-list'),
                        value: _Choice.list,
                        title: Text(l10n.dataDownloadList),
                        subtitle: Text(l10n.dataDownloadListHint),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: downloadIsPrimary
                        ? FilledButton.icon(
                            key: const Key('download-my-data-button'),
                            onPressed: onDownload,
                            icon: const Icon(Icons.download_outlined),
                            label: Text(l10n.dataDownloadDownload),
                          )
                        : OutlinedButton.icon(
                            key: const Key('download-my-data-button'),
                            onPressed: onDownload,
                            icon: const Icon(Icons.download_outlined),
                            label: Text(l10n.dataDownloadDownload),
                          ),
                  ),
                ),
                ..._accountExportState(l10n),
              ],
            ),
            SettingsSection(
              rows: [
                ExpansionTile(
                  key: const Key('other-formats'),
                  // A backup building or waiting to be saved keeps it open,
                  // so coming back to the screen finds it.
                  initiallyExpanded: _backupJob.running ||
                      _backupJob.ready != null ||
                      _backupJob.error != null,
                  title: Text(l10n.dataDownloadOtherFormats,
                      style: theme.textTheme.titleSmall),
                  children: [
                    ListRow.action(
                      key: const Key('account-full-backup'),
                      icon: Icons.archive_outlined,
                      title: l10n.settingsAccountFullBackup,
                      subtitle: l10n.settingsAccountFullBackupSubtitle,
                      enabled: !_busy && !_backupJob.running,
                      onTap: _exportBackup,
                    ),
                    ..._fullBackupState(l10n),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
