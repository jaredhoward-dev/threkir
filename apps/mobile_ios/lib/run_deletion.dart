import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'backend_timeout.dart';
import 'deleted_items.dart';
import 'local_run_store.dart';
import 'run_delete_log.dart';

/// Send one queued delete ([LocalRunStore.sendDelete]). The screens and the
/// sync's drain both go through here.
///
/// The run goes to Recently deleted, or is deleted at once, as the runner was
/// told ([DeletePromise]); a restore that cannot be kept throws
/// [DeleteNotKept] with the run left alone. [onTrashed] is told when it went
/// there (decisions § 3237).
Future<bool> sendRunDelete(
  ApiClient api,
  LocalRunStore store,
  String id, {
  bool Function()? dropNow,
  void Function()? onTrashed,
}) =>
    store.sendDelete(
      id,
      (stillWanted) async {
        if (!stillWanted()) throw const RunDeleteWithdrawnException();
        final user = api.userId;
        final move = await sendDelete(
          api,
          DeletedItemKind.run,
          id,
          promise: store.deletePromiseOf(id),
          permanently: () => api.deleteRunById(id, stillWanted: stillWanted),
          stillWanted: stillWanted,
        );
        if (move == TrashMove.moved) onTrashed?.call();
        if (move != TrashMove.notFound) return;
        // Already gone, or never uploaded, unless it can still be read: it was
        // restored meanwhile, or the session changed on the way.
        final still = await api.fetchRunOwners([id]);
        if (api.userId != user || still.containsKey(id)) {
          throw RunDeleteRefusedException(id);
        }
        if (!stillWanted()) throw const RunDeleteWithdrawnException();
        // A run whose map went up and whose row never did has only its files.
        await api.removeFilesWithoutRun([id]);
      },
      user: api.userId,
      answered: _answered,
      dropNow: dropNow,
    );

/// Whether [e] is the server saying no. A gateway giving up (5xx) is not: what
/// it stopped waiting for may still be carried out.
bool _answered(Object e) =>
    e is RunDeleteRefusedException ||
    e is DeleteNotKept ||
    e is PostgrestException && !RegExp(r'^5\d\d$').hasMatch(e.code ?? '500');

/// The account will not delete this run: it is still being recorded, or its
/// fundraiser has donations.
bool runDeleteInUse(Object e) => e is PostgrestException && e.code == '55006';

/// What [deleteRunsEverywhere] did with each run: gone, waiting for the server,
/// or kept by the runner meanwhile. [trashed] are the deleted ones that can be
/// restored, [inUse] the kept ones the account would not delete, and [off] the
/// kept ones to ask about again, because the promised restore is not there.
typedef RunDeletionOutcome = ({
  Set<String> deleted,
  Set<String> queued,
  Set<String> kept,
  Set<String> trashed,
  Set<String> inUse,
  Set<String> off,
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
/// [promise] is what the runner was told. If they were offered a restore and
/// that has been switched off since, nothing more is deleted and the rest come
/// back as `off`.
///
/// Signed out, only the copy here goes, but a delete an account is still owed
/// stays queued for it. Throws when the deletes cannot be written down; then
/// nothing was deleted.
Future<RunDeletionOutcome> deleteRunsEverywhere(
  ApiClient? api,
  LocalRunStore store,
  Iterable<String> ids, {
  Duration timeout = kBackendLoadTimeout,
  DeletePromise promise = DeletePromise.none,
}) async {
  // An import may have been given its account's id since the caller read it,
  // here or by the background task (decisions § 3415).
  await store.syncDeletes();
  final idOf = {for (final id in ids) id: store.currentRunId(id)};
  final wanted = idOf.values.toSet();
  final owner = api?.userId;
  await store.markManyPendingRemoteDelete(wanted,
      ownerUserId: owner, promise: promise);
  final trashed = <String>{};
  final inUse = <String>{};
  final off = <String>{};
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
        await sendRunDelete(api, store, id,
            dropNow: () => over,
            onTrashed: () => trashed.add(id)).timeout(timeout);
      } on DeleteNotKept {
        off.addAll(store
            .deleteStates(wanted)
            .entries
            .where((e) => e.value == RunDeleteState.asked)
            .map((e) => e.key));
        for (final left in off) {
          await store.clearPendingRemoteDelete(left);
        }
        break;
      } on TimeoutException {
        debugPrint('delete: no answer for $id, leaving the rest to the sync');
        store.deletesWaiting.fire();
        break;
      } catch (e) {
        debugPrint('delete: $id not deleted from the account: $e');
        if (!runDeleteInUse(e)) continue;
        // Left in the queue it would be refused on every sync.
        inUse.add(id);
        await store.clearPendingRemoteDelete(id);
      }
    }
  }
  over = true;
  final states = store.deleteStates(wanted);
  await store.syncDeletes();
  Set<String> asked(Set<String> among) => {
        for (final e in idOf.entries)
          if (among.contains(e.value)) e.key,
      };
  Set<String> having(bool Function(RunDeleteState? s) test) => asked({
        for (final e in states.entries)
          if (test(e.value)) e.key,
      });
  return (
    deleted: having((s) => s == RunDeleteState.done),
    queued: having(
        (s) => s == RunDeleteState.asked || s == RunDeleteState.sent),
    kept: having((s) => s == null || s == RunDeleteState.kept),
    trashed: asked(trashed),
    inUse: asked(inUse),
    off: asked(off),
  );
}
