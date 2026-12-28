/// The in-flight snapshot of a guided gym session, kept on its draft
/// `gym_workouts` row under `gym_session_draft`. The wire shape and the rules
/// here are shared with web's `gym/gym_session_draft.ts`: a session left on
/// one platform is resumed on the other.
///
/// Resuming replays `results` by step position. `steps` is what those
/// positions mean: the session's own steps, so the replay never depends on the
/// routine as it is now, which may have been edited or deleted since
/// (decisions § 3161). Drafts saved before it existed have none and are
/// resumed only when [gymDraftFitsSteps] finds nothing would move.
library;

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart' show MetadataKeys;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:run_recorder/run_recorder.dart' show GymRunnerStep;

import 'backend_timeout.dart' show kUnfinishedSessionWait;
import 'gym_prs.dart';
import 'gym_routine.dart';
import 'local_gym_store.dart';
import 'local_routine_store.dart' show RoutineSyncState, StoredRoutine;
import 'offline_sync_store.dart'
    show AccountMark, SyncState, storedClockOrEpoch;

/// Does a `gym_workouts` row's metadata bag carry an in-flight guided session?
///
/// The marker's shape is a cross-platform contract, not a local convention:
/// the `gym_routine_history` RPC asks `jsonb_typeof(...) = 'object'` and web
/// asks `isJsonObject`, so anything that is not a JSON object under the key —
/// an array, a string, a JSON `null` — has to answer "not a draft" here too,
/// or a row the other rails count as performed reads as in-flight on this one
/// (decisions.md § 662). `metadata` is unconstrained jsonb and a row owner can
/// PATCH their own through PostgREST, so writer discipline is not the check.
bool hasGymSessionDraft(Object? metadata) => _draftOf(metadata) != null;

Map? _draftOf(Object? metadata) {
  if (metadata is! Map) return null;
  final snap = metadata[MetadataKeys.gymSessionDraft];
  return snap is Map ? snap : null;
}

List<Map<String, dynamic>> gymDraftStepsJson(List<GymRunnerStep> steps) => [
      for (final s in steps)
        {
          'exercise_name': s.exerciseName,
          'exercise_key': s.exerciseKey,
          'set_index': s.setIndex,
          'set_type': s.setType,
          'target_reps_min': s.targetRepsMin,
          'target_reps_max': s.targetRepsMax,
          'target_weight_kg': s.targetWeightKg,
          'target_percent_1rm': s.targetPercent1rm,
          'target_rpe': s.targetRpe,
          'rest_s': s.restS,
          'target_duration_s': s.targetDurationS,
          'target_distance_m': s.targetDistanceM,
          'superset_group': s.supersetGroup,
        },
    ];

/// How many sets a draft has logged, for the copy that names it. Mirrors web
/// `draftLoggedCount`.
int gymDraftLoggedCount(Object? metadata) {
  final results = _draftOf(metadata)?['results'];
  if (results is! List) return 0;
  return results
      .where((r) => r is Map && r['status'] == 'completed')
      .length;
}

/// Keep an unfinished session's logged sets as a plain workout: the draft
/// marker goes, and no adherence verdict is claimed, since it never ran to
/// completion.
///
/// [mark] is of [store], from when [draft] was read.
Future<void> saveGymDraftAsIs(
        LocalGymStore store, StoredGymWorkout draft, AccountMark mark) =>
    store.updateLocal(
      draft.id,
      from: (copy: draft.copy, stored: draft, mark: mark),
      metadata: {...(draft.row['metadata'] as Map? ?? const {})}
        ..remove(MetadataKeys.gymSessionDraft),
    );

num? _num(Object? v) => v is num && v.isFinite ? v : null;

/// The steps the session was started with, or null for a draft that carries
/// none it can be trusted on. All or nothing: one unusable step would shift
/// every result after it.
List<GymRunnerStep>? gymDraftSteps(Object? metadata) {
  final snap = _draftOf(metadata);
  final raw = snap?['steps'];
  if (raw is! List || raw.isEmpty) return null;
  final results = snap?['results'];
  if (results is List && results.length > raw.length) return null;
  final out = <GymRunnerStep>[];
  for (final r in raw) {
    if (r is! Map) return null;
    final name = r['exercise_name'];
    final key = r['exercise_key'];
    final setIndex = _num(r['set_index']);
    if (name is! String || key is! String || key.isEmpty || setIndex == null) {
      return null;
    }
    final setType = r['set_type'];
    out.add(GymRunnerStep(
      exerciseName: name,
      exerciseKey: key,
      setIndex: setIndex.toInt(),
      setType: setType is String ? setType : 'working',
      targetRepsMin: _num(r['target_reps_min'])?.toInt(),
      targetRepsMax: _num(r['target_reps_max'])?.toInt(),
      targetWeightKg: _num(r['target_weight_kg'])?.toDouble(),
      targetPercent1rm: _num(r['target_percent_1rm'])?.toDouble(),
      targetRpe: _num(r['target_rpe'])?.toDouble(),
      restS: _num(r['rest_s'])?.toInt(),
      targetDurationS: _num(r['target_duration_s'])?.toInt(),
      targetDistanceM: _num(r['target_distance_m'])?.toDouble(),
      supersetGroup: _num(r['superset_group'])?.toInt(),
    ));
  }
  return out;
}

/// Whether a draft with no steps of its own can be replayed onto the routine
/// as it is now without putting a logged set under another exercise.
///
/// The draft row's own sets say which exercise each completed step was: the
/// runner writes them in step order, leaving out a step with no value a set
/// row can hold. A distance alone leaves no row, so that step fits only while
/// the routine is untouched since the session started. A step that should have
/// a row and has none does not fit: web writes the snapshot before the sets,
/// so a failed second write leaves a result nothing vouches for. Sets past the
/// ones the snapshot covers (web's rewind leaves them) are ignored.
///
/// Twin of `draftFitsSteps` in apps/web/src/lib/gym/gym_session_draft.ts.
bool gymDraftFitsSteps(
  Object? metadata, {
  required List<Map<String, dynamic>> loggedSets,
  required List<String> stepKeys,
  required bool changedSinceStart,
}) {
  final results = _draftOf(metadata)?['results'];
  if (results is! List) return true;
  var logged = 0;
  for (var i = 0; i < results.length; i++) {
    final r = results[i];
    if (r is! Map) break;
    if (r['status'] != 'completed') continue;
    if (i >= stepKeys.length) return false;
    final hasRow = _num(r['reps']) != null ||
        _num(r['weight_kg']) != null ||
        _num(r['duration_s']) != null;
    if (!hasRow) {
      if (changedSinceStart) return false;
      continue;
    }
    if (logged >= loggedSets.length) return false;
    final name = loggedSets[logged++]['exercise_name'];
    if (normaliseExerciseName(name is String ? name : '') != stepKeys[i]) {
      return false;
    }
  }
  return true;
}

/// Whether the routine was saved after the session began. Two clocks are
/// compared (the server stamps an edit, the phone a start), and an unreadable
/// one counts as changed: the cost is a save-as-is that was not needed.
bool gymRoutineChangedSince(Object? routineModifiedAt, Object? sessionStartedAt) {
  final modified =
      routineModifiedAt is String ? DateTime.tryParse(routineModifiedAt) : null;
  final started =
      sessionStartedAt is String ? DateTime.tryParse(sessionStartedAt) : null;
  if (modified == null || started == null) return true;
  return modified.isAfter(started);
}

/// Why an unfinished session cannot be resumed.
enum GymDraftBlock {
  /// The routine no longer lines up with the sets already logged.
  routineChanged,

  /// The routine was deleted, or this account can no longer see it.
  routineGone,

  /// The routine is not on this phone and the server could not be asked. It may
  /// well still exist.
  routineUnread,
}

/// An unfinished session and what resuming it needs. `block` is null when it
/// can be resumed.
typedef GymDraftOffer = ({
  StoredGymWorkout draft,
  StoredRoutine routine,
  GymDraftBlock? block,
});

/// The routine the newest unfinished session in [workouts] cannot be resumed
/// without, or null when it carries its own steps or there is none.
String? gymDraftRoutineNeeded(List<StoredGymWorkout> workouts) {
  for (final w in workouts) {
    final meta = w.row['metadata'];
    if (!hasGymSessionDraft(meta)) continue;
    final rid = (meta as Map)[MetadataKeys.routineId];
    if (rid is! String) continue;
    return gymDraftSteps(meta) == null ? rid : null;
  }
  return null;
}

/// The newest unfinished session in [workouts] (newest first), of [routineId]
/// alone when given. One that carries its own steps resumes whatever happened
/// to the routine. One saved by an older app needs the routine to replay onto.
/// When [routineById] does not have it, [whyMissing] says what is known and the
/// session is offered without a way to resume it. Null from that is no answer
/// yet, and nothing is offered until there is one.
GymDraftOffer? gymDraftOffer(
  List<StoredGymWorkout> workouts, {
  required StoredRoutine? Function(String id) routineById,
  GymDraftBlock? Function(String id)? whyMissing,
  String? routineId,
}) {
  for (final w in workouts) {
    final meta = w.row['metadata'];
    if (!hasGymSessionDraft(meta)) continue;
    final rid = (meta as Map)[MetadataKeys.routineId];
    if (rid is! String || (routineId != null && rid != routineId)) continue;
    final routine = routineById(rid);
    if (gymDraftSteps(meta) != null) {
      return (
        draft: w,
        routine: StoredRoutine(
          row: {'id': rid, 'title': w.workout.title ?? routine?.title},
          exercises: routine?.exercises ?? const [],
          syncState: RoutineSyncState.synced,
        ),
        block: null,
      );
    }
    if (routine == null) {
      final why = whyMissing?.call(rid);
      if (why == null) return null;
      return (
        draft: w,
        routine: StoredRoutine(
          row: {'id': rid, 'title': w.workout.title},
          exercises: const [],
          syncState: RoutineSyncState.synced,
        ),
        block: why,
      );
    }
    final fits = gymDraftFitsSteps(
      meta,
      loggedSets: w.sets,
      stepKeys: [for (final s in storedRoutineSteps(routine)) s.exerciseKey],
      changedSinceStart: gymRoutineChangedSince(
          routine.row['last_modified_at'], w.row['started_at']),
    );
    return (
      draft: w,
      routine: routine,
      block: fits ? null : GymDraftBlock.routineChanged,
    );
  }
  return null;
}

/// Bring [store] up to the server on [routineId]'s unfinished session, so that
/// [offer] reads one started, carried on, finished or deleted elsewhere. Work
/// this phone has not sent stays as it is, and so does a copy newer than the
/// one the server answered with. Nothing is written once [mayWrite] says no.
/// A failed read throws.
Future<void> refreshOpenGymDraft(
  ApiClient api,
  LocalGymStore store, {
  required String routineId,
  required GymDraftOffer? Function() offer,
  required bool Function() mayWrite,
}) async {
  final checked = <String>{};
  final mark = store.accountMark();
  final open = await api.fetchGymSessionDraft(routineId);
  if (!mayWrite()) return;
  if (open != null) {
    final found = StoredGymWorkout(
      row: open.workout,
      sets: open.sets,
      syncState: SyncState.synced,
      lastModifiedAt: storedClockOrEpoch(open.workout['last_modified_at']),
    );
    checked.add(found.id);
    final held = store.byId(found.id);
    if (held == null || !held.lastModifiedAt.isAfter(found.lastModifiedAt)) {
      await store.installRestored(found, mark: mark);
    }
  }
  // One this phone still holds as unfinished, which the server did not name.
  for (var held = offer();
      held != null &&
          held.draft.syncState == SyncState.synced &&
          checked.add(held.draft.id);
      held = offer()) {
    final there =
        await store.pullOne(api, held.draft.id, mayWrite: mayWrite);
    if (there == null) return;
  }
}

/// [refreshOpenGymDraft] before a session is started or resumed. One started,
/// carried on or finished on another device since the last refresh is not in
/// the phone's store. Waits [kUnfinishedSessionWait] at most, and not at all
/// when this phone holds an unfinished session it has yet to send. An answer
/// after that is dropped (decisions § 3390). Never throws.
Future<void> askForOpenGymDraft(
  ApiClient? api,
  LocalGymStore store, {
  required String routineId,
  required GymDraftOffer? Function() offer,
}) async {
  final reader = api?.userId;
  if (api == null || reader == null) return;
  final held = offer();
  if (held != null && held.draft.syncState != SyncState.synced) return;
  var waiting = true;
  try {
    await refreshOpenGymDraft(
      api,
      store,
      routineId: routineId,
      offer: offer,
      mayWrite: () => waiting && api.userId == reader,
    ).timeout(kUnfinishedSessionWait);
  } catch (e) {
    debugPrint('gym_session_draft: asking for a draft failed: $e');
  } finally {
    waiting = false;
  }
}

/// A stored routine as the ordered per-set steps a session runs.
List<RoutineStep> storedRoutineSteps(StoredRoutine r) => expandRoutineSteps(
      PlannedRoutine(
        title: r.title,
        exercises: [
          for (var p = 0; p < r.exercises.length; p++)
            PlannedExercise(
              exerciseName: r.exercises[p].exerciseName,
              position: p,
              supersetGroup: r.exercises[p].supersetGroup,
              supersetOrder: r.exercises[p].supersetOrder,
              sets: [
                for (var i = 0; i < r.exercises[p].sets.length; i++)
                  PlannedSet(
                    setIndex: i,
                    targetRepsMin: r.exercises[p].sets[i].targetRepsMin,
                    targetRepsMax: r.exercises[p].sets[i].targetRepsMax,
                    targetWeightKg: r.exercises[p].sets[i].targetWeightKg,
                    targetPercent1rm: r.exercises[p].sets[i].targetPercent1rm,
                    targetRpe: r.exercises[p].sets[i].targetRpe,
                    setType: r.exercises[p].sets[i].setType,
                    restS: r.exercises[p].sets[i].restS,
                    targetDurationS: r.exercises[p].sets[i].targetDurationS,
                    targetDistanceM: r.exercises[p].sets[i].targetDistanceM,
                  ),
              ],
            ),
        ],
      ),
    ).steps;
