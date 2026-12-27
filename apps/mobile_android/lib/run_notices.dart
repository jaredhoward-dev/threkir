import 'package:flutter/widgets.dart';

import 'auth_stream_error.dart' show appNavigatorKey;
import 'l10n/gen/app_localizations.dart';
import 'local_run_store.dart';
import 'run_notice_log.dart';
import 'strava_import_service.dart';
import 'widgets/top_banner.dart';

/// Says, once and in one banner, what a sync did with [owner]'s runs that they
/// have not been told: the ones that are back because they could not be
/// deleted, and the ones left out because they were. A Strava import says its own
/// while its card is up. While the app is not in front they wait (decisions
/// § 3402).
Future<void> showRunNotices(LocalRunStore store, String owner) async {
  Set<String> waiting(RunNotice notice) => store.noticesOf(notice, owner);
  final kinds = [RunNotice.back, RunNotice.inUse, RunNotice.leftOut];
  const strava = RunNotice.leftOutOfStrava;
  if (waiting(strava).isNotEmpty &&
      !await StravaImportService.of(store).hasCard()) {
    kinds.add(strava);
  }
  if (kinds.every((k) => waiting(k).isEmpty)) return;
  // The background task's deletes, which this store may not have read yet.
  await store.syncDeletes();

  final state = WidgetsBinding.instance.lifecycleState;
  if (state != null && state != AppLifecycleState.resumed) return;
  if (store.currentUserIdProvider?.call() != owner) return;
  final context = appNavigatorKey.currentContext;
  if (context == null || !context.mounted) return;

  // One the runner has asked to delete again, or that is gone since, is not
  // back.
  final pending = store.pendingRemoteDeletesForUser(owner);
  final [back, inUse, ...left] = [
    for (final k in kinds) waiting(k).difference(pending),
  ];
  final leftOut = {for (final ids in left) ...ids};
  bool here(String id) => store.hasRun(id);
  final backHere = back.where(here).toList();
  final inUseHere = inUse.where(here).length;

  final l10n = AppLocalizations.of(context);
  final said = [
    if (backHere.length == 1)
      l10n.recentlyDeletedNotDeleted(
          _title(store, backHere.single) ?? l10n.recentlyDeletedKindRun)
    else if (backHere.isNotEmpty)
      l10n.recentlyDeletedRunsNotDeleted(backHere.length),
    if (inUseHere > 0) l10n.recentlyDeletedRunsInUse(inUseHere),
    if (leftOut.isNotEmpty) l10n.recentlyDeletedRunsNotAdded(leftOut.length),
  ];
  if (said.isNotEmpty) {
    showTopBanner(context, said.join('\n'), duration: kTopBannerMaxDuration);
  }
  store
    ..clearNotices(RunNotice.back, back, owner)
    ..clearNotices(RunNotice.inUse, inUse, owner)
    ..clearNotices(RunNotice.leftOut, leftOut, owner);
  if (kinds.contains(strava)) store.clearNotices(strava, leftOut, owner);
}

String? _title(LocalRunStore store, String id) {
  final title =
      store.summaries.where((s) => s.id == id).firstOrNull?.title?.trim();
  return title == null || title.isEmpty ? null : title;
}
