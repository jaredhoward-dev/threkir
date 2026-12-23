import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'backend_timeout.dart';
import 'local_run_store.dart';
import 'run_delete_log.dart';

/// Send one queued delete ([LocalRunStore.sendDelete]). The screens and the
/// sync's drain both go through here.
Future<bool> sendRunDelete(
  ApiClient api,
  LocalRunStore store,
  String id, {
  bool Function()? dropNow,
}) =>
    store.sendDelete(
      id,
      (stillWanted) => api.deleteRunById(id, stillWanted: stillWanted),
      user: api.userId,
      answered: _answered,
      dropNow: dropNow,
    );

/// Whether [e] is the server saying no. A gateway giving up (5xx) is not: what
/// it stopped waiting for may still be carried out.
bool _answered(Object e) =>
    e is RunDeleteRefusedException ||
    e is PostgrestException && !RegExp(r'^5\d\d$').hasMatch(e.code ?? '500');

/// What [deleteRunsEverywhere] did with each run: gone, waiting for the server,
/// or kept by the runner meanwhile.
typedef RunDeletionOutcome = ({
  Set<String> deleted,
  Set<String> queued,
  Set<String> kept,
});

/// Delete [ids] from the account and from this phone: the one path run detail
/// and History's bulk delete share.
///
/// All of them are written down as asked for before anything is sent, so none
/// is uploaded again meanwhile and none is forgotten when the app is killed or
/// the runner signs out part way: what is not done stays queued. Each request
/// is given [timeout] of the caller's patience. After one runs out the rest are
/// left to the sync, which is told, and the slow one settles itself
/// ([LocalRunStore.sendDelete]).
///
/// A run deleted elsewhere is only on this phone, unless it was restored or
/// kept on another device since; the server is asked which. Back there, it is
/// deleted like any other. Not there, or no answer, only the copy here goes.
///
/// Signed out, only the copy here goes, but a delete an account is still owed
/// stays queued for it. Throws when the deletes cannot be written down; then
/// nothing was deleted.
Future<RunDeletionOutcome> deleteRunsEverywhere(
  ApiClient? api,
  LocalRunStore store,
  Iterable<String> ids, {
  Duration timeout = kBackendLoadTimeout,
}) async {
  final wanted = ids.toSet();
  final owner = api?.userId;
  await store.markManyPendingRemoteDelete(wanted, ownerUserId: owner);
  var over = false;
  if (api == null || owner == null) {
    store.settleDeletes(wanted, null);
  } else {
    final parked = {
      for (final id in wanted)
        if (store.blockedReason(id) == RunPushBlockReason.deletedElsewhere) id,
    };
    if (parked.isNotEmpty) {
      var owners = const <String, String>{};
      try {
        owners = await api.fetchRunOwners(parked).timeout(timeout);
      } catch (e) {
        debugPrint('delete: could not ask for runs deleted elsewhere: $e');
      }
      store.settleDeletes(parked.where((id) => owners[id] != owner), owner);
    }
    for (final id in wanted) {
      if (api.userId != owner) break;
      try {
        await sendRunDelete(api, store, id, dropNow: () => over)
            .timeout(timeout);
      } on TimeoutException {
        debugPrint('delete: no answer for $id, leaving the rest to the sync');
        store.deletesWaiting.fire();
        break;
      } catch (e) {
        debugPrint('delete: $id not deleted from the account: $e');
      }
    }
  }
  over = true;
  final states = store.deleteStates(wanted);
  await store.syncDeletes();
  Set<String> having(bool Function(RunDeleteState? s) test) => {
        for (final e in states.entries)
          if (test(e.value)) e.key,
      };
  return (
    deleted: having((s) => s == RunDeleteState.done),
    queued: having(
        (s) => s == RunDeleteState.asked || s == RunDeleteState.sent),
    kept: having((s) => s == null || s == RunDeleteState.kept),
  );
}
