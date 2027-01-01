import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';

/// The newest kudos and comment counts this app has seen for each run, so a
/// change on one surface shows on every other.
///
/// The feed card kept the engagement it was loaded with, so after giving
/// kudos and commenting on the run's own page, Back showed the card without
/// them; tapping its kudos then "gave" one that already existed (issue #1374
/// NS-9). Every surface that reads or writes a run's engagement puts what it
/// now knows here, and a surface showing that run listens.
///
/// Keyed by viewer as well as run, because `viewerHasKudos` belongs to the
/// account that read it: a second account on the same phone never sees the
/// first one's kudos state.
class EngagementCache extends ChangeNotifier {
  EngagementCache._();

  static final instance = EngagementCache._();

  final Map<(String?, String), EngagementSummary> _byRun = {};

  /// Kudos the server took, or took back, for a run whose counts are unknown.
  final Map<(String?, String), bool> _ownKudos = {};

  /// Kudos on their way to the server: given, or taken back.
  final Map<(String?, String), bool> _sending = {};

  EngagementSummary? of(String? viewerId, String runId) =>
      _byRun[(viewerId, runId)];

  /// Whether [viewerId] has given [runId] kudos, as far as this phone knows;
  /// null when it does not.
  bool? ownKudos(String? viewerId, String runId) =>
      _byRun[(viewerId, runId)]?.viewerHasKudos ??
      _ownKudos[(viewerId, runId)];

  /// What [viewerId]'s tap on [runId] is asking the server for right now;
  /// null when nothing is being sent. Kept here rather than on a card, which
  /// can scroll away and come back before the server answers.
  bool? sendingKudos(String? viewerId, String runId) =>
      _sending[(viewerId, runId)];

  void startSending(String? viewerId, String runId, {required bool given}) {
    _sending[(viewerId, runId)] = given;
    notifyListeners();
  }

  void stopSending(String? viewerId, String runId) {
    if (_sending.remove((viewerId, runId)) != null) notifyListeners();
  }

  /// The counts to show for [runId], with a tap still being sent in them.
  EngagementSummary? shown(String? viewerId, String runId) {
    final eng = _byRun[(viewerId, runId)];
    final given = _sending[(viewerId, runId)];
    return eng == null || given == null
        ? eng
        : _withOwn(eng, given: given, counted: false);
  }

  /// Records that the server now has [viewerId]'s kudos on [runId], or no
  /// longer has it. [changed] is false when it already stood that way. Counts
  /// that arrived while it was being sent were read before it landed when
  /// they disagree, so they move by one.
  void putOwnKudos(String? viewerId, String runId,
      {required bool given, required bool changed}) {
    final eng = _byRun[(viewerId, runId)];
    if (eng != null) {
      put(viewerId, runId, _withOwn(eng, given: given, counted: !changed));
      return;
    }
    if (_ownKudos[(viewerId, runId)] == given) return;
    _ownKudos[(viewerId, runId)] = given;
    notifyListeners();
  }

  /// Records counts from a read that began when [ownKudos] answered
  /// [ownBefore]. Kudos the server took since then wins over that read.
  void putRead(String? viewerId, String runId, EngagementSummary eng,
      {required bool? ownBefore}) {
    final own = _ownKudos[(viewerId, runId)];
    put(
        viewerId,
        runId,
        own == null || own == ownBefore
            ? eng
            : _withOwn(eng, given: own, counted: false));
  }

  static EngagementSummary _withOwn(EngagementSummary eng,
          {required bool given, required bool counted}) =>
      eng.viewerHasKudos == given
          ? eng
          : EngagementSummary(
              kudosCount: counted
                  ? eng.kudosCount
                  : (eng.kudosCount + (given ? 1 : -1)).clamp(0, 1 << 30),
              viewerHasKudos: given,
              commentCount: eng.commentCount,
            );

  /// Records [eng] for [runId] as [viewerId] sees it, and tells listeners
  /// when it differs from what was there.
  void put(String? viewerId, String runId, EngagementSummary eng) {
    _ownKudos.remove((viewerId, runId));
    final before = _byRun[(viewerId, runId)];
    if (before != null &&
        before.kudosCount == eng.kudosCount &&
        before.viewerHasKudos == eng.viewerHasKudos &&
        before.commentCount == eng.commentCount) {
      return;
    }
    _byRun[(viewerId, runId)] = eng;
    notifyListeners();
  }

  /// Forgets everything; the shell calls it on sign-out so the departing
  /// account's engagement does not linger in memory.
  void clear() {
    if (_byRun.isEmpty && _ownKudos.isEmpty && _sending.isEmpty) return;
    _byRun.clear();
    _ownKudos.clear();
    _sending.clear();
    notifyListeners();
  }
}
