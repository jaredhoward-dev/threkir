import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';

import 'local_run_store.dart';

/// The account's runs could not be read, so there is nothing honest to write:
/// a file of the runs this phone happens to hold looks the same as a whole one.
class AccountRunsUnread implements Exception {
  const AccountRunsUnread(this.cause);
  final Object cause;
  @override
  String toString() => 'AccountRunsUnread: $cause';
}

/// Every run the CSV owes the runner, as raw `runs` rows.
///
/// Signed in, that is the account read whole from the server, with the runs
/// only this phone holds (waiting to sync, imported and still queued, or
/// refused by the server) laid over it. Never `LocalRunStore.runs`: that is a
/// window of the newest 200, which is how the file once came out short without
/// saying so. Signed out, it is the phone's whole history.
Future<List<Map<String, dynamic>>> runRowsForCsv({
  required ApiClient? api,
  required LocalRunStore store,
}) async {
  if (api == null || api.userId == null) {
    return [for (final r in store.summaryRuns) _rowOf(r)];
  }
  final List<Map<String, dynamic>> server;
  try {
    server = await api.fetchRunRowsRaw();
  } catch (e) {
    throw AccountRunsUnread(e);
  }
  final local = {
    for (final r in store.unsyncedRuns) r.id: r,
    for (final r in store.runsHeldByDelete)
      if (store.keptFromDelete(r.id)) r.id: r,
    for (final r in store.summaryRuns)
      if (store.blockedRuns.containsKey(r.id) || store.isQueuedImport(r.id))
        r.id: r,
  };
  final deleted = store.pendingRemoteDeleteIds;
  return [
    for (final row in server)
      if (!local.containsKey(row['id']) && !deleted.contains(row['id'])) row,
    for (final r in local.values) _rowOf(r),
  ];
}

Map<String, dynamic> _rowOf(Run run) => runRowFromRun(run, userId: '').toJson();
