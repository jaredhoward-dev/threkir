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
import 'top_banner.dart';

/// Settings → Integrations: the apps the runner let into their account, each
/// with Remove access. Removing one can't be undone from here (the app has to
/// sign in again), so it confirms. While the server has levels switched on, each
/// app also shows how much it may change, with a tap to choose. Web twin:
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
  List<ConnectedApp> _apps = const [];
  String? _removing;

  /// Null while the levels are switched off or not read yet: nothing about
  /// them is drawn.
  Map<String, ConnectorAccess>? _levels;
  bool _levelsFailed = false;

  /// Counts level reads and changes, so a read that a later one overtook
  /// cannot put an old level back.
  int _levelsRound = 0;
  String? _settingLevel;

  bool get _busy => _removing != null || _settingLevel != null;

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
      final apps = await widget.api.list();
      if (!mounted) return;
      setState(() => _apps = apps);
      if (apps.isNotEmpty) unawaited(_loadLevels());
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

  Future<void> _chooseLevel(ConnectedApp app) async {
    final access = _levels?[app.clientId];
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
    setState(() => _settingLevel = app.clientId);
    try {
      final now = await widget.api.setLevel(app.clientId, chosen);
      if (!mounted) return;
      setState(
        () => _levels = {
          ...?_levels,
          app.clientId: ConnectorAccess(
            level: now,
            canEdit: access?.canEdit ?? false,
            olderPage: access?.olderPage ?? false,
          ),
        },
      );
      showTopBanner(
        context,
        now == null
            ? l10n.connectedAppsLevelFailed
            : l10n.connectedAppsLevelSaved(
                app.name,
                connectorLevelLabel(l10n, now),
              ),
      );
    } catch (e) {
      debugPrint('connected apps: level change failed: $e');
      if (!mounted) return;
      showTopBanner(
        context,
        e is ConnectorReconnectRequired
            ? l10n.connectedAppsLevelReconnect(app.name)
            : l10n.connectedAppsLevelFailed,
      );
      // A timed-out call may still have been applied, so ask what holds now.
      unawaited(_loadLevels());
    } finally {
      if (mounted) setState(() => _settingLevel = null);
    }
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
    setState(() => _removing = app.clientId);
    try {
      await widget.api.revoke(app.clientId);
      if (!mounted) return;
      setState(
        () => _apps = [
          for (final a in _apps)
            if (a.clientId != app.clientId) a,
        ],
      );
      showTopBanner(context, l10n.connectedAppsRevoked(app.name));
      unawaited(refreshAfterServerChange());
    } catch (e) {
      debugPrint('connected apps: remove failed: $e');
      if (mounted) showTopBanner(context, l10n.connectedAppsRevokeFailed);
    } finally {
      if (mounted) setState(() => _removing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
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
    } else if (_apps.isEmpty) {
      rows.add(
        ListTile(
          key: const ValueKey('connected-apps-empty'),
          title: Text(l10n.connectedAppsEmpty),
        ),
      );
    } else {
      for (final app in _apps) {
        final granted = app.grantedAt;
        rows.add(
          _ActionRow(
            key: ValueKey('connected-app-${app.clientId}'),
            leading: const Icon(Icons.extension_outlined),
            title: Text(app.name),
            subtitle: granted == null
                ? null
                : Text(
                    l10n.connectedAppsGrantedOn(formatDateMed(granted, tag)),
                  ),
            action: TextButton(
              key: ValueKey('connected-app-revoke-${app.clientId}'),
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
              access: levels[app.clientId],
              saving: _settingLevel == app.clientId,
              onTap: _busy ? null : () => _chooseLevel(app),
            ),
          );
        }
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
