import 'package:api_client/api_client.dart' show ApiClient;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_version_policy.dart';
import 'backend_timeout.dart';

/// The last store versions that resume an unfinished gym session by position
/// in the routine (decisions § 3161). On one of them, an edit made anywhere
/// can put sets already logged under the wrong exercise, and its next save
/// looks like any other to the server.
const Map<String, String> kLastVersionsResumingByPosition = {
  'android': '1.47.0',
  'ios': '1.0.35',
};

/// Whether editing a saved routine is offered: only once the app version
/// policy no longer lets those versions run, on either platform, since the
/// runner's other phone may be the other kind (decisions § 3233). The phone's
/// half of web's `PUBLIC_GYM_ROUTINE_EDIT_ENABLED`, which waits for the same
/// moment.
///
/// Off until the server has said so once. The answer is kept, so Edit is there
/// with no signal afterwards. Only the button waits for it: an edit already
/// made is sent whatever this says.
class GymRoutineEditGate extends ValueNotifier<bool> {
  GymRoutineEditGate() : super(false);

  static const _kept = 'gym_routine_edit_ready';
  bool _pinned = false;
  bool _asked = false;

  /// Forgets the answer, which otherwise lasts as long as the process.
  @visibleForTesting
  void debugReset() {
    _pinned = false;
    _asked = false;
    value = false;
  }

  /// For a debug build, whose own version no policy describes.
  void pinOn() {
    _pinned = true;
    value = true;
  }

  /// Never throws; with no answer the last one stands.
  Future<void> ask(ApiClient? api) async {
    if (_pinned || _asked) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      value = value || (prefs.getBool(_kept) ?? false);
      if (api == null) return;
      final minimums = await Future.wait([
        for (final platform in kLastVersionsResumingByPosition.keys)
          api.fetchAppVersionPolicy(platform),
      ]).timeout(kBackendLoadTimeout);
      final retired = [for (final m in minimums) m?.minimum];
      value = positionResumeRetired(
        android: retired.first,
        ios: retired.last,
      );
      _asked = true;
      await prefs.setBool(_kept, value);
    } catch (e) {
      debugPrint('gym routine edit: reading the version policy failed: $e');
    }
  }
}

/// Whether both minimum versions are past the last ones resuming by position.
bool positionResumeRetired({required String? android, required String? ios}) {
  bool past(String platform, String? minimum) =>
      (compareAppVersions(
              minimum, kLastVersionsResumingByPosition[platform]) ??
          0) >
      0;
  return past('android', android) && past('ios', ios);
}

final GymRoutineEditGate gymRoutineEditGate = GymRoutineEditGate();
