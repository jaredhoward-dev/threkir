import 'package:core_models/core_models.dart' show ActivityType;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show SheetScaffold;

import '../activity_type_labels.dart';
import '../l10n/gen/app_localizations.dart';

/// Run, ride, walk or hike, chosen before a recording and when adding a past
/// one. The icon is the chip's avatar, so the chip lays the label out in the
/// width it has; an icon and label in a Row as the label overflowed the chip
/// by 27 dp at 2x on 320 dp (#1374 TO-6). Material's checkmark is off because
/// it would be drawn over that icon.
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
          ChoiceChip(
            showCheckmark: false,
            avatar: Icon(t.icon, size: 16),
            label: Text(activityTypeLabel(l10n, t)),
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
