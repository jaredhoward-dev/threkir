import 'dart:async';

import 'package:flutter/foundation.dart';

import 'feed_cache.dart';

/// Who the signed-in runner follows, as the app last changed it, so a
/// follow made on one surface shows on every other.
///
/// Following someone from their profile left the People row beside them on
/// Follow; tapping it sent a second follow, or an unfollow in the other
/// direction (issue #1374 NS-10). Each follow or unfollow that lands writes
/// here, and a list showing Follow buttons listens.
///
/// Keyed by viewer as well as person, so a second account on the phone never
/// inherits the first one's follows.
class FollowState extends ChangeNotifier {
  FollowState._();

  static final instance = FollowState._();

  final Map<(String?, String), bool> _follows = {};

  /// The number of the newest change to each person. Every [put] counts, one
  /// that repeats the last value too: a block of someone already unfollowed
  /// here is still newer than a read that began before it.
  final Map<(String?, String), int> _changes = {};
  int _change = 0;

  /// Whether [viewerId] follows [userId], as last changed here; null when
  /// nothing on this phone has changed it this session.
  bool? of(String? viewerId, String userId) => _follows[(viewerId, userId)];

  /// Everyone [viewerId] stopped following here this session, each with the
  /// change that said so. Take it before a read and hand it to
  /// [followedElsewhere] with the answer.
  Map<String, int> unfollowedBy(String? viewerId) => {
        for (final MapEntry(key: (viewer, person), value: follows)
            in _follows.entries)
          if (viewer == viewerId && !follows)
            person: _changes[(viewer, person)]!,
      };

  /// A read that began when [unfollowed] was taken lists [followees]. Someone
  /// in both has been followed again on another device, unless they were
  /// followed, unfollowed or blocked here while it ran, which is newer.
  void followedElsewhere(
      String? viewerId, Map<String, int> unfollowed, List<String> followees) {
    for (final id in followees) {
      final before = unfollowed[id];
      if (before != null && before == _changes[(viewerId, id)]) {
        put(viewerId, id, following: true);
      }
    }
  }

  /// Records a follow or unfollow that has landed (a request to a private
  /// profile is not a follow until it is accepted). A block is an unfollow
  /// too: the server drops the follow with it. Either way the person's posts
  /// leave the feed copy saved on the phone (decisions § 3671).
  void put(String? viewerId, String userId, {required bool following}) {
    _changes[(viewerId, userId)] = ++_change;
    if (_follows[(viewerId, userId)] == following) return;
    _follows[(viewerId, userId)] = following;
    if (!following && viewerId != null) {
      unawaited(FeedCache.instance.dropAuthor(viewerId, userId));
    }
    notifyListeners();
  }

  /// Forgets everything; the shell calls it on sign-out so the departing
  /// account's follows do not linger in memory.
  void clear() {
    if (_follows.isEmpty) return;
    _follows.clear();
    _changes.clear();
    notifyListeners();
  }
}
