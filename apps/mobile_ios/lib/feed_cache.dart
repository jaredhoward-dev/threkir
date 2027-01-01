import 'dart:convert';

import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kFeedCacheKey = 'social_feed_v1';

/// The first page of the Social feed as it last loaded, so the tab opens on
/// posts rather than a skeleton while the refresh runs (decisions § 3671).
///
/// Other people's posts, so only what a card draws is kept: who, when, the
/// kind of activity, distance and time, whether there was a map, or a lift's
/// title, set count and volume. No track, coordinates, notes, metadata, kudos
/// or comments, and no picture address that carries a signature.
///
/// One preference, tagged `user_id`, so a write replaces the whole copy or
/// none of it and an account's erasure finds it by its tag
/// (`eraseAccountPrefs`). Best effort throughout: a failure is no copy.
class FeedCache {
  /// The phone's one cache. Settable so a widget test can hold it back.
  static FeedCache instance = FeedCache();

  static const int version = 1;
  static const int maxPosts = 20;
  static const int maxChars = 32 * 1024;

  /// The feed's own window: an older post is not in the feed any more.
  static const Duration window = Duration(days: 14);

  /// Changes run in the order they were asked for, so a save under way at a
  /// sign-out is always followed by the clear, never the other way round.
  Future<void>? _lastChange;

  /// Errors are named by type only: a parse error quotes what it was reading,
  /// which is other people's posts.
  Future<void> _change(
      String what, Future<void> Function(SharedPreferences prefs) body) {
    final before = _lastChange;
    Future<void> run() async {
      await before;
      try {
        await body(await SharedPreferences.getInstance());
      } catch (e) {
        debugPrint('feed cache $what failed: ${e.runtimeType}');
      }
    }

    final change = run();
    _lastChange = change;
    return change.whenComplete(() {
      if (identical(_lastChange, change)) _lastChange = null;
    });
  }

  /// Replaces [userId]'s copy with [entries]; an empty answer removes it.
  Future<void> save(String userId, List<ActivityFeedEntry> entries) =>
      _change(
          'write',
          (prefs) => _write(prefs, userId, [
                for (final e in entries.take(maxPosts)) _toJson(e),
              ]));

  /// The posts saved for [userId] that are still inside the feed's window;
  /// empty when there are none, they are another account's, or the copy is
  /// oversized, unreadable or from another version.
  Future<List<ActivityFeedEntry>> read(String userId, {DateTime? now}) async {
    try {
      final posts = _posts(await SharedPreferences.getInstance(), userId);
      final since = (now ?? DateTime.now()).subtract(window);
      return [
        for (final e in posts.map(_fromJson))
          if (e.startedAt.isAfter(since)) e,
      ];
    } catch (e) {
      debugPrint('feed cache read failed: ${e.runtimeType}');
      return const [];
    }
  }

  /// Takes [authorId]'s posts out of [userId]'s copy: they were blocked or
  /// unfollowed here. A copy that cannot be rewritten is removed.
  Future<void> dropAuthor(String userId, String authorId) =>
      _change('drop', (prefs) async {
        try {
          final posts = _posts(prefs, userId);
          final kept = [
            for (final p in posts)
              if ((p['author'] as Map)['id'] != authorId) p,
          ];
          if (kept.length != posts.length) await _write(prefs, userId, kept);
        } catch (_) {
          await prefs.remove(kFeedCacheKey);
          rethrow;
        }
      });

  /// Drops the copy, whoever's it is. Called on sign-out.
  Future<void> clear() =>
      _change('clear', (prefs) => prefs.remove(kFeedCacheKey));

  static Future<void> _write(SharedPreferences prefs, String userId,
      List<Map<String, dynamic>> posts) async {
    final kept = [...posts];
    while (kept.isNotEmpty) {
      final blob =
          jsonEncode({'v': version, 'user_id': userId, 'posts': kept});
      if (blob.length > maxChars) {
        kept.removeLast();
        continue;
      }
      if (!await prefs.setString(kFeedCacheKey, blob)) {
        throw StateError('not written');
      }
      return;
    }
    await prefs.remove(kFeedCacheKey);
  }

  static List<Map<String, dynamic>> _posts(
      SharedPreferences prefs, String userId) {
    final raw = prefs.getString(kFeedCacheKey);
    if (raw == null || raw.length > maxChars) return const [];
    final j = jsonDecode(raw) as Map<String, dynamic>;
    if (j['v'] != version || j['user_id'] != userId) return const [];
    return (j['posts'] as List)
        .cast<Map<String, dynamic>>()
        .take(maxPosts)
        .toList();
  }

  static Map<String, dynamic> _toJson(ActivityFeedEntry e) => {
        'id': e.id,
        'started_at': e.startedAt.toUtc().toIso8601String(),
        'author': {
          'id': e.author.id,
          'display_name': e.author.displayName,
          'avatar_url': _unsigned(e.author.avatarUrl),
        },
        ...switch (e) {
          RunFeedEntry(:final run) => {
              'kind': 'run',
              'activity_type': run.activityType,
              'distance_m': run.distanceM,
              'duration_s': run.durationS,
              'has_map': run.trackUrl?.isNotEmpty ?? false,
            },
          LiftFeedEntry() => {
              'kind': 'lift',
              'title': e.title,
              'set_count': e.setCount,
              'volume_kg': e.volumeKg,
            },
        },
      };

  static ActivityFeedEntry _fromJson(Map<String, dynamic> j) {
    final id = j['id'] as String;
    final startedAt = DateTime.parse(j['started_at'] as String);
    final author =
        PublicProfile.fromJson(j['author'] as Map<String, dynamic>);
    if (j['kind'] == 'lift') {
      return LiftFeedEntry(
        id: id,
        startedAt: startedAt,
        title: j['title'] as String?,
        setCount: j['set_count'] as int,
        volumeKg: (j['volume_kg'] as num).toDouble(),
        author: author,
      );
    }
    return RunFeedEntry(
      run: RunRow(
        id: id,
        userId: author.id,
        startedAt: startedAt,
        durationS: j['duration_s'] as int,
        distanceM: (j['distance_m'] as num).toDouble(),
        source: '',
        activityType: j['activity_type'] as String,
        isDnf: false,
        followersOnly: false,
        safetyAudience: false,
        trackUrl: j['has_map'] == true ? '${author.id}/$id.json.gz' : null,
      ),
      author: author,
    );
  }

  /// [url], or null when it is a signed link: it would have expired by the
  /// time the copy is drawn, and the card has the person's initials instead.
  static String? _unsigned(String? url) {
    if (url == null) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.path.contains('/object/sign/')) return null;
    final signed = uri.queryParameters.keys.any((k) {
      final key = k.toLowerCase();
      return key == 'token' || key == 'expires' || key.endsWith('signature');
    });
    return signed ? null : url;
  }
}
