import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show SheetScaffold;

import '../connected_apps.dart';
import '../l10n/gen/app_localizations.dart';

String connectorLevelLabel(AppLocalizations l10n, ConnectorLevel level) =>
    switch (level) {
      ConnectorLevel.read => l10n.connectedAppsLevelRead,
      ConnectorLevel.add => l10n.connectedAppsLevelAdd,
      ConnectorLevel.edit => l10n.connectedAppsLevelEdit,
    };

String _levelHint(AppLocalizations l10n, ConnectorLevel level) =>
    switch (level) {
      ConnectorLevel.read => l10n.connectedAppsLevelReadHint,
      ConnectorLevel.add => l10n.connectedAppsLevelAddHint,
      ConnectorLevel.edit => l10n.connectedAppsLevelEditHint,
    };

/// How much one app may change, under its row in Connected apps. An app the
/// server sent no level for, or one this build does not know, says so rather
/// than showing a level it may not have.
class ConnectedAppLevelTile extends StatelessWidget {
  const ConnectedAppLevelTile({
    super.key,
    required this.app,
    required this.access,
    required this.saving,
    required this.onTap,
  });

  final ConnectedApp app;
  final AppLevel? access;
  final bool saving;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final level = access?.level;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: ValueKey('connected-app-level-${app.clientIds.first}'),
          title: Text(l10n.connectedAppsLevelTitle(app.name)),
          subtitle: Text(
            saving
                ? l10n.connectedAppsLevelSaving
                : access?.mixed ?? false
                ? l10n.connectedAppsLevelMixed(app.name)
                : level == null
                ? l10n.connectedAppsLevelUnknown
                : connectorLevelLabel(l10n, level),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
        if (access?.olderPage ?? false)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              l10n.connectedAppsOlderPage(app.name),
              key: ValueKey('connected-app-older-page-${app.clientIds.first}'),
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

/// Resolves to the level tapped, or null when the sheet was closed without
/// a new one.
Future<ConnectorLevel?> showConnectedAppLevelSheet(
  BuildContext context, {
  required String appName,
  required ConnectorLevel? current,
  required bool canEdit,
}) => showModalBottomSheet<ConnectorLevel>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _LevelSheet(
    appName: appName,
    current: current,
    canEdit: canEdit,
  ),
);

class _LevelSheet extends StatelessWidget {
  const _LevelSheet({
    required this.appName,
    required this.current,
    required this.canEdit,
  });

  final String appName;
  final ConnectorLevel? current;

  /// False when the app was approved on a page that did not offer editing;
  /// the choice then says to connect it again.
  final bool canEdit;

  bool _offered(ConnectorLevel level) =>
      canEdit || level != ConnectorLevel.edit || level == current;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SheetScaffold(
      title: Text(l10n.connectedAppsLevelTitle(appName)),
      body: RadioGroup<ConnectorLevel>(
        groupValue: current,
        onChanged: (level) => Navigator.pop(context, level),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final level in ConnectorLevel.values)
              RadioListTile<ConnectorLevel>(
                key: ValueKey('connected-app-level-option-${level.name}'),
                value: level,
                // A tap on the level already in force closes the sheet too.
                toggleable: true,
                enabled: _offered(level),
                contentPadding: EdgeInsets.zero,
                title: Text(connectorLevelLabel(l10n, level)),
                subtitle: Text(
                  _offered(level)
                      ? _levelHint(l10n, level)
                      : l10n.connectedAppsLevelReconnect(appName),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Asked before an app is raised to Add, edit and delete, never on the way
/// down.
Future<bool> confirmConnectedAppEdit(
  BuildContext context, {
  required String appName,
}) async {
  final l10n = AppLocalizations.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(l10n.connectedAppsLevelEditConfirmTitle(appName)),
      content: Text(l10n.connectedAppsLevelEditConfirmBody(appName)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          key: const ValueKey('connected-app-level-edit-confirm'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l10n.connectedAppsLevelEditConfirm),
        ),
      ],
    ),
  );
  return ok ?? false;
}
