import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';

import 'backend_timeout.dart';
import 'local_gym_store.dart';

/// The phone's own copy around an answer in "Waiting for you" (issue #1684
/// P3.4, decisions § 3223). Workouts are the only kind with a copy here; for
/// any other there is nothing to do.
class ChangedItems {
  ChangedItems({
    required this.api,
    LocalGymStore? gymStore,
    this.timeout = kBackendLoadTimeout,
    this.sendWait = kLocalSaveSyncWait,
  }) : _gym = gymStore;

  final ApiClient? api;
  final Duration timeout;
  final Duration sendWait;
  LocalGymStore? _gym;

  Future<LocalGymStore> _gymStore() async {
    final store = _gym ??= LocalGymStore.app ?? LocalGymStore();
    if (store.dir == null) await store.init();
    return store;
  }

  static bool _isWorkout(ChangeRequest r) =>
      r.itemKind == 'gym_workout' && r.itemId != null;

  /// Sends an edit of the same item still waiting on this phone, so the server
  /// weighs the request against it. False while it cannot be sent: approved
  /// now, that edit would land later on top of the change, or be lost with a
  /// workout the change deleted.
  Future<bool> prepare(ChangeRequest request) async {
    final api = this.api;
    if (api == null || !_isWorkout(request)) return true;
    final store = await _gymStore();
    return store.syncRowBriefly(api, request.itemId!, wait: sendWait);
  }

  /// Whether this phone shows the item as the server now has it. Never throws:
  /// the change is made whatever happens here.
  Future<bool> show(ChangeRequest request) async {
    if (!_isWorkout(request)) return true;
    final api = this.api;
    final reader = api?.userId;
    if (api == null || reader == null) return false;
    try {
      final store = await _gymStore();
      final there = await store
          .pullOne(api, request.itemId!, mayWrite: () => api.userId == reader)
          .timeout(timeout);
      return there != null;
    } catch (e) {
      debugPrint('changed items: reading the workout failed: $e');
      return false;
    }
  }
}

/// Changes when the runner has answered or undone a request, so Today's card
/// counts again.
final ValueNotifier<int> changeRequestsAnswered = ValueNotifier(0);

/// How many requests wait for the runner. Null while that is not known: signed
/// out, the switch off, or a failed read, all of which hide the way in.
Future<int?> waitingChangeCount(ApiClient? api) async {
  if (api?.userId == null) return null;
  try {
    final requests =
        await api!.fetchChangeRequests().timeout(kBackendLoadTimeout);
    return requests.where((r) => r.isWaiting).length;
  } catch (e) {
    if (e is! ChangeRequestsOff) debugPrint('waiting for you: count failed: $e');
    return null;
  }
}
