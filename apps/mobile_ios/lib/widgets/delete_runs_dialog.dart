import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';

import '../deleted_items.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_run_store.dart';
import 'confirm_destructive.dart';
import 'delete_item_dialog.dart';

/// Asks before deleting [ids], one or many, and answers what the runner was
/// told, which the delete then has to keep to, or null when they back out.
/// [confirmDeleteItem] for runs, which live in a store of their own and are
/// deleted in bulk (decisions § 3237).
Future<DeletePromise?> confirmDeleteRuns(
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
    return choice?.promise;
  }
  var promise = DeletePromise.none;
  final String body;
  if (elsewhere) {
    // Said of many runs, "This cannot be undone" covers those not deleted yet.
    if (!one) promise = DeletePromise.forGood;
    body = one
        ? l10n.runDetailDeletedElsewhereDeleteBody
        : l10n.historyDeleteElsewhereBody;
  } else if (on == false || neverSent == ids.length || api?.userId == null) {
    promise = DeletePromise.forGood;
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
  return ok ? promise : null;
}
