import 'package:core_models/core_models.dart' show ActivityType;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show SheetScaffold, wrappingChoiceChip;

import '../activity_type_labels.dart';
import '../l10n/gen/app_localizations.dart';

/// Run, ride, walk or hike, chosen before a recording and when adding a past
/// one. The icon keeps the chip's leading slot while selected, so no check
/// takes its place.
class ActivityChips extends StatelessWidget {
  const ActivityChips({
    super.key,
    required this.selected,
    required this.onChanged,
    this.alignment = WrapAlignment.start,
  });

  final ActivityType selected;
  final ValueChanged<ActivityType> onChanged;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Wrap(
      spacing: 8,
      alignment: alignment,
      children: [
        for (final t in ActivityType.values)
          wrappingChoiceChip(
            leading: Icon(t.icon, size: 16),
            label: activityTypeLabel(l10n, t),
            selected: t == selected,
            onSelected: (_) => onChanged(t),
          ),
      ],
    );
  }
}

/// The same choice as a list in a sheet, for the Run page's one activity
/// chip. Resolves the picked type, or null when the sheet is closed.
Future<ActivityType?> pickActivity(
  BuildContext context, {
  required ActivityType selected,
}) {
  return showModalBottomSheet<ActivityType>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      return SheetScaffold(
        padding: EdgeInsets.zero,
        title: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(l10n.runIdleActivityTitle),
        ),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final t in ActivityType.values)
              ListTile(
                key: ValueKey('run-idle-activity-${t.name}'),
                leading: Icon(t.icon),
                title: Text(activityTypeLabel(l10n, t)),
                selected: t == selected,
                trailing: t == selected ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(ctx).pop(t),
              ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}
