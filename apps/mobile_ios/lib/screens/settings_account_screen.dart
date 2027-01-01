import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppSemanticColors,
        ListRow,
        PageHeader,
        PushedPage,
        SettingsList,
        SettingsSection;

import '../account_erasure.dart';
import '../ai_disclosure.dart';
import '../ai_disclosure_memo.dart';
import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../auth_validation.dart';
import '../backup.dart';
import '../backup_server_client.dart';
import '../changed_items.dart';
import '../deleted_items.dart';
import '../full_backup_job.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_food_store.dart';
import '../local_gym_store.dart';
import '../local_route_store.dart';
import '../local_run_store.dart';
import '../password_change.dart';
import '../preferences.dart';
import '../restored_items.dart';
import '../settings_sync.dart';
import '../sign_out.dart';
import '../web_base_url.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/ai_disclosure_notice.dart';
import '../widgets/password_field.dart';
import '../widgets/top_banner.dart';
import '../widgets/undo_bar.dart';
import 'download_my_data_screen.dart';
import 'edit_profile_screen.dart';
import 'import_screen.dart';
import 'recently_deleted_screen.dart';
import 'waiting_for_you_screen.dart';
import 'sign_in_screen.dart';
import '../screen_names.dart';
import '../widgets/destructive_alert_dialog.dart';

class SettingsAccountScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final Preferences preferences;
  final LocalRunStore? runStore;
  final LocalRouteStore? routeStore;
  final LocalGymStore? gymStore;
  final LocalFoodStore? foodStore;
  final SettingsSyncService? settingsSync;

  /// Passed on to Download my data: the export transport, and the backup in
  /// progress with the build behind it. Production leaves all three null.
  final BackupServerClient? exportClient;
  final FullBackupJob? backupJob;
  final Future<BackupOutcome> Function(void Function(BackupProgress))?
      createBackup;

  /// Removes a deleted account from this phone. Production leaves it null and
  /// gets the one `main` registered.
  final AccountErasure? erasure;

  /// Test-only DI seam for Recently deleted; production reads the server.
  final DeletedItemsApi? deletedItemsApi;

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
    this.erasure,
    this.deletedItemsApi,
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
  late final DeletedItemsApi? _deletedItems = widget.deletedItemsApi ??
      (ApiClient.isInitialized ? SupabaseDeletedItemsApi() : null);

  /// Recently deleted shows only once the server has answered for it, so it
  /// stays hidden while the switch is off.
  bool _deletedItemsOffered = false;

  /// How many changes wait for the runner's answer. Waiting for you shows once
  /// this is known, so it too stays hidden while its switch is off.
  int? _waiting;

  // In-flight guard for sign-out, so a double-tap can't fire it twice.
  bool _accountBusy = false;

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
    _loadAiDisclosure();
    _askForDeletedItems();
    _askForWaiting();
  }

  @override
  void dispose() {
    widget.preferences.removeListener(_onChange);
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
    setState(() {
      _disclosure = const AiDisclosureRecord();
      _deletedItemsOffered = false;
      _waiting = null;
    });
    _loadAiDisclosure();
    _askForDeletedItems();
    _askForWaiting();
  }

  Future<void> _askForWaiting() async {
    final asked = widget.apiClient?.userId;
    if (widget.runStore == null) return;
    final count = await waitingChangeCount(widget.apiClient);
    if (!mounted || widget.apiClient?.userId != asked) return;
    setState(() => _waiting = count);
  }

  Future<void> _askForDeletedItems() async {
    final items = _deletedItems;
    final asked = widget.apiClient?.userId;
    if (items == null || asked == null || widget.runStore == null) return;
    final offered = await deletedItemsOffered(items);
    if (!mounted || widget.apiClient?.userId != asked) return;
    setState(() => _deletedItemsOffered = offered);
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
              scrollable: true,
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
            scrollable: true,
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
          return DestructiveAlertDialog(
            scrollable: true,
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
    await _requestDeletion();
  }

  Future<void> _requestDeletion() async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    try {
      final api = widget.apiClient;
      final userId = api?.userId;
      if (api == null || userId == null) {
        showTopBanner(context, l10n.settingsAccountDeleteSignInFirst);
        return;
      }
      // A delete still inside its undo window commits while the account
      // it belongs to still exists.
      await settleBeforeSessionEnds(undoQueue.flush);
      final erasure = widget.erasure ?? activeAccountErasure;
      await erasure?.prepare(userId);
      await api.deleteAccount();
      // Confirmed. Nothing from here on can make it a failed deletion.
      if (erasure != null) {
        await erasure.eraseConfirmed(userId);
      } else {
        try {
          await api.signOut();
        } catch (e) {
          debugPrint('Sign-out after account deletion failed: $e');
        }
      }
      if (mounted) {
        showTopBanner(context, l10n.settingsAccountDeleted);
        setState(() {});
      }
    } catch (e) {
      debugPrint('SettingsAccountScreen delete account failed: $e');
      if (!mounted) return;
      // Safe to repeat: the account may be gone and only the answer lost.
      final again = await confirmDestructive(
        context,
        title: l10n.settingsAccountDeleteTitle,
        body: l10n.settingsAccountDeleteFailed(friendlyError(l10n, e)),
        confirmLabel: l10n.errorStateRetry,
        cancelLabel: l10n.settingsAccountCancel,
      );
      if (again) await _requestDeletion();
    }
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
                    key: const Key('account-import-runs'),
                    icon: Icons.move_to_inbox,
                    title: l10n.settingsAccountImportRuns,
                    subtitle: l10n.settingsAccountImportRunsSubtitle,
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
                            onMakeBackup: () => Navigator.pushReplacement(
                              importContext,
                              MaterialPageRoute<void>(
                                settings: ScreenName.downloadMyData.settings,
                                builder: (_) => DownloadMyDataScreen(
                                  apiClient: widget.apiClient,
                                  preferences: widget.preferences,
                                  runStore: widget.runStore,
                                  gymStore: widget.gymStore,
                                  foodStore: widget.foodStore,
                                  exportClient: widget.exportClient,
                                  backupJob: widget.backupJob,
                                  createBackup: widget.createBackup,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  ListRow.nav(
                    key: const Key('account-download-my-data'),
                    icon: Icons.download_outlined,
                    title: l10n.settingsAccountDownloadMyData,
                    subtitle: l10n.settingsAccountDownloadMyDataSubtitle,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        settings: ScreenName.downloadMyData.settings,
                        builder: (_) => DownloadMyDataScreen(
                          apiClient: widget.apiClient,
                          preferences: widget.preferences,
                          runStore: widget.runStore,
                          gymStore: widget.gymStore,
                          foodStore: widget.foodStore,
                          exportClient: widget.exportClient,
                          backupJob: widget.backupJob,
                          createBackup: widget.createBackup,
                        ),
                      ),
                    ),
                  ),
                  if ((widget.apiClient, _waiting)
                      case (final api?, final waiting?))
                    ListRow.nav(
                      key: const Key('account-waiting-for-you'),
                      icon: Icons.hourglass_empty,
                      title: l10n.waitingTitle,
                      subtitle: waiting > 0
                          ? l10n.waitingCount(waiting)
                          : l10n.waitingSubtitle,
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            settings: ScreenName.changeRequests.settings,
                            builder: (_) => WaitingForYouScreen(
                              api: api,
                              items: ChangedItems(
                                api: api,
                                gymStore: widget.gymStore,
                                runStore: widget.runStore,
                                preferences: widget.preferences,
                              ),
                            ),
                          ),
                        );
                        if (mounted) unawaited(_askForWaiting());
                      },
                    ),
                  if (_deletedItemsOffered)
                    ListRow.nav(
                      key: const Key('account-recently-deleted'),
                      icon: Icons.restore_from_trash_outlined,
                      title: l10n.recentlyDeletedTitle,
                      subtitle: l10n.recentlyDeletedSubtitle,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          settings: ScreenName.recentlyDeleted.settings,
                          builder: (_) => RecentlyDeletedScreen(
                            api: _deletedItems!,
                            apiClient: widget.apiClient,
                            restored: RestoredItems(
                              api: widget.apiClient,
                              gymStore: widget.gymStore,
                              foodStore: widget.foodStore,
                            ),
                          ),
                        ),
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
