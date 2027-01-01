import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../deleted_items.dart';
import '../l10n/gen/app_localizations.dart';
import '../offline_sync_store.dart';
import 'confirm_destructive.dart';
import 'destructive_alert_dialog.dart';

/// What the runner answered, which is also what they were told.
enum DeleteChoice {
  unasked(DeletePromise.none),
  restorable(DeletePromise.restorable),
  permanent(DeletePromise.forGood),

  /// The second button, beside a delete that could be taken back.
  forGood(DeletePromise.forGood);

  const DeleteChoice(this.promise);
  final DeletePromise promise;
}

/// Asks before deleting an item Recently deleted can keep, and answers null
/// when the runner backs out. The mobile half of web's `DeleteItemDialog`.
///
/// It says what this phone knows. With the switch on and the item on the
/// server, both kinds of delete are offered. With it off, or for an item that
/// only this phone has, the delete is permanent and [permanentBody] says so.
/// Otherwise (no signal, or an upload with no answer yet) [unsureBody] promises
/// neither.
Future<DeleteChoice?> confirmDeleteItem(
  BuildContext context, {
  required ApiClient? api,
  required OfflineSyncStore store,
  required String id,
  required String title,
  required String permanentBody,
  required String unsureBody,
  required String confirmLabel,
}) async {
  final l10n = AppLocalizations.of(context);
  final on = recentlyDeletedSwitch.onFor(api?.userId);
  if (on == true && store.isOnServer(id)) {
    return askWhichDelete(context,
        title: title,
        body: l10n.recentlyDeletedChoice,
        confirmLabel: confirmLabel);
  }
  final permanent = on == false || store.isOnlyHere(id);
  final ok = await confirmDestructive(
    context,
    title: title,
    body: permanent ? permanentBody : unsureBody,
    confirmLabel: confirmLabel,
  );
  if (!ok) return null;
  return permanent ? DeleteChoice.permanent : DeleteChoice.unasked;
}

/// Offers both kinds of delete, for an item Recently deleted will keep.
Future<DeleteChoice?> askWhichDelete(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  bool untilClosed = false,
}) async {
  final l10n = AppLocalizations.of(context);
  ModalRoute<Object?>? dialog;
  final choice = await showDialog<DeleteChoice>(
    context: context,
    builder: (ctx) {
      dialog = ModalRoute.of(ctx);
      return DestructiveAlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, DeleteChoice.forGood),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text(l10n.recentlyDeletedForGood),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, DeleteChoice.restorable),
            style: TextButton.styleFrom(
              foregroundColor: AppSemanticColors.of(ctx).primaryText,
            ),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  // As confirmDestructive's: the caller moves focus once the dialog has gone.
  if (untilClosed) await dialog?.completed;
  return choice;
}

/// The confirmation in front of every "Delete for good".
Future<bool> confirmDeleteForGood(BuildContext context, String name) {
  final l10n = AppLocalizations.of(context);
  return confirmDestructive(
    context,
    title: l10n.recentlyDeletedConfirmTitle(name),
    body: l10n.recentlyDeletedConfirmBody,
    confirmLabel: l10n.recentlyDeletedForGood,
  );
}
