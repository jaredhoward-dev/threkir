import 'package:flutter/material.dart';

import '../connected_apps.dart';
import '../l10n/gen/app_localizations.dart';

/// Whether one app may read run titles and notes, under its row in Connected
/// apps. Off until the runner turns it on. When the choice could not be read
/// there is no switch at all, so it never reads as off.
class ConnectedAppRunNotesTile extends StatelessWidget {
  const ConnectedAppRunNotesTile({
    super.key,
    required this.app,
    required this.notes,
    required this.saving,
    required this.onChanged,
  });

  final ConnectedApp app;

  /// Null when the choice could not be read.
  final AppRunNotes? notes;
  final bool saving;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final key = ValueKey('connected-app-run-notes-${app.clientIds.first}');
    final title = Text(l10n.connectedAppsRunNotesTitle(app.name));
    final notes = this.notes;
    if (notes == null) {
      return ListTile(
        key: key,
        title: title,
        subtitle: Text(l10n.connectedAppsRunNotesUnavailable),
      );
    }
    return SwitchListTile(
      key: key,
      title: title,
      subtitle: Text(
        saving
            ? l10n.connectedAppsLevelSaving
            : notes.mixed
            ? l10n.connectedAppsRunNotesMixed(app.name)
            : l10n.connectedAppsRunNotesHint,
      ),
      value: notes.allowed,
      onChanged: onChanged,
    );
  }
}
