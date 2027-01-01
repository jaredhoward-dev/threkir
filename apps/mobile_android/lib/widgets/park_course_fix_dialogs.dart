import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart' show PromptedField;

import '../activity_type_labels.dart';
import '../l10n/gen/app_localizations.dart';
import 'board_flag_dialog.dart' show kFlagNoteMax, trimFlagNote;
import 'char_limit_counter.dart';
import 'run_park_course_attempts.dart' show kOnFootActivityTypes;

/// The two self-fixes run detail offers for a park course time that is off
/// the board (issue #1455, decisions § 2635). Mirrors web
/// `ParkCourseAppealDialog.svelte` and `ParkCourseActivityDialog.svelte`.

/// The appeal note is optional (decisions § 2669), at most [kFlagNoteMax]
/// characters after trimming, counted in code points as
/// `appeal_segment_effort` counts them. Mirrors `appealNoteValid` on web.
bool appealNoteValid(String note) =>
    trimFlagNote(note).runes.length <= kFlagNoteMax;

/// "Ask for a review" of the runner's own excluded or under-review time.
/// [submit] files it (`api.appealSegmentEffort`); returns true when sent.
Future<bool> showParkCourseAppealDialog(
  BuildContext context, {
  required String label,
  required Future<void> Function(String note) submit,
}) async {
  final sent = await showDialog<bool>(
    context: context,
    builder: (_) => ParkCourseAppealDialog(label: label, submit: submit),
  );
  return sent ?? false;
}

class ParkCourseAppealDialog extends StatefulWidget {
  /// "Lake Loop · 21:42", naming the time asked about.
  final String label;
  final Future<void> Function(String note) submit;

  const ParkCourseAppealDialog({
    super.key,
    required this.label,
    required this.submit,
  });

  @override
  State<ParkCourseAppealDialog> createState() => _ParkCourseAppealDialogState();
}

class _ParkCourseAppealDialogState extends State<ParkCourseAppealDialog> {
  final _noteCtl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _noteCtl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _noteCtl.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.submit(trimFlagNote(_noteCtl.text));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on PostgrestException catch (e) {
      debugPrint('park course appeal failed: $e');
      if (!mounted) return;
      setState(
        () => _error = switch (e.code) {
          '22023' when e.hint == 'appeal_reviewed' =>
            l10n.runDetailParkCourseAppealErrorReviewed,
          '23505' => l10n.runDetailParkCourseAppealErrorAlready,
          'P0002' || '22023' => l10n.runDetailParkCourseAppealErrorGone,
          _ => l10n.runDetailParkCourseAppealErrorFailed,
        },
      );
    } catch (e) {
      debugPrint('park course appeal failed: $e');
      if (mounted) {
        setState(() => _error = l10n.runDetailParkCourseAppealErrorFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // An appeal in flight keeps the dialog up, so its answer is seen.
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(l10n.runDetailParkCourseAppealTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.label, style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Text(l10n.runDetailParkCourseAppealBody, style: muted),
            const SizedBox(height: 12),
            PromptedField(
              prompt: l10n.runDetailParkCourseAppealNoteLabel,
              field: TextField(
                key: const Key('park-course-appeal-note'),
                controller: _noteCtl,
                buildCounter: charLimitCounter(_noteCtl, kFlagNoteMax),
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                  helperText: l10n.runDetailParkCourseAppealNoteOptional,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                key: const Key('park-course-appeal-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: Text(l10n.reportCancel),
          ),
          FilledButton(
            key: const Key('park-course-appeal-submit'),
            onPressed: !_busy && appealNoteValid(_noteCtl.text) ? _send : null,
            child: Text(l10n.runDetailParkCourseAppealSubmit),
          ),
        ],
      ),
    );
  }
}

/// Pick the on-foot activity type to change the run to; null when cancelled.
Future<String?> showParkCourseActivityDialog(BuildContext context) =>
    showDialog<String>(
      context: context,
      builder: (_) => const ParkCourseActivityDialog(),
    );

class ParkCourseActivityDialog extends StatefulWidget {
  const ParkCourseActivityDialog({super.key});

  @override
  State<ParkCourseActivityDialog> createState() =>
      _ParkCourseActivityDialogState();
}

class _ParkCourseActivityDialogState extends State<ParkCourseActivityDialog> {
  String _choice = kOnFootActivityTypes.first;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.runDetailParkCourseActivityTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.runDetailParkCourseActivityBody,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          RadioGroup<String>(
            groupValue: _choice,
            onChanged: (v) => setState(() => _choice = v ?? _choice),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final type in kOnFootActivityTypes)
                  RadioListTile<String>(
                    key: ValueKey('park-course-activity-$type'),
                    value: type,
                    contentPadding: EdgeInsets.zero,
                    secondary: Icon(ActivityType.fromName(type).icon),
                    title: Text(activityTypeLabelFor(l10n, type)),
                  ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.reportCancel),
        ),
        FilledButton(
          key: const Key('park-course-activity-submit'),
          onPressed: () => Navigator.of(context).pop(_choice),
          child: Text(l10n.runDetailParkCourseActivitySubmit),
        ),
      ],
    );
  }
}
