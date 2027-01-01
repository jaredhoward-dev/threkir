import 'package:flutter/material.dart';

import '../l10n/gen/app_localizations.dart';
import 'destructive_alert_dialog.dart';

/// Confirm an action that destroys data, or a relationship the user cannot
/// restore on their own — delete, remove, clear, erase, discard, revoke,
/// unlink, forget, disconnect, deny, or leave. Resolves `true` only on explicit confirmation;
/// cancel and barrier dismiss both resolve `false`.
///
/// Not for merely consequential actions that the same user can undo from the
/// same surface (un-archiving a conversation,
/// replacing an active plan) — a confirm that fires on the recoverable and the
/// irreversible alike teaches the user to dismiss it without reading.
///
/// [confirmLabel] must name the consequence ("Delete", "Leave"), never agree
/// with the question ("OK", "Yes"): the error colour is a second signal that a
/// colour-blind reader may not receive, so the verb has to carry the meaning
/// on its own. Cancel comes first, in the ordinary text colour
/// ([DestructiveAlertDialog]), so the safe action sits where a reflex tap lands.
///
/// With [untilClosed] it resolves once the dialog has faded out. Until then the
/// page under it is hidden from a screen reader, so focus cannot be moved there.
Future<bool> confirmDestructive(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? body,
  String? cancelLabel,
  Key? confirmKey,
  bool untilClosed = false,
}) async {
  final l10n = AppLocalizations.of(context);
  ModalRoute<Object?>? dialog;
  final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          dialog = ModalRoute.of(ctx);
          return DestructiveAlertDialog(
            // A long body at a large text size outgrows a small phone.
            scrollable: true,
            title: Text(title),
            content: body == null ? null : Text(body),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(cancelLabel ?? l10n.commonCancel),
              ),
              TextButton(
                key: confirmKey,
                onPressed: () => Navigator.pop(ctx, true),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(ctx).colorScheme.error,
                ),
                child: Text(confirmLabel),
              ),
            ],
          );
        },
      ) ??
      false;
  if (untilClosed) await dialog?.completed;
  return ok;
}
