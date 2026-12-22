import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'backend_timeout.dart';
import 'local_run_store.dart';

/// Delete [ids] from the account and from this phone: the one path run detail
/// and History's bulk delete share.
///
/// The server is asked for as long as [timeout] allows, and the runner can do
/// other things meanwhile. So what happens on the phone is decided afterwards,
/// inside the store ([LocalRunStore.finishDelete]): a run the runner has since
/// chosen to keep is left alone, one the server could not be asked about is
/// queued, the rest go. After one request times out the others are queued
/// without a wait each.
///
/// A run deleted elsewhere is only on this phone, unless it was restored or
/// kept on another device since; the server is asked which. Back there, it is
/// deleted like any other. Not there, or no answer, only the copy here goes.
///
/// [shown] is the run a screen already holds, for one the store does not.
Future<RunDeletionOutcome> deleteRunsEverywhere(
  ApiClient? api,
  LocalRunStore store,
  Iterable<String> ids, {
  Run? shown,
  Duration timeout = kBackendLoadTimeout,
}) async {
  final wanted = ids.toSet();
  final since = store.keepMark;
  final owner = api?.userId;
  final failed = <String>{};
  var back = const <String>{};
  if (api != null && owner != null) {
    final parked = {
      for (final id in wanted)
        if (store.blockedReason(id) == RunPushBlockReason.deletedElsewhere) id,
    };
    if (parked.isNotEmpty) {
      try {
        final owners = await api.fetchRunOwners(parked).timeout(timeout);
        back = {
          for (final id in parked)
            if (owners[id] == owner) id,
        };
      } catch (e) {
        debugPrint('delete: could not ask for runs deleted elsewhere: $e');
      }
    }
    var answering = true;
    for (final id in wanted) {
      if (parked.contains(id) && !back.contains(id)) continue;
      if (store.keptSince(id, since)) continue;
      if (!answering) {
        failed.add(id);
        continue;
      }
      final run =
          await store.runById(id) ?? (shown?.id == id ? shown : null);
      if (run == null) continue;
      try {
        await store
            .trackRemoteDelete(id, api.deleteRun(run))
            .timeout(timeout);
      } catch (e) {
        debugPrint('delete: $id not deleted from the account: $e');
        failed.add(id);
        if (e is TimeoutException) answering = false;
      }
    }
  }
  return store.finishDelete(wanted,
      since: since, failed: failed, onServer: back, ownerUserId: owner);
}
