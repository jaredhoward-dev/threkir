import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        ActionListTile,
        AppButtonStyles,
        AppSemanticColors,
        FieldColumn,
        ListRow,
        ListSkeleton,
        NamedField,
        PageHeader,
        PageState,
        PushedPage,
        SectionHeader;

import '../auth_error.dart';
import '../backend_timeout.dart';
import '../e164.dart';
import '../l10n/gen/app_localizations.dart';
import '../off_route_flag.dart';
import '../safety_live_audience.dart';
import '../settings_sync.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/error_state.dart';
import '../widgets/top_banner.dart';

/// Settings → Safety contacts (decisions §131). Mirror of the web
/// `/settings/safety` page: add a safety contact by email, see its
/// pending/confirmed status, remove it, confirm/decline incoming requests
/// where you are the named contact, and manage the relationships you are
/// already the confirmed contact OF — the only place the SMS consent given
/// at confirm time can be changed or withdrawn.
///
/// A safety contact is emailed when the owner finishes a run — even a
/// private one — via a double opt-in (the owner adds an email; the
/// contact opts in by email link or, when they're an app user, here).
/// The data layer lives in `ApiClient` (mirrors web `core/data.ts`).
class SettingsSafetyScreen extends StatefulWidget {
  final ApiClient? api;
  final SettingsSyncService? settingsSync;

  const SettingsSafetyScreen({super.key, required this.api, this.settingsSync});

  @override
  State<SettingsSafetyScreen> createState() => _SettingsSafetyScreenState();
}

/// What the server holds on one relationship with somebody else's list.
enum _Standing { open, contact, gone, unread }

class _SettingsSafetyScreenState extends State<SettingsSafetyScreen> {
  // Mirror the server-side CHECK so the user gets an inline message before a
  // round trip that would 23514.
  static final RegExp _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _emailCtl = TextEditingController();
  final _phoneCtl = TextEditingController();
  String? _emailError;
  String? _phoneError;

  // Per-request SMS opt-in choice. Only offered where the requester stored a
  // number (`hasPhone`) — an opt-in against no number consents to nothing.
  final Set<String> _smsOptIn = <String>{};

  bool _loading = true;
  bool _adding = false;
  // In-flight guard for an incoming-request response (confirm/decline) so a
  // double-tap can't fire the RPC twice.
  String? _respondingId;
  List<SafetyContact> _contacts = const [];
  List<PendingSafetyRequest> _pending = const [];
  List<SafetyContactOf> _contactOf = const [];
  // Per section, set when its read fails before it has ever loaded, so the
  // section says "couldn't load" rather than "no contacts" (issue #1374
  // FS-1). A failed reload after a good one keeps that section's last good
  // list on screen and says it is stale.
  bool _contactsFailed = false;
  bool _pendingFailed = false;
  bool _contactOfFailed = false;
  bool _contactsLoaded = false;
  bool _pendingLoaded = false;
  bool _contactOfLoaded = false;
  // In-flight guard for the contact-of controls, kept separate from
  // [_respondingId] so a pending-request response and a consent change can't
  // disable each other's list.
  String? _contactOfBusyId;

  // Overdue escalation (docs/features/safety.md): the universal pref
  // holding the silence window in minutes; null = escalation off
  // (fail-closed — the backend scan requires the pref). Plus the
  // device-scoped auto-live-share opt-in.
  static const List<int> _overdueChoices = [15, 30, 60, 120];
  int? _overdueMinutes;
  bool _autoLiveShare = false;
  // The device choice as stored; null = never set, so the switch shows the
  // default [effectiveAutoLiveShare] derives (decisions § 1964).
  bool? _autoLiveShareExplicit;
  bool _offRouteAlerts = false;
  // The server's safety_audience gate. Fail closed until the probe answers:
  // the switch then describes, and defaults to, the public share.
  bool _safetyAudienceEnabled = false;

  // Off-route auto-notify deploy gate (docs/features/safety.md). Hidden until
  // OFF_ROUTE_ESCALATION_ENABLED flips at deploy time (owner+CISO+counsel).
  bool get _offRouteEnabled => offRouteEscalationGate;

  @override
  void initState() {
    super.initState();
    if (_prefsKnown) {
      _loadPrefs();
    } else {
      unawaited(_readPrefs());
    }
    widget.settingsSync?.addListener(_onSync);
    _load();
    _probeSafetyAudience();
  }

  Future<void> _probeSafetyAudience() async {
    final api = widget.api;
    if (api == null || api.userId == null) return;
    final enabled = await api.safetyAudienceEnabled();
    if (!mounted) return;
    setState(() {
      _safetyAudienceEnabled = enabled;
      _recomputeAutoLiveShare();
    });
  }

  void _recomputeAutoLiveShare() {
    _autoLiveShare = effectiveAutoLiveShare(
      explicitPref: _autoLiveShareExplicit,
      safetyAudienceEnabled: _safetyAudienceEnabled,
      safetyNetArmed: safetyNetArmed(
        overdueMinutes: _overdueMinutes,
        offRouteAlerts: _offRouteAlerts,
      ),
    );
  }

  /// Mirrors the preferences screen's gating: bag-backed controls are
  /// editable once the sync service reports usable bags (server-loaded,
  /// or cache-backed offline).
  bool get _prefsEditable => widget.settingsSync?.synced == true;

  // Off is a claim that nobody will be alerted, and a change made from a
  // guessed value is written over the real one, so until every control here
  // is known none is drawn.
  bool _prefsRead = false;
  bool _prefsFailed = false;

  bool get _prefsKnown {
    final sync = widget.settingsSync;
    if (sync == null) return true;
    final service = sync.service;
    return service != null &&
        service.isUniversalKnown(SettingsKeys.safetyOverdueMinutes) &&
        service.isUniversalKnown(SettingsKeys.safetyOffRouteAlerts) &&
        service.isDeviceKnown(SettingsKeys.autoLiveShare);
  }

  Future<void> _readPrefs() async {
    if (_prefsFailed) setState(() => _prefsFailed = false);
    try {
      await widget.settingsSync?.reloadedService().timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('safety settings not read: $e');
    }
    if (!mounted || _prefsRead) return;
    setState(() {
      if (_prefsKnown) {
        _loadPrefs();
      } else {
        _prefsFailed = true;
      }
    });
  }

  /// A change that waited offline may have been sent, and not taken.
  void _onSync() {
    if (mounted && (_prefsRead || _prefsKnown)) setState(_loadPrefs);
  }

  void _loadPrefs() {
    _prefsRead = true;
    _prefsFailed = false;
    final service = widget.settingsSync?.service;
    if (service == null) return;
    final overdue = service.effective<num>(SettingsKeys.safetyOverdueMinutes);
    final auto = service.effective<bool>(SettingsKeys.autoLiveShare);
    final offRoute = service.effective<bool>(
      SettingsKeys.safetyOffRouteAlerts,
      fallback: false,
    );
    _overdueMinutes =
        overdue != null && overdue.isFinite && overdue > 0 ? overdue.toInt() : null;
    _autoLiveShareExplicit = auto;
    _offRouteAlerts = offRoute == true;
    _recomputeAutoLiveShare();
  }

  /// The server scans for the alerts, so one that is still only on this phone
  /// is not on yet.
  bool _queued(String key) =>
      widget.settingsSync?.service?.isUniversalQueued(key) ?? false;

  // A safety switch that reads on while the server still has it off is worse
  // than one that visibly refused: nobody is being alerted, and the control
  // says otherwise. Every setter below puts back what the settings hold when
  // the write fails, not the value it replaced, which may itself have been
  // refused since, and offers a retry.
  Future<void> _setOverdueMinutes(int? minutes) async {
    final l10n = AppLocalizations.of(context);
    final previous = _overdueMinutes;
    setState(() {
      _overdueMinutes = minutes;
      _recomputeAutoLiveShare();
    });
    try {
      await widget.settingsSync
          ?.updateUniversal({SettingsKeys.safetyOverdueMinutes: minutes});
      _banner(_queued(SettingsKeys.safetyOverdueMinutes)
          ? l10n.commonSavedOnPhone
          : l10n.safetyOverdueSaved);
    } catch (e) {
      debugPrint('safety overdue save failed: $e');
      if (mounted) {
        setState(() {
          _overdueMinutes = previous;
          _recomputeAutoLiveShare();
          _loadPrefs();
        });
      }
      _banner(l10n.safetySettingSaveFailed(friendlyError(l10n, e)),
          onRetry: () => _setOverdueMinutes(minutes));
    }
  }

  Future<void> _setAutoLiveShare(bool value) async {
    final l10n = AppLocalizations.of(context);
    final previous = _autoLiveShareExplicit;
    setState(() {
      _autoLiveShareExplicit = value;
      _recomputeAutoLiveShare();
    });
    try {
      await widget.settingsSync
          ?.updateDevice({SettingsKeys.autoLiveShare: value});
    } catch (e) {
      debugPrint('safety auto-live-share save failed: $e');
      if (mounted) {
        setState(() {
          _autoLiveShareExplicit = previous;
          _recomputeAutoLiveShare();
          _loadPrefs();
        });
      }
      _banner(l10n.safetySettingSaveFailed(friendlyError(l10n, e)),
          onRetry: () => _setAutoLiveShare(value));
    }
  }

  Future<void> _setOffRouteAlerts(bool value) async {
    final l10n = AppLocalizations.of(context);
    final previous = _offRouteAlerts;
    setState(() {
      _offRouteAlerts = value;
      _recomputeAutoLiveShare();
    });
    try {
      await widget.settingsSync
          ?.updateUniversal({SettingsKeys.safetyOffRouteAlerts: value});
      if (_queued(SettingsKeys.safetyOffRouteAlerts)) {
        _banner(l10n.commonSavedOnPhone);
      }
    } catch (e) {
      debugPrint('safety off-route save failed: $e');
      if (mounted) {
        setState(() {
          _offRouteAlerts = previous;
          _recomputeAutoLiveShare();
          _loadPrefs();
        });
      }
      _banner(l10n.safetySettingSaveFailed(friendlyError(l10n, e)),
          onRetry: () => _setOffRouteAlerts(value));
    }
  }

  @override
  void dispose() {
    widget.settingsSync?.removeListener(_onSync);
    _emailCtl.dispose();
    _phoneCtl.dispose();
    super.dispose();
  }

  /// True when every list on screen is fresh. Each section is read on its
  /// own, so one failed read leaves the other two standing. A failure shows
  /// the stale banner (or, for a section that never loaded, its inline
  /// error), so a caller whose write changes only these lists confirms it only
  /// over current ones. An answer the server said yes to is passed as [saved]
  /// and said whatever the reads do.
  Future<bool> _reload({String? saved}) async {
    final api = widget.api;
    if (api == null || api.userId == null) return true;
    final (contacts, pending, contactOf) = await (
      _settle(api.fetchMySafetyContacts()),
      _settle(api.fetchPendingSafetyRequests()),
      _settle(api.fetchSafetyContactOf()),
    ).wait;
    if (!mounted) return false;
    final stale = (contacts == null && _contactsLoaded) ||
        (pending == null && _pendingLoaded) ||
        (contactOf == null && _contactOfLoaded);
    setState(() {
      if (contacts != null) {
        _contacts = contacts;
        _contactsLoaded = true;
      }
      if (pending != null) {
        _pending = pending;
        _pendingLoaded = true;
      }
      if (contactOf != null) {
        _contactOf = contactOf;
        _contactOfLoaded = true;
      }
      _contactsFailed = !_contactsLoaded;
      _pendingFailed = !_pendingLoaded;
      _contactOfFailed = !_contactOfLoaded;
    });
    if (stale) {
      final failed = AppLocalizations.of(context).commonStaleRefreshFailed;
      _banner(saved == null ? failed : '$saved\n$failed', onRetry: _reload);
    } else if (saved != null) {
      _banner(saved);
    }
    return contacts != null && pending != null && contactOf != null;
  }

  Future<List<T>?> _settle<T>(Future<List<T>> read) async {
    try {
      return await read;
    } catch (e) {
      debugPrint('safety load failed: $e');
      return null;
    }
  }

  Future<void> _load() async {
    await _reload();
    if (mounted) setState(() => _loading = false);
  }


  void _banner(String message, {VoidCallback? onRetry, bool long = false}) {
    if (!mounted) return;
    if (onRetry == null) {
      showTopBanner(context, message,
          duration: Duration(seconds: long ? 6 : 3));
      return;
    }
    showTopBanner(
      context,
      message,
      duration: const Duration(seconds: 6),
      actionLabel: AppLocalizations.of(context).errorStateRetry,
      onAction: onRetry,
    );
  }

  Future<void> _add() async {
    final l10n = AppLocalizations.of(context);
    final value = _emailCtl.text.trim();
    final emailOk = _emailRe.hasMatch(value);
    // A number typed on a phone keypad arrives punctuated; normalise before
    // grading so only a genuinely unreachable entry is refused.
    final phone = normaliseE164(_phoneCtl.text);
    final phoneOk = _phoneCtl.text.trim().isEmpty || phone != null;
    setState(() {
      _emailError = emailOk ? null : l10n.safetyInvalidEmail;
      _phoneError = phoneOk ? null : l10n.safetyInvalidPhone;
    });
    if (!emailOk || !phoneOk) return;
    final api = widget.api;
    if (api == null) return;
    setState(() => _adding = true);
    try {
      await api.addSafetyContact(value, phone: phone);
      _emailCtl.clear();
      _phoneCtl.clear();
      if (await _reload()) _banner(l10n.safetyAddedToast);
    } catch (e) {
      debugPrint('safety add failed: $e');
      // The typed text survives (cleared only on success), so a retry
      // re-submits exactly what the user entered.
      _banner(l10n.safetyAddFailed(friendlyError(l10n, e)), onRetry: _add);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _remove(SafetyContact contact) async {
    final l10n = AppLocalizations.of(context);
    final api = widget.api;
    if (api == null) return;
    final confirmed = await confirmDestructive(
      context,
      title: l10n.safetyTitle,
      body: l10n.safetyRemoveConfirm,
      confirmLabel: l10n.safetyRemove,
    );
    if (!confirmed) return;
    try {
      await api.removeSafetyContact(contact.id);
      if (await _reload()) _banner(l10n.safetyRemovedToast);
    } catch (e) {
      debugPrint('safety remove failed: $e');
      _banner(l10n.safetyRemoveFailed(friendlyError(l10n, e)),
          onRetry: () => _remove(contact));
    }
  }

  /// An answer that is not a clear yes proves nothing: the server may have
  /// saved it and lost the reply, or matched no row. Only a fresh read says
  /// what holds now, so the screen reports that and never guesses.
  Future<_Standing> _readStanding(ApiClient api, String id) async {
    final (pending, contactOf) = await (
      _settle(api.fetchPendingSafetyRequests()),
      _settle(api.fetchSafetyContactOf()),
    ).wait;
    if (!mounted || pending == null || contactOf == null) {
      return _Standing.unread;
    }
    setState(() {
      _pending = pending;
      _pendingLoaded = true;
      _pendingFailed = false;
      _contactOf = contactOf;
      _contactOfLoaded = true;
      _contactOfFailed = false;
    });
    if (pending.any((r) => r.id == id)) return _Standing.open;
    return contactOf.any((r) => r.id == id)
        ? _Standing.contact
        : _Standing.gone;
  }

  Future<void> _confirm(PendingSafetyRequest req) async {
    final l10n = AppLocalizations.of(context);
    final api = widget.api;
    if (api == null || _respondingId != null) return;
    setState(() => _respondingId = req.id);
    var yes = false;
    Object failure = '';
    try {
      yes = await api.confirmSafetyRequest(req.id,
          smsOptIn: req.hasPhone && _smsOptIn.contains(req.id));
    } catch (e) {
      debugPrint('safety confirm failed: $e');
      failure = e;
    }
    final standing =
        yes ? _Standing.contact : await _readStanding(api, req.id);
    if (!mounted) return;
    switch (standing) {
      case _Standing.contact:
        _smsOptIn.remove(req.id);
        setState(() =>
            _pending = [..._pending.where((r) => r.id != req.id)]);
        if (yes) {
          await _reload(saved: l10n.safetyConfirmedToast);
        } else {
          _banner(l10n.safetyConfirmedToast);
        }
      case _Standing.gone:
        _banner(l10n.safetyConfirmGone, long: true);
      case _Standing.open:
        _banner(l10n.safetyConfirmFailed(friendlyError(l10n, failure)),
            onRetry: () => _confirm(req));
      case _Standing.unread:
        _banner(l10n.safetyAnswerUnread(friendlyError(l10n, failure)),
            onRetry: () => _confirm(req));
    }
    if (mounted) setState(() => _respondingId = null);
  }

  Future<void> _decline(PendingSafetyRequest req) async {
    final l10n = AppLocalizations.of(context);
    final api = widget.api;
    if (api == null || _respondingId != null) return;
    setState(() => _respondingId = req.id);
    var yes = false;
    Object failure = '';
    try {
      yes = await api.declineSafetyRequest(req.id);
    } catch (e) {
      debugPrint('safety decline failed: $e');
      failure = e;
    }
    if (yes) {
      if (!mounted) return;
      setState(
          () => _pending = [..._pending.where((r) => r.id != req.id)]);
      await _reload(saved: l10n.safetyDeclinedToast);
    } else {
      switch (await _readStanding(api, req.id)) {
        case _Standing.open:
          _banner(l10n.safetyDeclineFailed(friendlyError(l10n, failure)),
              onRetry: () => _decline(req));
        case _Standing.unread:
          _banner(l10n.safetyAnswerUnread(friendlyError(l10n, failure)),
              onRetry: () => _decline(req));
        case _Standing.contact || _Standing.gone:
          _banner(l10n.safetyRequestGone, long: true);
      }
    }
    if (mounted) setState(() => _respondingId = null);
  }

  // The switch reads straight off the reloaded row rather than off an
  // optimistic local flag: a consent control that shows "on" while the server
  // still has it off is the one state this surface must never render.
  Future<void> _setContactOfSms(SafetyContactOf rel, bool value) async {
    final l10n = AppLocalizations.of(context);
    final api = widget.api;
    if (api == null || _contactOfBusyId != null) return;
    setState(() => _contactOfBusyId = rel.id);
    try {
      final ok = await api.setSafetySmsOptIn(rel.id, value);
      if (!await _reload()) return;
      _banner(ok
          ? (value
              ? l10n.safetyContactOfSmsOnToast
              : l10n.safetyContactOfSmsOffToast)
          : l10n.safetyContactOfSmsNoChange);
    } catch (e) {
      debugPrint('safety sms opt-in failed: $e');
      // The server may have saved it and lost the reply (decisions § 3745).
      final standing = await _readStanding(api, rel.id);
      final error = friendlyError(l10n, e);
      final held = _contactOf.where((r) => r.id == rel.id).firstOrNull;
      switch (standing) {
        case _Standing.unread:
          _banner(l10n.safetyAnswerUnread(error),
              onRetry: () => _setContactOfSms(rel, value));
        case _Standing.contact when held?.isSmsOptedIn == value:
          _banner(value
              ? l10n.safetyContactOfSmsOnToast
              : l10n.safetyContactOfSmsOffToast);
        case _Standing.contact:
          _banner(l10n.safetyContactOfSmsFailed(error),
              onRetry: () => _setContactOfSms(rel, value));
        case _Standing.open || _Standing.gone:
          _banner(l10n.safetyContactOfSmsNoChange);
      }
    } finally {
      if (mounted) setState(() => _contactOfBusyId = null);
    }
  }

  /// Withdrawing from a relationship you are the CONTACT of is
  /// `decline_safety_contact`, never [ApiClient.removeSafetyContact]: that one
  /// is scoped to `owner_id` and would match no row here, reporting success
  /// while the relationship stood (decisions 720).
  Future<void> _withdrawContactOf(SafetyContactOf rel) async {
    final l10n = AppLocalizations.of(context);
    final api = widget.api;
    if (api == null || _contactOfBusyId != null) return;
    // Not the sibling `_remove` shape, which the guard exempts because an owner
    // who drops a contact they added can add them straight back. This direction
    // is the owner's loss and not the actor's: it ends an emergency-contact
    // relationship the OTHER person is relying on, they are not asked, and only
    // they can restart it by sending a fresh request. That earns error emphasis.
    final confirmed = await confirmDestructive(
      context,
      title: l10n.safetyContactOfTitle,
      body: l10n.safetyContactOfWithdrawConfirm,
      confirmLabel: l10n.safetyContactOfWithdraw,
    );
    if (!confirmed || !mounted) return;
    setState(() => _contactOfBusyId = rel.id);
    var yes = false;
    Object failure = '';
    try {
      yes = await api.declineSafetyRequest(rel.id);
    } catch (e) {
      debugPrint('safety withdraw failed: $e');
      failure = e;
    }
    final standing = yes ? _Standing.gone : await _readStanding(api, rel.id);
    if (!mounted) return;
    if (standing == _Standing.gone) {
      setState(() =>
          _contactOf = [..._contactOf.where((r) => r.id != rel.id)]);
      if (yes) {
        await _reload(saved: l10n.safetyContactOfWithdrawnToast);
      } else {
        _banner(l10n.safetyContactOfWithdrawnToast);
      }
    } else {
      final error = friendlyError(l10n, failure);
      _banner(
          standing == _Standing.unread
              ? l10n.safetyAnswerUnread(error)
              : l10n.safetyContactOfWithdrawFailed(error),
          onRetry: () => _withdrawContactOf(rel));
    }
    if (mounted) setState(() => _contactOfBusyId = null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return PushedPage(
      title: l10n.safetyTitle,
      body: _loading
          ? PageState(title: l10n.safetyTitle, child: ListSkeleton(
              label: l10n.commonLoading,
              rows: 5,
              rowHeight: 56,
              hasLeading: false,
            ))
          : ListView(
              padding: const EdgeInsets.only(bottom: 8),
              children: [
                PageHeader(title: l10n.safetyTitle),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Text(
                    l10n.safetyIntro,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: FieldColumn(
                    children: [
                      NamedField(
                        label: l10n.safetyAddLabel,
                        decoration: InputDecoration(
                          hintText: l10n.safetyAddHint,
                          errorText: _emailError,
                          errorMaxLines: 3,
                        ),
                        builder: (decoration) => TextField(
                          controller: _emailCtl,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          enabled: !_adding,
                          decoration: decoration,
                          onChanged: (_) {
                            if (_emailError != null) {
                              setState(() => _emailError = null);
                            }
                          },
                          onSubmitted: (_) => _adding ? null : _add(),
                        ),
                      ),
                      NamedField(
                        label: l10n.safetyPhoneLabel,
                        decoration: InputDecoration(
                          errorText: _phoneError,
                          errorMaxLines: 3,
                          hintText: '+447700900123',
                        ),
                        builder: (decoration) => TextField(
                          controller: _phoneCtl,
                          keyboardType: TextInputType.phone,
                          autocorrect: false,
                          enabled: !_adding,
                          decoration: decoration,
                          onChanged: (_) {
                            if (_phoneError != null) {
                              setState(() => _phoneError = null);
                            }
                          },
                          onSubmitted: (_) => _adding ? null : _add(),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    l10n.safetyPhoneHint,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton(
                      onPressed: _adding ? null : _add,
                      child:
                          Text(_adding ? l10n.safetyAdding : l10n.safetyAddButton),
                    ),
                  ),
                ),
                const Divider(height: 1),
                if (_contactsFailed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AppErrorState.inline(
                      message: l10n.safetyLoadFailed,
                      onRetry: _reload,
                    ),
                  )
                else if (_contacts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Text(
                      l10n.safetyEmpty,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  )
                else
                  for (final c in _contacts)
                    ActionListTile(
                      isThreeLine: c.contactPhone != null,
                      title: Text(c.contactEmail),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            c.isConfirmed
                                ? l10n.safetyStatusConfirmed
                                : l10n.safetyStatusPending,
                            style: TextStyle(
                              color: c.isConfirmed
                                  ? AppSemanticColors.ofTheme(theme).primaryText
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          // The number is the owner's claim; the opt-in is the
                          // contact's consent. Only both together reach anyone
                          // by SMS, so a stored-but-unarmed number says so
                          // outright rather than rendering as silence the
                          // owner would read as working.
                          if (c.isSmsReachable)
                            Text(
                              l10n.safetySmsBadge,
                              style: TextStyle(
                                  color: AppSemanticColors.ofTheme(theme).primaryText),
                            )
                          else if (c.isSmsAwaitingOptIn)
                            Text(
                              l10n.safetySmsPending,
                              style: TextStyle(
                                  color: theme.colorScheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                      action: TextButton(
                        onPressed: () => _remove(c),
                        style: AppButtonStyles.danger(context),
                        child: Text(l10n.safetyRemove),
                      ),
                    ),
                const SizedBox(height: 16),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: SectionHeader.title(label: l10n.safetyOverdueTitle),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    l10n.safetyOverdueIntro,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                if (_prefsFailed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AppErrorState.inline(
                      key: const ValueKey('safety-settings-unread'),
                      message: l10n.profileSectionError,
                      onRetry: _readPrefs,
                    ),
                  )
                else if (!_prefsRead)
                  ListSkeleton.section(label: l10n.commonLoading, rows: 2)
                else ...[
                  // The window sits under its label, full width: as a trailing
                  // control "Désactivée" at 2x left the label no room on a
                  // 320 dp phone.
                  ListTile(
                    title: Text(l10n.safetyOverdueLabel),
                    subtitle: DropdownButton<int?>(
                      isExpanded: true,
                      value: _overdueMinutes,
                      onChanged: _prefsEditable ? (v) => _setOverdueMinutes(v) : null,
                      items: [
                        DropdownMenuItem<int?>(
                          value: null,
                          child: Text(l10n.safetyOverdueOff),
                        ),
                        for (final minutes in _overdueChoices)
                          DropdownMenuItem<int?>(
                            value: minutes,
                            child: Text(l10n.safetyOverdueMinutesOption(minutes)),
                          ),
                      ],
                    ),
                  ),
                  ListRow.toggle(
                    title: l10n.safetyAutoLiveShareTitle,
                    subtitle: _safetyAudienceEnabled
                        ? l10n.safetyAutoLiveShareSafetySubtitle
                        : l10n.safetyAutoLiveShareSubtitle,
                    value: _autoLiveShare,
                    onChanged: _prefsEditable ? _setAutoLiveShare : null,
                  ),
                  if (_offRouteEnabled)
                    ListRow.toggle(
                      title: l10n.safetyOffRouteTitle,
                      subtitle: l10n.safetyOffRouteSubtitle,
                      value: _offRouteAlerts,
                      onChanged: _prefsEditable ? _setOffRouteAlerts : null,
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text(
                      l10n.safetyOverdueNote,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                ],
                if (_pendingFailed) ...[
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: SectionHeader.title(label: l10n.safetyIncomingTitle),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AppErrorState.inline(
                      message: l10n.safetyLoadFailed,
                      onRetry: _reload,
                    ),
                  ),
                ] else if (_pending.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: SectionHeader.title(label: l10n.safetyIncomingTitle),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      l10n.safetyIncomingIntro,
                      style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                  for (final req in _pending) ...[
                    ListTile(
                      title: Text(
                        l10n.safetyIncomingFrom(
                          req.ownerName.isEmpty
                              ? l10n.safetyUnknownRunner
                              : req.ownerName,
                        ),
                      ),
                    ),
                    // Offered only where the requester stored a number: an
                    // opt-in against no number consents to nothing, and the
                    // RPC forces it null anyway.
                    if (req.hasPhone)
                      CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _smsOptIn.contains(req.id),
                        onChanged: _respondingId != null
                            ? null
                            : (v) => setState(() => v == true
                                ? _smsOptIn.add(req.id)
                                : _smsOptIn.remove(req.id)),
                        title: Text(l10n.safetyConfirmSmsLabel),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: OverflowBar(
                        alignment: MainAxisAlignment.end,
                        overflowAlignment: OverflowBarAlignment.end,
                        spacing: 4,
                        children: [
                          TextButton(
                            onPressed: _respondingId != null
                                ? null
                                : () => _decline(req),
                            child: Text(l10n.safetyDecline),
                          ),
                          FilledButton(
                            onPressed: _respondingId != null
                                ? null
                                : () => _confirm(req),
                            child: Text(l10n.safetyConfirm),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
                if (_contactOfFailed) ...[
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: SectionHeader.title(label: l10n.safetyContactOfTitle),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AppErrorState.inline(
                      message: l10n.safetyLoadFailed,
                      onRetry: _reload,
                    ),
                  ),
                ] else if (_contactOf.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: SectionHeader.title(label: l10n.safetyContactOfTitle),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      l10n.safetyContactOfIntro,
                      style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                  for (final rel in _contactOf) ...[
                    ActionListTile(
                      title: Text(
                        l10n.safetyContactOfFor(
                          (rel.ownerName == null || rel.ownerName!.isEmpty)
                              ? l10n.safetyUnknownRunner
                              : rel.ownerName!,
                        ),
                      ),
                      action: TextButton(
                        onPressed: _contactOfBusyId != null
                            ? null
                            : () => _withdrawContactOf(rel),
                        style: AppButtonStyles.danger(context),
                        child: Text(l10n.safetyContactOfWithdraw),
                      ),
                    ),
                    // Offered only where the runner stored a number: a
                    // consent against no number consents to nothing, and the
                    // RPC forces it null anyway.
                    if (rel.hasPhone)
                      SwitchListTile(
                        dense: true,
                        value: rel.isSmsOptedIn,
                        onChanged: _contactOfBusyId != null
                            ? null
                            : (v) => _setContactOfSms(rel, v),
                        title: Text(l10n.safetyContactOfSmsLabel),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text(
                          l10n.safetyContactOfNoPhone,
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ),
                  ],
                ],
              ],
            ),
    );
  }
}
