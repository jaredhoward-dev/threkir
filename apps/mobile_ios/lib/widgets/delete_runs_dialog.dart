import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';

import '../deleted_items.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_run_store.dart';
import 'confirm_destructive.dart';
import 'delete_item_dialog.dart';

/// What the runner answered: whether to skip Recently deleted, and whether a
/// restore was offered, which the delete then has to keep.
typedef RunDeleteAnswer = ({bool forGood, bool promised});

/// Asks before deleting [ids], one or many, and answers null when the runner
/// backs out. [confirmDeleteItem] for runs, which live in a store of their own
/// and are deleted in bulk (decisions § 3237).
Future<RunDeleteAnswer?> confirmDeleteRuns(
  BuildContext context, {
  required ApiClient? api,
  required LocalRunStore store,
  required Set<String> ids,
}) async {
  final l10n = AppLocalizations.of(context);
  final one = ids.length == 1;
  final title =
      one ? l10n.runDetailDeleteTitle : l10n.historyDeleteConfirmTitle(ids.length);
  final confirmLabel = one ? l10n.runDetailDelete : l10n.historyDelete;
  final elsewhere = ids.any(
      (id) => store.blockedReason(id) == RunPushBlockReason.deletedElsewhere);
  final neverSent = ids.where((id) => !store.isSynced(id)).length;
  final on = recentlyDeletedRunsSwitch.onFor(api?.userId);
  if (on == true && !elsewhere && neverSent < ids.length) {
    final choice = await askWhichDelete(
      context,
      title: title,
      body: [
        one ? l10n.recentlyDeletedChoice : l10n.recentlyDeletedChoiceMany,
        if (neverSent > 0) l10n.recentlyDeletedRunsNeverSent(neverSent),
      ].join('\n\n'),
      confirmLabel: confirmLabel,
    );
    if (choice == null) return null;
    final forGood = choice == DeleteChoice.forGood;
    return (forGood: forGood, promised: !forGood);
  }
  final String body;
  if (elsewhere) {
    body = one
        ? l10n.runDetailDeletedElsewhereDeleteBody
        : l10n.historyDeleteElsewhereBody;
  } else if (on == false || neverSent == ids.length || api?.userId == null) {
    body = one ? l10n.runDetailDeleteBody : l10n.historyDeleteConfirmBody;
  } else {
    body = one ? l10n.recentlyDeletedRunBody : l10n.recentlyDeletedRunsBody;
  }
  final ok = await confirmDestructive(
    context,
    title: title,
    body: body,
    confirmLabel: confirmLabel,
  );
  return ok ? (forGood: false, promised: false) : null;
}
