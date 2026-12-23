import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';

import 'health_consent_gate.dart';
import 'local_run_store.dart';

/// Whether [drainImportQueue] got to the end of the queue. Runs it could not
/// send stay in the queue for the next drain.
enum ImportDrain { finished, stopped }

/// Runs read, sent and released at a time. Eight tracks upload at once.
const int _batchRuns = 16;

final Map<LocalRunStore, Future<ImportDrain>> _draining = {};

/// Upload the runs a bulk import left in [store]'s queue, a few at a time, so
/// a ten-year history never has more than [_batchRuns] tracks in memory.
///
/// One drain runs per store: the import screen's, the sync cycle's and a
/// resumed import's are the same one. Each run is added, never written over:
/// see `ApiClient.saveImportedRuns`. A lost connection ends the drain and
/// keeps the rest (decisions § 3019).
Future<ImportDrain> drainImportQueue(
  ApiClient api,
  LocalRunStore store, {
  bool Function()? stop,
}) =>
    _draining[store] ??= _drain(api, store, stop).whenComplete(() {
      // A block, not an arrow: `remove` returns this very future, and
      // `whenComplete` would wait for it.
      _draining.remove(store);
    });

Future<ImportDrain> _drain(
    ApiClient api, LocalRunStore store, bool Function()? stop) async {
  final held = <String>{};
  final seriesTried = <String>{};
  while (true) {
    if (api.userId == null || (stop?.call() ?? false)) {
      return ImportDrain.stopped;
    }
    await _sendHeartRate(api, store, seriesTried, stop);
    await store.syncDeletes();
    // A run queued for deletion goes with the delete, not up.
    final deleting = store.pendingRemoteDeletesForUser(api.userId);
    final batch = await store
        .loadQueuedImports(_batchRuns, except: {...held, ...deleting});
    if (batch.isEmpty) {
      return held.isEmpty ? ImportDrain.finished : ImportDrain.stopped;
    }
    final RunPushOutcome outcome;
    try {
      outcome = await api.saveImportedRuns(batch);
    } catch (e) {
      debugPrint('import queue: push failed, ${store.queuedImportCount} '
          'left: $e');
      return ImportDrain.stopped;
    }
    if (outcome.blocked.isNotEmpty) await store.markBlocked(outcome.blocked);
    held.addAll(outcome.retryable);
    await store.settleImports([
      for (final r in batch)
        if (!outcome.failedIds.contains(r.id) &&
            !outcome.alreadyStored.containsKey(r.id))
          r.id,
    ]);
    // The server's copy is the one to keep; the next refresh brings it here.
    if (outcome.alreadyStored.isNotEmpty) {
      await store.deleteMany(outcome.alreadyStored.keys);
    }
  }
}

/// Send the heart-rate series of imported runs that are on the server.
///
/// Sent only on a recorded yes to health data. No drops the series, as the
/// upload drops a run's own heart rate; an answer that cannot be read leaves
/// it on the phone for a later drain (decisions § 2514, § 3174). One that
/// fails is kept too, and never holds up a run.
///
/// The list, the answer and the drop belong to the account signed in at the
/// start. Once that changes nothing more is sent or dropped: the next
/// account's "no", or its missing row, says nothing about these files.
Future<void> _sendHeartRate(ApiClient api, LocalRunStore store,
    Set<String> tried, bool Function()? stop) async {
  final user = api.userId;
  if (user == null) return;
  bool over() => api.userId != user || (stop?.call() ?? false);
  try {
    final waiting = await store.importedHeartRateToSend();
    for (final id in waiting) {
      if (over()) return;
      if (!tried.add(id)) continue;
      final consented = await healthDataConsented(api);
      if (consented == null || over()) return;
      if (consented) {
        try {
          final bytes = await store.readImportedHeartRate(id);
          if (over()) return;
          if (bytes == null) continue;
          final outcome =
              await api.attachImportedHrSeries(runId: id, gzippedBytes: bytes);
          // Kept: a run deleted elsewhere takes its file with it once this
          // phone hears of the delete, and any other reason may pass.
          if (outcome == HrSeriesAttach.noRun) continue;
        } catch (e) {
          debugPrint('import queue: heart rate of $id not sent: $e');
          continue;
        }
      }
      if (api.userId != user) return;
      await store.dropImportedHeartRate(id);
    }
  } catch (e) {
    debugPrint('import queue: heart rate not sent: $e');
  }
}
