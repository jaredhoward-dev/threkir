import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart' show PromptedField;

import '../l10n/gen/app_localizations.dart';
import 'char_limit_counter.dart';

/// "Flag this time" on a park course board entry (issue #1455, decisions
/// § 2634). `flag_segment_effort` holds every rule; these decide whether a
/// row offers the action and whether the note can be sent, so the button and
/// the RPC refuse the same things. Mirrors web `parks/flag_time.ts`.

/// `flag_segment_effort`'s bound on the note, after trimming.
const int kFlagNoteMax = 500;

/// Signed in, and not the viewer's own time.
bool canFlagEntry(String entryUserId, String? viewerId) =>
    viewerId != null && viewerId.isNotEmpty && viewerId != entryUserId;

final RegExp _edgeSpace = RegExp(r'^\s+|\s+$');

/// The note as the server stores it: trimmed with Postgres's `^\s+|\s+$`.
String trimFlagNote(String note) => note.replaceAll(_edgeSpace, '');

/// 1-500 characters after trimming, counted in code points like `length()`.
bool flagNoteValid(String note) {
  final chars = trimFlagNote(note).runes.length;
  return chars >= 1 && chars <= kFlagNoteMax;
}

/// Opens the confirm dialog. [submit] files the flag (the screen passes
/// `api.flagSegmentEffort`); returns true when a flag was sent.
Future<bool> showBoardFlagDialog(
  BuildContext context, {
  required String runnerName,
  required String timeLabel,
  required Future<void> Function(String note) submit,
}) async {
  final sent = await showDialog<bool>(
    context: context,
    builder: (_) => BoardFlagDialog(
      runnerName: runnerName,
      timeLabel: timeLabel,
      submit: submit,
    ),
  );
  return sent ?? false;
}

class BoardFlagDialog extends StatefulWidget {
  final String runnerName;
  final String timeLabel;
  final Future<void> Function(String note) submit;

  const BoardFlagDialog({
    super.key,
    required this.runnerName,
    required this.timeLabel,
    required this.submit,
  });

  @override
  State<BoardFlagDialog> createState() => _BoardFlagDialogState();
}

class _BoardFlagDialogState extends State<BoardFlagDialog> {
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
      debugPrint('board flag failed: $e');
      if (!mounted) return;
      setState(
        () => _error = switch (e.code) {
          '23505' => l10n.boardFlagErrorAlreadyFlagged,
          'P0002' => l10n.boardFlagErrorGone,
          _ => l10n.boardFlagErrorFailed,
        },
      );
    } catch (e) {
      debugPrint('board flag failed: $e');
      if (mounted) setState(() => _error = l10n.boardFlagErrorFailed);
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
    // A flag in flight keeps the dialog up: dismissing it then would drop
    // the answer, a failure included, where nobody can see it.
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(l10n.boardFlagTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.runnerName} · ${widget.timeLabel}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            Text(l10n.boardFlagBody, style: muted),
            const SizedBox(height: 8),
            Text(
              l10n.boardFlagReason,
              style: muted?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            PromptedField(
              prompt: l10n.boardFlagNoteLabel,
              field: TextField(
                key: const Key('board-flag-note'),
                controller: _noteCtl,
                buildCounter: charLimitCounter(_noteCtl, kFlagNoteMax),
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            if (_error != null)
              Text(
                _error!,
                key: const Key('board-flag-error'),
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
            key: const Key('board-flag-submit'),
            onPressed: !_busy && flagNoteValid(_noteCtl.text) ? _send : null,
            child: Text(l10n.boardFlagSubmit),
          ),
        ],
      ),
    );
  }
}
