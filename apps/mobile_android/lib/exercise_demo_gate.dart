import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'exercise_demos.dart';

/// The exercise demonstrations gate and the bundled demonstrations behind it
/// (docs/features/exercise_demos.md § The gate).
///
/// The gate is the `exercise_demos` row in `private.feature_flags`, asked
/// through `ApiClient.exerciseDemosAnswer`. Off until the first answer. The
/// demonstrations ship with the app and are meant to work with no
/// connection, so the last answer the server gave "on" for is kept on the
/// device, by user id, and stands in only when the server cannot be asked.
/// The bundle is read from the app's assets only once the gate is on.
final ValueNotifier<bool> exerciseDemosGateValue = ValueNotifier<bool>(false);

final ValueNotifier<ExerciseDemoBundle> exerciseDemoBundleValue =
    ValueNotifier<ExerciseDemoBundle>(ExerciseDemoBundle.empty);

const String exerciseDemosAsset = 'assets/exercise_demos/exercise_demos.json';

/// The id of the one user the server last answered "on" for.
const String kExerciseDemosOnForKey = 'exercise_demos_on_for';

int _signOuts = 0;

/// The demonstration for a movement's free-text [name], or null while the
/// gate is off, the bundle is unread, or no entry carries that name.
ExerciseDemo? exerciseDemoFor(String name) => exerciseDemosGateValue.value
    ? exerciseDemoBundleValue.value.match(name)
    : null;

/// What one read of the gate means. [answer] is the server's, or null when
/// it could not be asked; [storedFor] is the user id kept on the device.
/// `on` is the gate; `store` is what to keep afterwards (null for nothing).
///
/// Only a server "on" for this user is ever kept. A server "off" clears what
/// is kept, whoever it was for. With no answer the kept id counts only when
/// it is this user's, and is left as it was.
({bool on, String? store}) decideExerciseDemosGate({
  required bool? answer,
  required String? userId,
  required String? storedFor,
}) {
  if (userId == null || userId.isEmpty) return (on: false, store: storedFor);
  return switch (answer) {
    true => (on: true, store: userId),
    false => (on: false, store: null),
    null => (on: storedFor == userId, store: storedFor),
  };
}

/// Asks the gate for [userId], then reads the bundle when the gate is on and
/// the bundle has not been read. [read] is `ApiClient.exerciseDemosAnswer`;
/// a throw is read as no answer.
Future<void> refreshExerciseDemos(
  Future<bool?> Function() read, {
  required String? userId,
  AssetBundle? assets,
}) async {
  final signOutsAtStart = _signOuts;
  bool? answer;
  try {
    answer = await read();
  } catch (e) {
    debugPrint('exercise demos gate read failed: $e');
  }
  // A sign-out landed while the server was being asked: the answer is the
  // departed account's and must not turn the gate back on or be kept.
  if (signOutsAtStart != _signOuts) return;
  SharedPreferences? prefs;
  String? storedFor;
  try {
    prefs = await SharedPreferences.getInstance();
    storedFor = prefs.getString(kExerciseDemosOnForKey);
  } catch (e) {
    debugPrint('exercise demos stored answer read failed: $e');
  }
  final decision = decideExerciseDemosGate(
      answer: answer, userId: userId, storedFor: storedFor);
  exerciseDemosGateValue.value = decision.on;
  if (prefs != null && decision.store != storedFor) {
    try {
      final store = decision.store;
      if (store == null) {
        await prefs.remove(kExerciseDemosOnForKey);
      } else {
        await prefs.setString(kExerciseDemosOnForKey, store);
      }
    } catch (e) {
      debugPrint('exercise demos stored answer write failed: $e');
    }
  }
  if (!decision.on || !exerciseDemoBundleValue.value.isEmpty) return;
  try {
    final source = await (assets ?? rootBundle).loadString(exerciseDemosAsset);
    exerciseDemoBundleValue.value = ExerciseDemoBundle.parse(source);
  } catch (e) {
    debugPrint('exercise demos bundle read failed: $e');
  }
}

/// Sign-out: the gate is the departing account's answer, so it goes off at
/// once and the answer kept for that account is dropped. The bundle is the
/// app's own content and stays.
Future<void> resetExerciseDemos() async {
  _signOuts++;
  exerciseDemosGateValue.value = false;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kExerciseDemosOnForKey);
  } catch (e) {
    debugPrint('exercise demos reset failed: $e');
  }
}
