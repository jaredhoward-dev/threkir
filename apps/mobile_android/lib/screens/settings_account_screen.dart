import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppSemanticColors,
        ListRow,
        PageHeader,
        PushedPage,
        SettingsList,
        SettingsSection;

import '../ai_disclosure.dart';
import '../ai_disclosure_memo.dart';
import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../auth_validation.dart';
import '../backup.dart';
import '../backup_server_client.dart';
import '../export_file_name.dart';
import '../export_job.dart';
import '../full_backup_job.dart';
import '../health_consent_gate.dart';
import '../import_refusal.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_food_store.dart';
import '../local_gym_store.dart';
import '../local_route_store.dart';
import '../local_run_store.dart';
import '../loggable_message.dart';
import '../password_change.dart';
import '../preferences.dart';
import '../restore_warning.dart' show restoreResultNotes;
import '../runs_csv.dart';
import '../runs_csv_export.dart';
import '../settings_sync.dart';
import '../share_sheet.dart';
import '../sign_out.dart';
import '../web_base_url.dart';
import '../widgets/ai_disclosure_notice.dart';
import '../widgets/password_field.dart';
import '../widgets/single_flight.dart';
import '../widgets/top_banner.dart';
import '../widgets/undo_bar.dart';
import 'edit_profile_screen.dart';
import 'import_screen.dart';
import 'sign_in_screen.dart';
import '../screen_names.dart';

class SettingsAccountScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final Preferences preferences;
  final LocalRunStore? runStore;
  final LocalRouteStore? routeStore;
  final LocalGymStore? gymStore;
  final LocalFoodStore? foodStore;
  final SettingsSyncService? settingsSync;

  /// Transport for the queued Art 20 export rail. Production resolves
  /// it from `LIVE_HUB_URL`; tests inject a fake so the whole
  /// enqueue → poll → resume path can be driven without sockets.
  final BackupServerClient? exportClient;

  /// Test seam: the backup in progress, and the build behind it. Production
  /// leaves both null and uses the app-wide job and [BackupService].
  final FullBackupJob? backupJob;
  final Future<BackupOutcome> Function(void Function(BackupProgress))?
      createBackup;

  const SettingsAccountScreen({
    super.key,
    required this.apiClient,
    required this.preferences,
    required this.settingsSync,
    this.runStore,
    this.routeStore,
    this.gymStore,
    this.foodStore,
    this.exportClient,
    this.backupJob,
    this.createBackup,
  });

  @override
  State<SettingsAccountScreen> createState() => _SettingsAccountScreenState();
}

class _SettingsAccountScreenState extends State<SettingsAccountScreen>
    with AuthChangeAware<SettingsAccountScreen> {
  /// The versioned AI-processing consent record (decisions.md § 571). This
  /// is the surface where a runner who accepted an older disclosure — or
  /// none at all — reads the current one and accepts it; the AI route
  /// assistant refuses until they do, and the Coach surface must not nag
  /// about it because the older acceptance covers the Coach fine.
  AiDisclosureRecord _disclosure = const AiDisclosureRecord();
  bool _coachConsentWithdrawing = false;

  /// Something is on record — a withdrawal is meaningful.
  bool get _aiConsentGranted =>
      checkAiDisclosure(_disclosure, kAiDisclosureVersionCoach).ok;

  /// The record covers everything this build can ask for — no acceptance
  /// to offer. Anything less (nothing on record, or an older rung) leaves
  /// the accept control up, so a runner refused by an AI endpoint always
  /// has somewhere to go.
  bool get _aiConsentCurrent =>
      checkAiDisclosure(_disclosure, kAiDisclosureCurrentVersion).ok;
  // In-flight guard for the multi-second account actions (full backup,
  // restore, CSV export, sign-out) so a double-tap can't fire two backup
  // builds / two share sheets / two restore loops.
  bool _accountBusy = false;
  final _restoreFlight = SingleFlight();

  /// Last server-built archive that came back short of the account's run
  /// history. Held on the screen rather than only bannered: a truncated
  /// Art. 20 export is a claim the runner has to be able to re-read after
  /// the banner has gone, and the archive itself only says so inside
  /// manifest.json.
  RestoreResult? _lastIncompleteRestore;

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

  FullBackupJob get _backupJob => widget.backupJob ?? FullBackupJob.instance;

  // Change-email flow: GoTrue's secure email change confirms from BOTH
  // the old and the new address, so the account email doesn't flip until
  // both links are followed. We surface a persistent "confirmation
  // pending" note rather than treating it as done. Snapshotted at request
  // time so the note is stable regardless of later auth-store churn.
  String? _pendingEmailNew;
  String _pendingEmailOld = '';

  @override
  void initState() {
    super.initState();
    widget.preferences.addListener(_onChange);
    _backupJob.addListener(_onChange);
    _loadAiDisclosure();
    unawaited(_resumeExportJob());
  }

  @override
  void dispose() {
    widget.preferences.removeListener(_onChange);
    _backupJob.removeListener(_onChange);
    _exportPollTimer?.cancel();
    _exportPollTimer = null;
    super.dispose();
  }

  @override
  ApiClient? get authApi => widget.apiClient;

  /// Sign-out can happen on this very screen (or a session can expire
  /// under it) and the initState-loaded avatar + coach-consent stamp
  /// belong to the departed user — clear them and reload as whoever is
  /// signed in now (the loaders no-op while signed out).
  @override
  void onAuthUserChanged(String? userId) {
    // The export card is one subject's data-rights request; leaving it
    // up across a sign-out would show the next account someone else's
    // export state and offer them its download.
    _exportPollTimer?.cancel();
    _exportPollTimer = null;
    setState(() {
      _disclosure = const AiDisclosureRecord();
      _exportJob = null;
      _exportShortfall = null;
      _exportStatusUnreadable = false;
      _exportPollFailures = 0;
    });
    _backupJob.clear();
    _loadAiDisclosure();
    unawaited(_resumeExportJob());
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
      debugPrint('SettingsAccountScreen export client unavailable: $e');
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
      if (isExportJobActive(job.status)) _scheduleExportPoll(0);
    } catch (e) {
      debugPrint('SettingsAccountScreen export resume failed: $e');
    }
  }

  /// Ask the server to build the Art 20 archive. Returns as soon as the
  /// job is queued — the build no longer rides this phone's connection,
  /// so the app may be backgrounded or killed from here on.
  Future<void> _requestAccountExport({bool fresh = false}) async {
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
    setState(() => _exportBusy = true);
    try {
      final job = await client.enqueueExport(accessToken: token, fresh: fresh);
      if (!mounted) return;
      setState(() {
        _exportJob = job;
        _exportShortfall = exportJobShortfall(job);
        _exportStatusUnreadable = false;
        _exportPollFailures = 0;
      });
      // The server answers with the last one when it is recent and the same.
      showTopBanner(
        context,
        job.status == ExportJobStatus.ready
            ? l10n.settingsAccountExportReadyBanner(job.count ?? 0)
            : l10n.settingsAccountExportQueued,
      );
      _scheduleExportPoll(0);
    } on BackupServerError catch (e) {
      debugPrint('[SettingsAccountScreen] export request failed: $e');
      // Surfaced, never swallowed: the rail this replaced fell through
      // to the on-device writer on any non-200, so a refused Art 20
      // request reached the subject as a narrower archive they were
      // never told was narrower.
      if (!mounted) return;
      final retry = e.retryAfterSeconds;
      showTopBanner(
        context,
        e.isRateLimited && retry != null
            ? l10n.settingsAccountExportRateLimited(
                (retry / 60).ceil().clamp(1, 60))
            : l10n.settingsAccountExportRequestFailed(friendlyError(l10n, e)),
      );
    } catch (e) {
      if (mounted) {
        debugPrint('export request failed: $e');
        showTopBanner(
          context,
          l10n.settingsAccountExportRequestFailed(friendlyError(l10n, e)),
        );
      }
    } finally {
      if (mounted) setState(() => _exportBusy = false);
    }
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

  /// Download a ready export and hand it to the share sheet.
  ///
  /// The URL is minted HERE rather than reused from the card: it is
  /// signed for ten minutes from the read that produced it, and a card
  /// left on screen outlives that window.
  Future<void> _downloadAccountExport() async {
    final l10n = AppLocalizations.of(context);
    final client = _resolveExportClient();
    final token = _exportToken;
    if (client == null || token == null || _exportBusy) return;
    setState(() => _exportBusy = true);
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
      final file = File('${tmp.path}/${exportFileName(what, ext)}');
      await client.downloadToFile(url: Uri.parse(url), outputFile: file);
      if (!mounted) return;
      await shareFilesFrom(
        context,
        files: [
          XFile(file.path,
              mimeType: ext == 'csv' ? 'text/csv' : 'application/zip'),
        ],
        text: l10n.settingsAccountBackupShareText,
      );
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
        showTopBanner(
          context,
          l10n.settingsAccountExportDownloadFailed(friendlyError(l10n, e)),
        );
      }
    } finally {
      if (mounted) setState(() => _exportBusy = false);
    }
  }

  Future<void> _loadAiDisclosure() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    try {
      final record = aiDisclosureFromProfileRow(await api.fetchAiDisclosure());
      if (mounted) setState(() => _disclosure = record);
    } catch (e) {
      // Non-fatal, and fail-closed: an unreadable record leaves the
      // withdrawal control hidden and the accept control offered, which is
      // the safe way round — a runner can always re-accept, and the RPC is
      // monotone so doing so cannot walk a wider acceptance back.
      debugPrint('settings account: AI disclosure lookup failed: $e');
    }
  }

  Future<void> _acceptAiDisclosure() async {
    final api = widget.apiClient;
    if (api == null) return;
    final l10n = AppLocalizations.of(context);
    // The dialog owns the write and reports the record the SERVER stored;
    // a null result is a cancel (or a failure it already surfaced), so
    // nothing here may assume an acceptance landed.
    final recorded = await showAiDisclosureDialog(context, api);
    if (recorded == null || !mounted) return;
    setState(() => _disclosure = recorded);
    showTopBanner(context, l10n.settingsAccountAiConsentAccepted);
  }

  Future<void> _withdrawAiDisclosure() async {
    final api = widget.apiClient;
    if (api == null || _coachConsentWithdrawing) return;
    setState(() => _coachConsentWithdrawing = true);
    final l10n = AppLocalizations.of(context);
    try {
      await api.withdrawAiDisclosureConsent();
      AiDisclosureMemo.forget();
      if (!mounted) return;
      setState(() => _disclosure = const AiDisclosureRecord());
      showTopBanner(context, l10n.settingsAccountCoachConsentWithdrawn);
    } catch (e) {
      debugPrint('SettingsAccountScreen AI-consent withdraw failed: $e');
      if (mounted) {
        showTopBanner(
          context,
          l10n.settingsAccountCoachConsentWithdrawFailed(
            friendlyError(l10n, e),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _coachConsentWithdrawing = false);
    }
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _signIn() async {
    final api = widget.apiClient;
    if (api == null) {
      showTopBanner(
        context,
        AppLocalizations.of(context).settingsAccountBackendNotConfigured,
      );
      return;
    }
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: ScreenName.signIn.settings,
        builder: (_) => SignInScreen(apiClient: api),
      ),
    );
    if (ok == true && mounted) setState(() {});
  }

  Future<void> _signOut() async {
    final api = widget.apiClient;
    if (api == null || _accountBusy) return;
    setState(() => _accountBusy = true);
    try {
      await signOutAfterSettling(
        settlePending: undoQueue.flush,
        signOut: api.signOut,
      );
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        showTopBanner(
          context,
          AppLocalizations.of(context).settingsAccountSignOutFailed,
        );
      }
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
  }

  /// Change-password step-up (issue #381, decisions §278). A live access
  /// token alone must never be enough to rotate the password — the dialog
  /// proves possession of the CURRENT password before writing the new one.
  /// An OAuth-only account has no password to prove, so the dialog also
  /// offers the mailed reset link on web's `/auth/reset` as the equivalent
  /// proof. The pure decision lives in `password_change.dart`.
  Future<void> _changePassword() async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    if (api == null) {
      showTopBanner(context, l10n.settingsAccountSignInToSync);
      return;
    }
    final currentCtl = TextEditingController();
    final pwdCtl = TextEditingController();
    final confirmCtl = TextEditingController();
    final pwdFocus = FocusNode();
    final confirmFocus = FocusNode();

    final result = await showDialog<PasswordChangeResult>(
      context: context,
      builder: (ctx) {
        String? error;
        bool saving = false;
        bool sendingReset = false;
        return StatefulBuilder(
          builder: (ctx, setInner) {
            final allFilled =
                currentCtl.text.isNotEmpty &&
                pwdCtl.text.isNotEmpty &&
                confirmCtl.text.isNotEmpty;

            Future<void> submit() async {
              if (saving || !allFilled) return;
              setInner(() {
                saving = true;
                error = null;
              });
              final res = await changePassword(
                PasswordChangeInput(
                  currentPassword: currentCtl.text,
                  newPassword: pwdCtl.text,
                  confirmPassword: confirmCtl.text,
                ),
                verifyCurrentPassword: api.verifyCurrentPassword,
                updatePassword: (password) async {
                  try {
                    await api.updatePassword(password);
                    return null;
                  } catch (e) {
                    return friendlyError(l10n, e);
                  }
                },
              );
              if (!ctx.mounted) return;
              if (res.ok) {
                Navigator.pop(ctx, res);
                return;
              }
              setInner(() {
                saving = false;
                error = _passwordChangeMessage(l10n, res.reason!, res.detail);
              });
            }

            Future<void> sendReset() async {
              if (sendingReset) return;
              final email = api.userEmail ?? '';
              if (email.isEmpty) return;
              setInner(() {
                sendingReset = true;
                error = null;
              });
              try {
                await api.sendPasswordResetEmail(
                  email: email,
                  redirectTo: _resetRedirect(),
                );
                if (ctx.mounted) Navigator.pop(ctx, null);
                if (mounted) {
                  showTopBanner(
                    context,
                    l10n.settingsAccountResetLinkSent,
                    duration: const Duration(seconds: 5),
                  );
                }
              } catch (e) {
                debugPrint('SettingsAccountScreen reset link failed: $e');
                if (ctx.mounted) {
                  setInner(() {
                    sendingReset = false;
                    error = friendlyError(l10n, e);
                  });
                }
              }
            }

            return AlertDialog(
              title: Text(l10n.settingsAccountChangePassword),
              content: AutofillGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.settingsAccountPasswordStepUpHint,
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    PasswordField(
                      controller: currentCtl,
                      labelText: l10n.settingsAccountCurrentPassword,
                      autofillHints: const [AutofillHints.password],
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setInner(() {}),
                      onSubmitted: (_) => pwdFocus.requestFocus(),
                    ),
                    const SizedBox(height: 8),
                    PasswordField(
                      controller: pwdCtl,
                      focusNode: pwdFocus,
                      labelText: l10n.settingsAccountNewPassword,
                      autofillHints: const [AutofillHints.newPassword],
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setInner(() {}),
                      onSubmitted: (_) => confirmFocus.requestFocus(),
                    ),
                    const SizedBox(height: 8),
                    PasswordField(
                      controller: confirmCtl,
                      focusNode: confirmFocus,
                      labelText: l10n.settingsAccountConfirm,
                      autofillHints: const [AutofillHints.newPassword],
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setInner(() {}),
                      onSubmitted: (_) => submit(),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        error!,
                        style: TextStyle(
                          color: AppSemanticColors.of(ctx).danger,
                        ),
                      ),
                    ],
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: sendingReset ? null : sendReset,
                        child: Text(
                          sendingReset
                              ? l10n.settingsAccountSendingResetLink
                              : l10n.settingsAccountSendResetLink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(ctx, null),
                  child: Text(l10n.settingsAccountCancel),
                ),
                FilledButton(
                  onPressed: (saving || !allFilled) ? null : submit,
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(l10n.settingsAccountSave),
                ),
              ],
            );
          },
        );
      },
    );
    if (result == null || !result.ok) return;
    // Commits the autofill session so the platform password manager offers
    // to update the stored credential.
    TextInput.finishAutofillContext();
    if (!mounted) return;
    showTopBanner(context, l10n.settingsAccountPasswordUpdated);
  }

  String _passwordChangeMessage(
    AppLocalizations l10n,
    PasswordChangeReason reason,
    String? detail,
  ) {
    switch (reason) {
      case PasswordChangeReason.tooShort:
        return l10n.authErrorPasswordTooShort(kPasswordMinLength);
      case PasswordChangeReason.mismatch:
        return l10n.settingsAccountPasswordsMismatch;
      case PasswordChangeReason.currentMissing:
        return l10n.settingsAccountCurrentPasswordRequired;
      case PasswordChangeReason.currentInvalid:
        return l10n.settingsAccountCurrentPasswordIncorrect;
      case PasswordChangeReason.updateFailed:
        return l10n.settingsAccountPasswordUpdateFailed(detail ?? '');
    }
  }

  /// The web `/auth/reset` URL a mailed reset link should land on — mobile
  /// doesn't host the password-edit form. Mirrors the sign-in screen's
  /// reset flow: `WEB_BASE_URL` with the prod host as the fallback.
  String _resetRedirect() => '${resolveWebBaseUrl()}/auth/reset';

  Future<void> _changeEmail() async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    final current = api?.userEmail ?? '';
    final emailCtl = TextEditingController();
    final target = await showDialog<String>(
      context: context,
      builder: (ctx) {
        String? error;
        return StatefulBuilder(
          builder: (ctx, setInner) => AlertDialog(
            title: Text(l10n.settingsAccountChangeEmail),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: emailCtl,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: l10n.settingsAccountNewEmail,
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: TextStyle(color: AppSemanticColors.of(ctx).danger),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(l10n.settingsAccountCancel),
              ),
              FilledButton(
                onPressed: () {
                  final v = emailCtl.text.trim();
                  if (!looksLikeEmail(v) ||
                      v.toLowerCase() == current.toLowerCase()) {
                    setInner(
                      () => error = l10n.settingsAccountEmailChangeInvalid,
                    );
                    return;
                  }
                  Navigator.pop(ctx, v);
                },
                child: Text(l10n.settingsAccountSave),
              ),
            ],
          ),
        );
      },
    );
    if (target == null) return;
    if (!mounted) return;
    try {
      if (api == null) throw Exception('Not authenticated');
      await api.updateEmail(target);
      if (!mounted) return;
      setState(() {
        _pendingEmailOld = current;
        _pendingEmailNew = target;
      });
      showTopBanner(
        context,
        l10n.settingsAccountEmailChangePending(current, target),
      );
    } catch (e) {
      debugPrint('SettingsAccountScreen email update failed: $e');
      if (!mounted) return;
      showTopBanner(
        context,
        l10n.settingsAccountEmailChangeFailed(friendlyError(l10n, e)),
      );
    }
  }

  Future<void> _deleteAccount() async {
    // Mirrors the web ConfirmDialog `requireText` gate: one fixed localized
    // word for every account, never the email — a Hide My Email user has
    // never seen their relay address (Apple 5.1.1(v), issue #1064). The
    // challenge guards against a stray tap; the session proves identity.
    final l10n = AppLocalizations.of(context);
    final challengeTarget = l10n.settingsAccountDeleteChallengeWord;
    final challengeCtl = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) {
          final met =
              challengeCtl.text.trim().toLowerCase() ==
              challengeTarget.trim().toLowerCase();
          return AlertDialog(
            title: Text(l10n.settingsAccountDeleteTitle),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.settingsAccountDeleteBody),
                const SizedBox(height: 16),
                TextField(
                  controller: challengeCtl,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: l10n.settingsAccountDeleteChallengeText(
                      challengeTarget,
                    ),
                  ),
                  onChanged: (_) => setInner(() {}),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.settingsAccountCancel),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppSemanticColors.of(ctx).danger,
                  foregroundColor: AppSemanticColors.of(ctx).onDanger,
                ),
                onPressed: met ? () => Navigator.pop(ctx, true) : null,
                child: Text(l10n.settingsAccountDelete),
              ),
            ],
          );
        },
      ),
    );
    if (confirm != true) return;
    if (!mounted) return;
    try {
      final api = widget.apiClient;
      if (api == null) {
        showTopBanner(context, l10n.settingsAccountDeleteSignInFirst);
        return;
      }
      // A delete still inside its undo window commits while the account
      // it belongs to still exists.
      await settleBeforeSessionEnds(undoQueue.flush);
      await api.deleteAccount();
      await api.signOut();
      if (mounted) {
        showTopBanner(context, l10n.settingsAccountDeleted);
        setState(() {});
      }
    } catch (e) {
      debugPrint('SettingsAccountScreen delete account failed: $e');
      if (!mounted) return;
      showTopBanner(
        context,
        l10n.settingsAccountDeleteFailed(friendlyError(l10n, e)),
      );
    }
  }

  Future<void> _exportRunsCsv() async {
    final l10n = AppLocalizations.of(context);
    final store = widget.runStore;
    if (store == null || _accountBusy) return;
    setState(() => _accountBusy = true);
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
      debugPrint('[SettingsAccountScreen] CSV export: ${loggableMessage('$e')}');
      if (mounted) showTopBanner(context, l10n.settingsAccountCsvReadFailed);
    } catch (e) {
      debugPrint('[SettingsAccountScreen] CSV export failed: $e');
      if (mounted) {
        showTopBanner(
          context,
          l10n.settingsAccountCsvExportFailed(friendlyError(l10n, e)),
        );
      }
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
  }

  Future<void> _exportBackup() async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    if (api == null || api.userId == null) {
      showTopBanner(context, l10n.settingsAccountBackupSignInFirst);
      return;
    }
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
      debugPrint('[SettingsAccountScreen] backup share failed: $e');
      if (mounted) {
        showTopBanner(
          context,
          l10n.settingsAccountBackupFailed(friendlyError(l10n, e)),
        );
      }
    }
  }

  Future<void> _restoreBackup() async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    final store = widget.runStore;
    if (store == null) {
      showTopBanner(context, l10n.settingsAccountRestoreUnavailable);
      return;
    }
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (picked == null || picked.files.isEmpty) return;
    final path = picked.files.first.path;
    if (path == null || !mounted) return;
    final offline = api == null || api.userId == null;
    final copies = !offline &&
        await BackupService.fileIsFromAnotherAccount(File(path), api.userId!);
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.settingsAccountRestoreTitle),
        content: Text(
          [
            offline
                ? l10n.settingsAccountRestoreBodyOffline
                : l10n.settingsAccountRestoreBodyOnline,
            if (copies) l10n.settingsAccountRestoreBodyCopy,
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.settingsAccountCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.settingsAccountRestore),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted || _accountBusy) return;
    setState(() => _accountBusy = true);
    showTopBanner(context, l10n.settingsAccountRestoring);
    try {
      final res = await BackupService(api: api).restore(
        zipFile: File(path),
        runStore: store,
        routeStore: widget.routeStore,
        gymStore: widget.gymStore,
        foodStore: widget.foodStore,
      );
      if (!mounted) return;
      setState(
        () => _lastIncompleteRestore = res.archiveIncomplete ? res : null,
      );
      showTopBanner(
        context,
        [
          l10n.settingsAccountRestoreDone(
            res.runsImported,
            res.tracksUploaded,
            res.routesImported,
            res.warnings.isNotEmpty
                ? l10n.settingsAccountRestoreWarningsSuffix(res.warnings.length)
                : '',
          ),
          ...restoreResultNotes(l10n, res),
        ].join('\n'),
      );
    } catch (e) {
      debugPrint('[SettingsAccountScreen] restore failed: $e');
      if (mounted) {
        showTopBanner(
          context,
          l10n.settingsAccountRestoreFailed(importErrorText(l10n, e)),
        );
      }
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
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
      return [
        _accountNotice(
          key: const Key('backup-failed'),
          text: l10n.settingsAccountBackupFailed(friendlyError(l10n, error)),
        ),
      ];
    }
    final ready = job.ready;
    if (ready == null) return const [];
    final short = ready.localShortfall;
    return [
      ListRow.action(
        key: const Key('backup-share'),
        icon: Icons.ios_share,
        title: l10n.settingsAccountBackupSave,
        onTap: () => _shareBackup(ready),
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
    if (job != null && job.status != ExportJobStatus.none) {
      switch (job.status) {
        case ExportJobStatus.queued:
        case ExportJobStatus.running:
          widgets.add(
            _accountNotice(
              key: const Key('account-export-building'),
              text: l10n.settingsAccountExportBuildingNotice,
              emphasis: false,
            ),
          );
        case ExportJobStatus.ready:
          widgets.add(
            _accountNotice(
              key: const Key('account-export-ready'),
              text: switch (job.requestedAt) {
                final at? => l10n.settingsAccountExportReadyDated(
                    formatIsoInstantDay(at, l10n.localeName)),
                null => l10n.settingsAccountExportReadyNotice,
              },
              emphasis: false,
            ),
          );
          widgets.add(
            ListRow.action(
              key: const Key('account-export-download'),
              icon: Icons.download_outlined,
              title: l10n.settingsAccountExportDownload,
              enabled: !_exportBusy,
              onTap: _downloadAccountExport,
            ),
          );
          widgets.add(
            ListRow.action(
              key: const Key('account-export-fresh'),
              icon: Icons.refresh,
              title: l10n.settingsAccountExportFresh,
              enabled: !_exportBusy,
              onTap: () => _requestAccountExport(fresh: true),
            ),
          );
        case ExportJobStatus.expired:
          widgets.add(
            _accountNotice(
              key: const Key('account-export-expired'),
              text: l10n.settingsAccountExportExpiredNotice,
            ),
          );
        case ExportJobStatus.stalled:
          widgets.add(
            _accountNotice(
              key: const Key('account-export-stalled'),
              text: l10n.settingsAccountExportStalledNotice,
            ),
          );
        case ExportJobStatus.failed:
          widgets.add(
            _accountNotice(
              key: const Key('account-export-failed'),
              text: job.errorCode == 'too_large'
                  ? l10n.settingsAccountExportTooLargeNotice
                  : l10n.settingsAccountExportFailedNotice,
            ),
          );
        case ExportJobStatus.none:
          break;
      }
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
    final signedIn = widget.apiClient?.userId != null;
    final email = widget.apiClient?.userEmail ?? '';
    return PushedPage(
      title: l10n.settingsAccountTitle,
      body: SafeArea(
        child: SettingsList(
          header: [PageHeader(title: l10n.settingsAccountTitle)],
          sections: [
            SettingsSection(
              rows: [
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: signedIn
                        ? theme.colorScheme.primaryContainer
                        : theme.colorScheme.surfaceContainerHighest,
                    child: Text(
                      email.isNotEmpty ? email[0].toUpperCase() : '?',
                    ),
                  ),
                  title: Text(
                    email.isEmpty ? l10n.settingsAccountOfflineMode : email,
                  ),
                  subtitle: Text(
                    signedIn
                        ? l10n.settingsAccountSignedInSync
                        : l10n.settingsAccountSignInToSync,
                  ),
                  trailing: signedIn
                      ? null
                      : FilledButton.tonal(
                          onPressed: _signIn,
                          child: Text(l10n.settingsAccountSignIn),
                        ),
                ),
                if (signedIn)
                  ListRow.nav(
                    key: const ValueKey('account-edit-profile'),
                    icon: Icons.badge_outlined,
                    title: l10n.youEditProfile,
                    subtitle: l10n.editProfileSubtitle,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        settings: ScreenName.editProfile.settings,
                        builder: (_) =>
                            EditProfileScreen(apiClient: widget.apiClient!),
                      ),
                    ),
                  ),
                if (signedIn && !_aiConsentCurrent)
                  ListRow.action(
                    icon: Icons.verified_user_outlined,
                    title: _aiConsentGranted
                        ? l10n.settingsAccountAiConsentUpdateTitle
                        : l10n.settingsAccountAiConsentGrantTitle,
                    subtitle: _aiConsentGranted
                        ? l10n.settingsAccountAiConsentUpdateSubtitle
                        : l10n.settingsAccountAiConsentGrantSubtitle,
                    onTap: _acceptAiDisclosure,
                  ),
                if (signedIn && _aiConsentGranted)
                  ListRow.action(
                    icon: Icons.block,
                    title: l10n.settingsAccountCoachConsentWithdraw,
                    subtitle: l10n.settingsAccountCoachConsentActive,
                    busy: _coachConsentWithdrawing,
                    onTap: _withdrawAiDisclosure,
                  ),
              ],
            ),
            if (widget.runStore != null)
              SettingsSection(
                label: l10n.settingsAccountSectionData,
                rows: [
                  ListRow.nav(
                    icon: Icons.move_to_inbox,
                    title: l10n.settingsAccountImport,
                    subtitle: l10n.settingsAccountImportSubtitle,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          settings: ScreenName.importRuns.settings,
                          builder: (importContext) => ImportScreen(
                            apiClient: widget.apiClient,
                            runStore: widget.runStore!,
                            routeStore: widget.routeStore,
                            gymStore: widget.gymStore,
                            foodStore: widget.foodStore,
                            preferences: widget.preferences,
                            settingsSync: widget.settingsSync,
                            onMakeBackup: () => Navigator.pop(importContext),
                          ),
                        ),
                      );
                    },
                  ),
                  ListRow.action(
                    key: const Key('account-export-tile'),
                    icon: Icons.cloud_download,
                    title: l10n.settingsAccountAccountExport,
                    subtitle: l10n.settingsAccountAccountExportSubtitle,
                    enabled:
                        !_exportBusy &&
                        !_exportJobBuilding &&
                        _resolveExportClient() != null,
                    // One that is ready is what was asked for. Another is the
                    // row under it.
                    onTap: _exportJob?.status == ExportJobStatus.ready
                        ? _downloadAccountExport
                        : _requestAccountExport,
                  ),
                  ..._accountExportState(l10n),
                  ListRow.action(
                    key: const Key('account-full-backup'),
                    icon: Icons.archive_outlined,
                    title: l10n.settingsAccountFullBackup,
                    subtitle: l10n.settingsAccountFullBackupSubtitle,
                    enabled: !_accountBusy && !_backupJob.running,
                    onTap: _exportBackup,
                  ),
                  ..._fullBackupState(l10n),
                  ListRow.action(
                    icon: Icons.table_chart_outlined,
                    title: l10n.settingsAccountExportCsv,
                    subtitle: l10n.settingsAccountExportCsvSubtitle,
                    enabled: !_accountBusy,
                    onTap: _exportRunsCsv,
                  ),
                  ListRow.action(
                    icon: Icons.unarchive_outlined,
                    title: l10n.settingsAccountRestoreTile,
                    subtitle: l10n.settingsAccountRestoreTileSubtitle,
                    enabled: !_accountBusy,
                    onTap: () => _restoreFlight.openOnce(_restoreBackup),
                  ),
                  if (_lastIncompleteRestore != null)
                    Padding(
                      key: const Key('restore-incomplete-archive'),
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 18,
                            color: Theme.of(context).colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.settingsAccountRestoreIncompleteArchive(
                                _lastIncompleteRestore!.runsImported,
                              ),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            if (signedIn)
              SettingsSection(
                label: l10n.settingsAccountSectionSignIn,
                rows: [
                  ListRow.action(
                    icon: Icons.alternate_email,
                    title: l10n.settingsAccountChangeEmail,
                    subtitle: _pendingEmailNew == null
                        ? null
                        : l10n.settingsAccountEmailChangePending(
                            _pendingEmailOld,
                            _pendingEmailNew!,
                          ),
                    onTap: _changeEmail,
                  ),
                  ListRow.action(
                    icon: Icons.lock_outline,
                    title: l10n.settingsAccountChangePassword,
                    onTap: _changePassword,
                  ),
                  ListRow.action(
                    key: const Key('account-sign-out'),
                    icon: Icons.logout,
                    title: l10n.settingsAccountSignOut,
                    enabled: !_accountBusy,
                    onTap: _signOut,
                  ),
                  ListRow.action(
                    icon: Icons.delete_outline,
                    title: l10n.settingsAccountDeleteAccount,
                    subtitle: l10n.settingsAccountDeleteAccountSubtitle,
                    destructive: true,
                    onTap: _deleteAccount,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
