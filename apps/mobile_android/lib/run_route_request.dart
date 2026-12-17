import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/foundation.dart';

/// A route page, a park course or the Run tab's own pick asking the recorder
/// to follow [route] on the next run.
///
/// A one-time request, the same shape as `RunStartRequests`: held until the
/// recorder takes it, because the lazily built Run page may not exist yet, and
/// spent on arrival whether it is accepted or refused. It used to be a
/// constructor argument that only counted as new when the route's id changed,
/// so Start run on route A, after a run on A and a pick of B on the Run page,
/// counted down on B (issue #1636 § 7).
class RunRouteRequests extends ChangeNotifier {
  cm.Route? _pending;

  @visibleForTesting
  cm.Route? get pending => _pending;

  void request(cm.Route route) {
    _pending = route;
    notifyListeners();
  }

  cm.Route? take() {
    final pending = _pending;
    _pending = null;
    return pending;
  }
}

final RunRouteRequests runRouteRequests = RunRouteRequests();
