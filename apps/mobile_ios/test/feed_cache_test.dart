// ignore_for_file: avoid_relative_lib_imports
// The Social feed's saved copy (decisions § 3645): what is kept, for whom,
// and what takes it off the phone.
import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/account_erasure.dart';
import '../lib/feed_cache.dart';
import '../lib/follow_state.dart';

final _now = DateTime.utc(2026, 12, 31, 9);

RunFeedEntry _run(
  String id, {
  String author = 'u-1',
  String? name = 'Alex Runner',
  String? avatar,
  DateTime? at,
  String? trackUrl,
  dynamic metadata,
}) =>
    RunFeedEntry(
      run: RunRow(
        id: id,
        userId: author,
        startedAt: at ?? _now.subtract(const Duration(hours: 2)),
        durationS: 1500,
        distanceM: 5012.4,
        source: 'app',
        activityType: 'hike',
        isDnf: false,
        followersOnly: false,
        safetyAudience: false,
        isPublic: true,
        trackUrl: trackUrl,
        metadata: metadata,
        routeId: 'route-9',
        eventId: 'event-9',
        hrSeriesUrl: '$author/$id.hr.json.gz',
        elevationGainM: 321,
        fastest5kS: 1499,
      ),
      author: PublicProfile(id: author, displayName: name, avatarUrl: avatar),
    );

LiftFeedEntry _lift(String id, {String? title = 'Leg day'}) => LiftFeedEntry(
      id: id,
      startedAt: _now.subtract(const Duration(hours: 3)),
      title: title,
      setCount: 12,
      volumeKg: 3400.5,
      author: const PublicProfile(id: 'u-2', displayName: 'Morgan Lee'),
    );

Future<String?> _raw() async =>
    (await SharedPreferences.getInstance()).getString(kFeedCacheKey);

void main() {
  final cache = FeedCache();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FollowState.instance.clear();
  });

  test('a run and a lift come back with everything their cards draw', () async {
    await cache.save('me', [
      _run('r1',
          trackUrl: 'u-1/r1.json.gz',
          avatar: 'https://x.test/public/avatars/u-1/avatar.jpg?v=17'),
      _run('r2', name: null),
      _lift('l1'),
    ]);
    final back = await cache.read('me', now: _now);
    expect([for (final e in back) e.id], ['r1', 'r2', 'l1']);
    final r1 = (back[0] as RunFeedEntry);
    expect(r1.startedAt, _now.subtract(const Duration(hours: 2)));
    expect(r1.run.distanceM, 5012.4);
    expect(r1.run.durationS, 1500);
    expect(r1.run.activityType, 'hike');
    expect(r1.run.trackUrl, isNotEmpty);
    expect(r1.author.displayName, 'Alex Runner');
    expect(r1.author.avatarUrl,
        'https://x.test/public/avatars/u-1/avatar.jpg?v=17');
    expect((back[1] as RunFeedEntry).run.trackUrl, isNull);
    expect(back[1].author.displayName, isNull);
    final l1 = back[2] as LiftFeedEntry;
    expect((l1.title, l1.setCount, l1.volumeKg), ('Leg day', 12, 3400.5));
  });

  test('nothing is kept that a card does not draw', () async {
    await cache.save('me', [
      _run('r1',
          trackUrl: 'u-1/r1.json.gz',
          metadata: {'avg_bpm': 171, 'notes': 'by the river'}),
      _lift('l1'),
    ]);
    final posts = (jsonDecode((await _raw())!) as Map)['posts'] as List;
    expect((posts[0] as Map).keys, {
      'id', 'started_at', 'author', 'kind', //
      'activity_type', 'distance_m', 'duration_s', 'has_map',
    });
    expect((posts[1] as Map).keys, {
      'id', 'started_at', 'author', 'kind', //
      'title', 'set_count', 'volume_kg',
    });
    expect(((posts[0] as Map)['author'] as Map).keys,
        {'id', 'display_name', 'avatar_url'});
  });

  test('a signed picture link is not kept; the plain public one is', () async {
    for (final signed in [
      'https://x.test/storage/v1/object/sign/avatars/u-1.jpg?token=abc',
      'https://x.test/u-1.jpg?X-Amz-Signature=abc&X-Amz-Expires=60',
      'https://x.test/u-1.jpg?Expires=1&Signature=abc',
      'https://x.test/storage/v1/object/sign/avatars/u-1.jpg',
    ]) {
      await cache.save('me', [_run('r1', avatar: signed)]);
      expect((await cache.read('me', now: _now)).single.author.avatarUrl,
          isNull,
          reason: signed);
      expect(await _raw(), isNot(contains('abc')));
    }
  });

  test('another account reads nothing', () async {
    await cache.save('me', [_run('r1')]);
    expect(await cache.read('someone-else', now: _now), isEmpty);
    expect(await cache.read('me', now: _now), hasLength(1));
  });

  test('an empty answer removes the copy', () async {
    await cache.save('me', [_run('r1')]);
    await cache.save('me', const []);
    expect(await _raw(), isNull);
  });

  test('a post past the feed\'s 14 days is not drawn', () async {
    await cache.save('me', [
      _run('in', at: _now.subtract(const Duration(days: 13, hours: 23))),
      _run('out', at: _now.subtract(const Duration(days: 14, hours: 1))),
    ]);
    expect([for (final e in await cache.read('me', now: _now)) e.id], ['in']);
  });

  test('bounded in count, and in size by dropping the oldest', () async {
    await cache.save('me', [for (var i = 0; i < 60; i++) _run('r$i')]);
    expect(await cache.read('me', now: _now), hasLength(FeedCache.maxPosts));
    expect((jsonDecode((await _raw())!) as Map)['posts'],
        hasLength(FeedCache.maxPosts));

    await cache.save(
        'me', [for (var i = 0; i < 20; i++) _lift('l$i', title: 'x' * 5000)]);
    final raw = (await _raw())!;
    expect(raw.length, lessThanOrEqualTo(FeedCache.maxChars));
    final back = await cache.read('me', now: _now);
    expect(back.length, inInclusiveRange(1, 19));
    expect(back.first.id, 'l0');
  });

  test('a corrupt, oversized or other-version copy is no copy', () async {
    final prefs = await SharedPreferences.getInstance();
    await cache.save('me', [_run('r1')]);
    final good = (await _raw())!;
    for (final bad in [
      'not json',
      '[]',
      good.substring(0, good.length - 9),
      good.replaceFirst('"v":1', '"v":0'),
      good.replaceFirst('"distance_m":5012.4', '"distance_m":"far"'),
      good.replaceFirst('Alex Runner', 'x' * FeedCache.maxChars),
    ]) {
      expect(bad, isNot(good));
      await prefs.setString(kFeedCacheKey, bad);
      expect(await cache.read('me', now: _now), isEmpty);
    }
  });

  group('someone blocked or unfollowed here', () {
    test('leaves the copy, and the others stay', () async {
      await cache.save('me', [
        _run('r1'),
        _run('r2', author: 'u-3'),
        _lift('l1'),
      ]);
      FollowState.instance.put('me', 'u-1', following: false);
      await pumpEventQueue();
      expect([for (final e in await cache.read('me', now: _now)) e.id],
          ['r2', 'l1']);
      expect(await _raw(), isNot(contains('u-1')));
    });

    test('takes the copy with it when it cannot be read', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kFeedCacheKey, '{"v":1,"user_id":"me","posts":3}');
      await cache.dropAuthor('me', 'u-1');
      expect(await _raw(), isNull);
    });
  });

  group('leaving the phone', () {
    test('the sign-out handler clears it', () {
      final main = File('lib/main.dart').readAsStringSync();
      final signedOut =
          main.indexOf('event.event == AuthChangeEvent.signedOut');
      expect(signedOut, greaterThan(0));
      final next = main.indexOf('} else if (event.event ==', signedOut + 1);
      expect(main.substring(signedOut, next > 0 ? next : main.length),
          contains('wipes.add(FeedCache.instance.clear())'));
    });

    test('a sign-out cut short, or a deletion, clears it by its step',
        () async {
      await cache.save('me', [_run('r1')]);
      await settingsErasureSteps(api: null, settingsSync: null)['saved feed']!(
          'me');
      expect(await _raw(), isNull);
    });

    test('a deleted account\'s copy goes whoever is signed in, and only its '
        'own', () async {
      await cache.save('gone', [_run('r1')]);
      await eraseAccountPrefs('someone-else');
      expect(await _raw(), isNotNull);
      await eraseAccountPrefs('gone');
      expect(await _raw(), isNull);
    });

    test('a save already under way does not outlive the clear', () async {
      final save = cache.save('me', [_run('r1')]);
      final clear = cache.clear();
      await Future.wait([save, clear]);
      expect(await _raw(), isNull);
    });
  });
}
