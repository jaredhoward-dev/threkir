import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';

import '../connected_apps.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../server_refresh.dart';
import 'confirm_destructive.dart';
import 'connected_app_access.dart';
import 'connected_app_level.dart';
import 'connected_app_run_notes.dart';
import 'top_banner.dart';

/// Settings → Integrations: the apps the runner let into their account, each
/// with Remove access. Removing one can't be undone from here (the app has to
/// sign in again), so it confirms. While the server has levels switched on, each
/// app also shows how much it may change, with a tap to choose, and a switch
/// for whether it may read run titles and notes. Web twin:
/// `ConnectedAppsCard.svelte`.
class ConnectedAppsSection extends StatefulWidget {
  const ConnectedAppsSection({super.key, required this.api});

  final ConnectedAppsApi api;

  @override
  State<ConnectedAppsSection> createState() => _ConnectedAppsSectionState();
}

class _ConnectedAppsSectionState extends State<ConnectedAppsSection> {
  bool _loading = true;
  bool _failed = false;
  List<ConnectedGrant> _grants = const [];

  /// The name of the app being removed, or whose level is being set.
  String? _removing;

  /// Null while the levels are switched off or not read yet: nothing about
  /// them is drawn.
  Map<String, ConnectorAccess>? _levels;
  bool _levelsFailed = false;

  /// Counts level reads and changes, so a read that a later one overtook
  /// cannot put an old level back.
  int _levelsRound = 0;
  String? _settingLevel;

  /// Null while reading run titles and notes is switched off or not read
  /// yet: nothing about it is drawn, unless [_runNotesFailed].
  Map<String, bool>? _runNotes;
  bool _runNotesFailed = false;
  int _runNotesRound = 0;
  String? _settingRunNotes;

  bool get _busy =>
      _removing != null || _settingLevel != null || _settingRunNotes != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final grants = await widget.api.list();
      if (!mounted) return;
      setState(() => _grants = grants);
      if (grants.isNotEmpty) {
        unawaited(_loadLevels());
        unawaited(_loadRunNotes());
      }
    } catch (e) {
      debugPrint('connected apps: load failed: $e');
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Apart from the list, so a failure here never hides an app or its Remove
  /// access.
  Future<void> _loadLevels() async {
    final round = ++_levelsRound;
    setState(() => _levelsFailed = false);
    try {
      final levels = await widget.api.levels();
      if (mounted && round == _levelsRound) setState(() => _levels = levels);
    } on ConnectorLevelsUnavailable {
      if (mounted && round == _levelsRound) setState(() => _levels = null);
    } catch (e) {
      debugPrint('connected apps: levels load failed: $e');
      if (mounted && round == _levelsRound) {
        setState(() => _levelsFailed = _levels == null);
      }
    }
  }

  /// Apart from the list and the levels, so a failure here hides neither.
  Future<void> _loadRunNotes() async {
    final round = ++_runNotesRound;
    setState(() => _runNotesFailed = false);
    try {
      final notes = await widget.api.runNotes();
      if (mounted && round == _runNotesRound) setState(() => _runNotes = notes);
    } on ConnectorRunNotesOff {
      if (mounted && round == _runNotesRound) setState(() => _runNotes = null);
    } catch (e) {
      debugPrint('connected apps: run notes load failed: $e');
      if (mounted && round == _runNotesRound) {
        setState(() => _runNotesFailed = _runNotes == null);
      }
    }
  }

  /// Runs [call] for every connection behind a row at once, so one that fails
  /// or stalls never keeps the others from being lowered or removed. Returns
  /// the answers by client id, and the first error.
  Future<(Map<String, T>, Object?)> _onEach<T>(
    ConnectedApp app,
    Future<T> Function(String clientId) call,
  ) async {
    final done = <String, T>{};
    Object? error;
    await Future.wait([
      for (final id in app.clientIds)
        () async {
          try {
            done[id] = await call(id);
          } catch (e) {
            debugPrint('connected apps: change failed: $e');
            error ??= e;
          }
        }(),
    ]);
    return (done, error);
  }

  Future<void> _chooseLevel(ConnectedApp app) async {
    final access = appLevel(_levels ?? const {}, app.clientIds);
    final current = access?.level;
    final chosen = await showConnectedAppLevelSheet(
      context,
      appName: app.name,
      current: current,
      canEdit: access?.canEdit ?? false,
    );
    if (chosen == null || chosen == current || !mounted || _busy) return;
    if (chosen == ConnectorLevel.edit) {
      final ok = await confirmConnectedAppEdit(context, appName: app.name);
      if (!ok || !mounted || _busy) return;
    }
    final l10n = AppLocalizations.of(context);
    _levelsRound++;
    setState(() => _settingLevel = app.name);
    final (now, error) = await _onEach(
      app,
      (id) => widget.api.setLevel(id, chosen),
    );
    if (!mounted) return;
    setState(() {
      _settingLevel = null;
      _levels = {
        ...?_levels,
        for (final MapEntry(key: id, value: level) in now.entries)
          id: ConnectorAccess(
            level: level,
            canEdit: _levels?[id]?.canEdit ?? false,
            olderPage: _levels?[id]?.olderPage ?? false,
          ),
      };
    });
    final answers = now.values.toSet();
    final settled = error == null && answers.length == 1 ? answers.single : null;
    showTopBanner(
      context,
      settled != null
          ? l10n.connectedAppsLevelSaved(
              app.name,
              connectorLevelLabel(l10n, settled),
            )
          : answers.contains(chosen)
          ? l10n.connectedAppsLevelPartial(app.name)
          : error is ConnectorReconnectRequired
          ? l10n.connectedAppsLevelReconnect(app.name)
          : l10n.connectedAppsLevelFailed,
    );
    // A timed-out call may still have been applied, so ask what holds now.
    if (settled == null) unawaited(_loadLevels());
  }

  /// The switch moves only once the server has taken the change.
  Future<void> _setRunNotes(ConnectedApp app, bool allowed) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    _runNotesRound++;
    setState(() => _settingRunNotes = app.name);
    final (done, error) = await _onEach(app, (id) async {
      await widget.api.setRunNotes(id, allowed);
      return allowed;
    });
    if (!mounted) return;
    setState(() {
      _settingRunNotes = null;
      _runNotes = {...?_runNotes, ...done};
    });
    showTopBanner(
      context,
      error != null
          ? done.isEmpty
                ? l10n.connectedAppsLevelFailed
                : l10n.connectedAppsLevelPartial(app.name)
          : allowed
          ? l10n.connectedAppsRunNotesOn(app.name)
          : l10n.connectedAppsRunNotesOff(app.name),
    );
    // A timed-out call may still have been applied, so ask what holds now.
    if (error != null) unawaited(_loadRunNotes());
  }

  Future<void> _remove(ConnectedApp app) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.connectedAppsRevokeTitle(app.name),
      body: l10n.connectedAppsRevokeMessage(app.name),
      confirmLabel: l10n.connectedAppsRevoke,
    );
    if (!ok || !mounted || _busy) return;
    setState(() => _removing = app.name);
    final (gone, error) = await _onEach(app, widget.api.revoke);
    if (gone.isNotEmpty) unawaited(refreshAfterServerChange());
    if (!mounted) return;
    setState(() {
      _removing = null;
      _grants = [
        for (final g in _grants)
          if (!gone.containsKey(g.clientId)) g,
      ];
    });
    showTopBanner(
      context,
      error == null
          ? l10n.connectedAppsRevoked(app.name)
          : gone.isEmpty
          ? l10n.connectedAppsRevokeFailed
          : l10n.connectedAppsRevokePartial(app.name),
    );
    if (error != null) unawaited(_reread());
  }

  /// Asks which apps are still connected after a removal that may have been
  /// applied although it failed here. What is on screen stays if this fails.
  Future<void> _reread() async {
    try {
      final grants = await widget.api.list();
      if (mounted && !_busy) setState(() => _grants = grants);
    } catch (e) {
      debugPrint('connected apps: reread failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final apps = groupConnectedApps(_grants);
    final rows = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(
          l10n.connectedAppsDescription,
          style: theme.textTheme.bodySmall,
        ),
      ),
    ];
    if (_loading) {
      rows.add(
        ListTile(
          key: const ValueKey('connected-apps-loading'),
          title: Text(l10n.connectedAppsLoading),
        ),
      );
    } else if (_failed) {
      rows.add(
        _ActionRow(
          key: const ValueKey('connected-apps-load-error'),
          title: Text(l10n.connectedAppsLoadFailed),
          action: TextButton(
            onPressed: _load,
            child: Text(l10n.connectedAppsRetry),
          ),
        ),
      );
    } else if (apps.isEmpty) {
      rows.add(
        ListTile(
          key: const ValueKey('connected-apps-empty'),
          title: Text(l10n.connectedAppsEmpty),
        ),
      );
    } else {
      for (final app in apps) {
        final granted = app.latestGrantedAt;
        final id = app.clientIds.first;
        rows.add(
          _ActionRow(
            key: ValueKey('connected-app-$id'),
            leading: const Icon(Icons.extension_outlined),
            title: Text(app.name),
            subtitle: granted == null && app.clientIds.length == 1
                ? null
                : Text(
                    [
                      if (granted != null)
                        l10n.connectedAppsGrantedOn(
                          formatDateMed(granted, tag),
                        ),
                      if (app.clientIds.length > 1)
                        l10n.connectedAppsConnections(app.clientIds.length),
                    ].join('\n'),
                  ),
            action: TextButton(
              key: ValueKey('connected-app-revoke-$id'),
              onPressed: _busy ? null : () => _remove(app),
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              child: Text(l10n.connectedAppsRevoke),
            ),
          ),
        );
        if (_levels case final levels?) {
          rows.add(
            ConnectedAppLevelTile(
              app: app,
              access: appLevel(levels, app.clientIds),
              saving: _settingLevel == app.name,
              onTap: _busy ? null : () => _chooseLevel(app),
            ),
          );
        }
        final notes = _runNotes;
        if (notes != null || _runNotesFailed) {
          rows.add(
            ConnectedAppRunNotesTile(
              app: app,
              notes: notes == null ? null : appRunNotes(notes, app.clientIds),
              saving: _settingRunNotes == app.name,
              onChanged: _busy ? null : (v) => _setRunNotes(app, v),
            ),
          );
        }
      }
      if (_runNotesFailed) {
        rows.add(
          _ActionRow(
            key: const ValueKey('connected-apps-run-notes-error'),
            title: Text(l10n.connectedAppsRunNotesLoadFailed),
            action: TextButton(
              onPressed: _loadRunNotes,
              child: Text(l10n.connectedAppsRetry),
            ),
          ),
        );
      }
      if (_levelsFailed) {
        rows.add(
          _ActionRow(
            key: const ValueKey('connected-apps-levels-error'),
            title: Text(l10n.connectedAppsLevelsLoadFailed),
            action: TextButton(
              onPressed: _loadLevels,
              child: Text(l10n.connectedAppsRetry),
            ),
          ),
        );
      }
      rows.add(const ConnectedAppAccess());
    }
    return Column(
      key: const ValueKey('connected-apps-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

/// A row with its button at the end, or under the text at a large text size,
/// where a button beside it would leave the text no width at all.
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    required this.action,
  });

  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final tile = ListTile(
      leading: leading,
      title: title,
      subtitle: subtitle,
      trailing: stacked ? null : action,
    );
    if (!stacked) return tile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tile,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: action,
          ),
        ),
      ],
    );
  }
}
