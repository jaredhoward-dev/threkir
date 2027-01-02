import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/gym_compose_draft.dart';

GymComposeDraft _draft({
  String title = 'Leg day',
  List<GymComposeDraftExercise> exercises = const [],
  String? ownerId,
}) =>
    GymComposeDraft(
      title: title,
      isPublic: false,
      savedAt: DateTime.utc(2026, 9, 17, 10, 30),
      exercises: exercises,
      ownerId: ownerId,
    );

void main() {
  late Directory dir;
  late GymComposeDraftStore store;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('gym_compose_draft_');
    store = GymComposeDraftStore();
    await store.init(overrideDirectory: dir);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('a half-typed composer round-trips through disk verbatim', () async {
    await store.write(_draft(
      exercises: [
        const GymComposeDraftExercise(
          name: 'Squat',
          sets: [
            // Mid-edit text a parser would reject: what comes back has to be
            // what was on screen, not a number someone re-rendered.
            GymComposeDraftSet(reps: '5', weight: '140.', rpe: '', setType: 'working'),
            GymComposeDraftSet(reps: '', weight: '', setType: 'dropset'),
          ],
        ),
        // An exercise with no name yet — the case a gym_workouts row could
        // never carry, because `_buildSets` drops it.
        const GymComposeDraftExercise(
          name: '',
          sets: [GymComposeDraftSet(reps: '8')],
        ),
      ],
    ));

    final back = await store.read();
    expect(back, isNotNull);
    expect(back!.title, 'Leg day');
    expect(back.isPublic, isFalse);
    expect(back.exercises, hasLength(2));
    expect(back.exercises[0].name, 'Squat');
    expect(back.exercises[0].sets[0].weight, '140.');
    expect(back.exercises[0].sets[1].setType, 'dropset');
    expect(back.exercises[1].name, '');
    expect(back.exercises[1].sets.single.reps, '8');
  });

  test('clear removes the draft', () async {
    await store.write(_draft());
    await store.clear();
    expect(await store.read(), isNull);
  });

  test('a corrupt record answers null and is cleared, not re-read forever',
      () async {
    File('${dir.path}/draft.json').writeAsStringSync('{not json');
    expect(await store.read(), isNull);
    expect(File('${dir.path}/draft.json').existsSync(), isFalse);
  });

  test('a draft that cannot be read right now is kept for the next read',
      () async {
    await store.write(_draft());
    final file = File('${dir.path}/draft.json');
    Process.runSync('chmod', ['000', file.path]);
    expect(await store.read(), isNull);
    expect(file.existsSync(), isTrue);

    Process.runSync('chmod', ['600', file.path]);
    expect((await store.read())?.title, 'Leg day');
  });

  group('a draft the open form could not be offered', () {
    late File file;
    void lock() => Process.runSync('chmod', ['000', file.path]);
    void unlock() {
      for (final f in dir.listSync()) {
        Process.runSync('chmod', ['600', f.path]);
      }
    }

    setUp(() async {
      file = File('${dir.path}/draft.json');
      await store.write(_draft());
      lock();
      expect(await store.read(), isNull);
    });

    test('is left when that form is done', () async {
      await store.discard(null);
      unlock();
      expect((await store.read())?.title, 'Leg day');
      await store.discard(null);
      expect(dir.listSync(), isEmpty);
    });

    test('waits behind what that form writes, and goes once it was offered',
        () async {
      await store.write(_draft(title: 'Arms'));
      await store.write(_draft(title: 'Arms and back'));
      unlock();
      expect((await store.read())?.title, 'Arms and back');
      await store.discard(null);
      expect((await store.read())?.title, 'Leg day');
      await store.write(_draft(title: 'Legs again'));
      expect((await store.read())?.title, 'Legs again');
      await store.discard(null);
      expect(dir.listSync(), isEmpty);
    });

    test('goes with its account', () async {
      await store.write(_draft(title: 'Arms'));
      expect(dir.listSync(), hasLength(2));
      await store.clear();
      expect(dir.listSync(), isEmpty);
    });

    test('is never offered to another account', () async {
      unlock();
      await store.clear();
      String? user = 'a';
      store.currentUserIdProvider = () => user;
      await store.write(_draft(ownerId: 'a'));
      lock();
      await store.read();
      await store.write(_draft(title: 'Arms', ownerId: 'a'));
      unlock();
      user = 'b';
      expect(await store.read(), isNull);
      expect(dir.listSync(), isEmpty);
    });
  });

  test('a form closed before its draft was read still discards it', () async {
    await store.write(_draft());
    final read = store.read();
    final done = store.discard(null);
    expect((await read)?.title, 'Leg day');
    await done;
    expect(dir.listSync(), isEmpty);
  });

  test('bytes that are not text are cleared, not re-read forever', () async {
    final file = File('${dir.path}/draft.json')
      ..writeAsBytesSync([0x7b, 0xff, 0xfe, 0x7d]);
    expect(await store.read(), isNull);
    expect(file.existsSync(), isFalse);
  });

  test('a record with no saved_at is unreadable, so it is cleared', () async {
    File('${dir.path}/draft.json')
        .writeAsStringSync(jsonEncode({'title': 'x', 'exercises': []}));
    expect(await store.read(), isNull);
    expect(File('${dir.path}/draft.json').existsSync(), isFalse);
  });

  test('an untouched composer is not content worth offering back', () {
    expect(_draft(title: '').hasContent, isFalse);
    expect(
      _draft(title: '', exercises: [
        const GymComposeDraftExercise(sets: [GymComposeDraftSet()]),
      ]).hasContent,
      isFalse,
    );
    expect(
      _draft(title: '', exercises: [
        const GymComposeDraftExercise(sets: [GymComposeDraftSet(reps: '5')]),
      ]).hasContent,
      isTrue,
    );
    expect(_draft().hasContent, isTrue);
  });

  group('a draft belongs to the account that typed it', () {
    String? user;
    File file() => File('${dir.path}/draft.json');

    setUp(() {
      user = 'a';
      store.currentUserIdProvider = () => user;
    });

    test('its own account is offered it back', () async {
      await store.write(_draft(ownerId: 'a'));
      expect((await store.read())?.ownerId, 'a');
    });

    test('another account is not, and it is removed', () async {
      await store.write(_draft(ownerId: 'a'));
      user = 'b';
      expect(await store.read(), isNull);
      expect(file().existsSync(), isFalse);
    });

    test('with nobody signed in it is held back, for its own account',
        () async {
      await store.write(_draft(ownerId: 'a'));
      user = null;
      expect(await store.read(), isNull);
      user = 'a';
      expect(await store.read(), isNotNull);
    });

    test('with nobody signed in a form neither replaces nor drops it',
        () async {
      await store.write(_draft(ownerId: 'a'));
      user = null;
      await store.write(_draft());
      await store.discard(null);
      user = 'a';
      expect((await store.read())?.ownerId, 'a');
      await store.discard('a');
      expect(file().existsSync(), isFalse);
    });

    test('a write that reaches the disk after the sign-out is refused',
        () async {
      final late = store.write(_draft(ownerId: 'a'));
      user = null;
      await late;
      expect(file().existsSync(), isFalse);
      user = 'b';
      await store.write(_draft(ownerId: 'a'));
      expect(file().existsSync(), isFalse);
    });

    test('one typed signed out goes to whoever signs in', () async {
      user = null;
      await store.write(_draft());
      user = 'b';
      expect(await store.read(), isNotNull);
    });
  });

  test('clear removes the scratch file of an interrupted write', () async {
    await store.write(_draft());
    File('${dir.path}/draft.json.0.tmp').writeAsStringSync('{"title":"x"}');
    await store.clear();
    expect(dir.listSync(), isEmpty);
  });

  test('an uninitialised store degrades to inert rather than throwing',
      () async {
    // No platform channel under a plain test, so path_provider fails and the
    // store never resolves a directory. Every entry point must still answer.
    final inert = GymComposeDraftStore();
    expect(await inert.read(), isNull);
    await inert.write(_draft());
    await inert.clear();
  });
}
