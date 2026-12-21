import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';

import '../connected_apps.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../server_refresh.dart';
import 'confirm_destructive.dart';
import 'top_banner.dart';

/// Settings → Integrations: the apps the runner let into their account, each
/// with Remove access. Removing one can't be undone from here (the app has to
/// sign in again), so it confirms. Web twin: `ConnectedAppsCard.svelte`.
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
    } catch (e) {
      debugPrint('connected apps: load failed: $e');
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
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
    if (!ok || !mounted || _removing != null) return;
    setState(() => _removing = app.name);
    try {
      final (:revoked, :error) =
          await revokeConnectedAppGroup(widget.api, app.clientIds);
      if (!mounted) return;
      final left = [
        for (final id in app.clientIds)
          if (!revoked.contains(id)) id,
      ];
      setState(() => _apps = [
            for (final a in _apps)
              if (!identical(a, app))
                a
              else if (left.isNotEmpty)
                ConnectedApp(
                  name: a.name,
                  clientIds: left,
                  latestGrantedAt: a.latestGrantedAt,
                ),
          ]);
      if (revoked.isNotEmpty) unawaited(refreshAfterServerChange());
      if (error != null) {
        debugPrint('connected apps: remove failed: $error');
        showTopBanner(context, l10n.connectedAppsRevokeFailed);
      } else {
        showTopBanner(context, l10n.connectedAppsRevoked(app.name));
      }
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
        ListTile(
          key: const ValueKey('connected-apps-load-error'),
          title: Text(l10n.connectedAppsLoadFailed),
          trailing: TextButton(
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
        final granted = app.latestGrantedAt;
        rows.add(
          ListTile(
            key: ValueKey('connected-app-${app.name}'),
            leading: const Icon(Icons.extension_outlined),
            title: Text(app.name),
            subtitle: granted == null
                ? null
                : Text(
                    l10n.connectedAppsGrantedOn(formatDateMed(granted, tag)),
                  ),
            trailing: TextButton(
              key: ValueKey('connected-app-revoke-${app.name}'),
              onPressed: _removing == null ? () => _remove(app) : null,
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              child: Text(l10n.connectedAppsRevoke),
            ),
          ),
        );
      }
    }
    return Column(
      key: const ValueKey('connected-apps-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}
