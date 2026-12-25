// The bundled exercise demonstrations: which movement name finds which entry,
// what an unreadable bundle reads as, and the gate in front of them.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/exercise_demo_gate.dart';
import '../lib/exercise_demos.dart';
import 'exercise_demo_fixture.dart';

class _Assets extends CachingAssetBundle {
  _Assets(this.source);

  final String? source;
  int reads = 0;

  @override
  Future<ByteData> load(String key) async {
    reads++;
    final source = this.source;
    if (key != exerciseDemosAsset || source == null) {
      throw StateError('no asset $key');
    }
    return ByteData.sublistView(utf8.encode(source));
  }
}

void main() {
  group('matching', () {
    final bundle = ExerciseDemoBundle.parse(demoBundle());

    test('a listed name matches, exactly or folded', () {
      expect(bundle.match('Bird dog')?.howTo.id, 'bird-dog');
      expect(bundle.match('Bird-dog')?.howTo.id, 'bird-dog');
      expect(bundle.match('  BIRD\u00a0  dog ')?.howTo.id, 'bird-dog');
    });

    test('nothing is matched by a guess', () {
      expect(bundle.match('Bird dogs'), isNull);
      expect(bundle.match('Bird'), isNull);
      expect(bundle.match('Squat'), isNull);
      expect(bundle.match(''), isNull);
      expect(bundle.match('   '), isNull);
    });

    test('two movements can share one drawing', () {
      final shared = ExerciseDemoBundle.parse(demoBundle(howto: {
        'squat': howToFile('squat', demo: 'squat', names: ['Squats']),
        'slow-squat':
            howToFile('slow-squat', demo: 'squat', names: ['Slow squats']),
      }));
      final a = shared.match('squats')!;
      final b = shared.match('slow squats')!;
      expect(a.howTo.id, 'squat');
      expect(b.howTo.id, 'slow-squat');
      expect(identical(a.movement, b.movement), isTrue);
    });

    test('a how-to whose drawing is missing is left out, the rest stay', () {
      final partial = ExerciseDemoBundle.parse(demoBundle(howto: {
        'lunge': howToFile('lunge', demo: 'lunge', names: ['Lunge']),
        'no-demo': howToFile('no-demo', demo: 'squat', names: ['Plank'])
          ..remove('demo'),
        'squat': howToFile('squat', demo: 'squat', names: ['Squats']),
      }));
      expect(partial.match('Lunge'), isNull);
      expect(partial.match('Plank'), isNull);
      expect(partial.match('Squats'), isNotNull);
    });

    test('reviewed is read from the entry', () {
      expect(bundle.match('Bird dog')!.howTo.reviewed, isFalse);
      final checked = ExerciseDemoBundle.parse(demoBundle(howto: {
        'squat': howToFile('squat',
            demo: 'squat',
            names: ['Squats'],
            reviewed: {'by': 'A physiotherapist', 'on': '2027-01-10'}),
      }));
      expect(checked.match('Squats')!.howTo.reviewed, isTrue);
    });

    test('only a named reviewer and a date count as reviewed', () {
      for (final reviewed in <Object?>[
        false,
        true,
        'yes',
        0,
        <String>[],
        <String, dynamic>{},
        {'by': 'A physiotherapist'},
        {'on': '2027-01-10'},
        {'by': '', 'on': '2027-01-10'},
        {'by': 'A physiotherapist', 'on': ' '},
        {'by': 3, 'on': '2027-01-10'},
        {'by': 'A physiotherapist', 'on': null},
      ]) {
        final entry = howToFile('squat',
            demo: 'squat', names: ['Squats'], reviewed: reviewed);
        final match = ExerciseDemoBundle.parse(demoBundle(howto: {
          'squat': entry,
        })).match('Squats');
        expect(match, isNotNull, reason: '$reviewed');
        expect(match!.howTo.reviewed, isFalse, reason: '$reviewed');
      }
      final missing = howToFile('squat', demo: 'squat', names: ['Squats'])
        ..remove('reviewed');
      expect(
          ExerciseDemoBundle.parse(demoBundle(howto: {'squat': missing}))
              .match('Squats')!
              .howTo
              .reviewed,
          isFalse);
    });
  });

  group('an unreadable bundle has no demonstrations', () {
    for (final (name, source) in [
      ('not JSON', 'not json'),
      ('empty', ''),
      ('a list', '[]'),
      ('no movements', '{"howto":{"en":{}}}'),
      ('no English', '{"movements":{},"howto":{}}'),
      ('the placeholder', '{"movements":{},"howto":{"en":{}}}'),
      ('wrong types', '{"movements":[],"howto":3}'),
    ]) {
      test(name, () {
        final bundle = ExerciseDemoBundle.parse(source);
        expect(bundle.isEmpty, isTrue);
        expect(bundle.match('Bird dog'), isNull);
      });
    }

    test('a pose file that is not one takes only its own how-to with it', () {
      final broken = poseFile('broken');
      ((broken['keyframes'] as List)[1] as Map)['angles'] = {'head': -90};
      final bundle = ExerciseDemoBundle.parse(demoBundle(
        movements: {'squat': poseFile('squat'), 'broken': broken},
        howto: {
          'a': howToFile('a', demo: 'broken', names: ['Broken']),
          'b': howToFile('b', demo: 'squat', names: ['Squats']),
        },
      ));
      expect(bundle.match('Broken'), isNull);
      expect(bundle.match('Squats'), isNotNull);
    });
  });

  test('every case in the shared matcher table', () {
    final table = jsonDecode(
            File('../../fixtures/exercise_demo_match_cases.json')
                .readAsStringSync())
        as Map<String, dynamic>;
    final library = table['library'] as Map<String, dynamic>;
    final bundle = ExerciseDemoBundle.parse(jsonEncode({
      'movements': library['movements'],
      'howto': {'en': library['howto']},
    }));
    final cases = table['cases'] as List;
    expect(cases, isNotEmpty);
    for (final raw in cases) {
      final c = raw as Map<String, dynamic>;
      final match = bundle.match(c['input'] as String);
      expect(match?.howTo.id, c['howto'], reason: '${c['name']} how-to');
      expect(match?.movement.id, c['demo'], reason: '${c['name']} drawing');
    }
  });

  group('what one read of the gate means', () {
    test('no answer and nothing kept: off', () {
      final d =
          decideExerciseDemosGate(answer: null, userId: 'a', storedFor: null);
      expect(d.on, isFalse);
      expect(d.store, isNull);
    });

    test('the server says on: on, and kept for this user', () {
      final d =
          decideExerciseDemosGate(answer: true, userId: 'a', storedFor: null);
      expect(d.on, isTrue);
      expect(d.store, 'a');
    });

    test('no answer later: the kept answer stands, and stays kept', () {
      final d =
          decideExerciseDemosGate(answer: null, userId: 'a', storedFor: 'a');
      expect(d.on, isTrue);
      expect(d.store, 'a');
    });

    test('the server says off: off, and nothing is kept', () {
      for (final storedFor in ['a', 'b', null]) {
        final d = decideExerciseDemosGate(
            answer: false, userId: 'a', storedFor: storedFor);
        expect(d.on, isFalse);
        expect(d.store, isNull);
      }
    });

    test('another user\'s kept answer is not read, and is not theirs', () {
      final d =
          decideExerciseDemosGate(answer: null, userId: 'b', storedFor: 'a');
      expect(d.on, isFalse);
      expect(d.store, 'a');
    });

    test('nobody signed in: off whatever was answered or kept', () {
      for (final userId in [null, '']) {
        for (final answer in [true, false, null]) {
          final d = decideExerciseDemosGate(
              answer: answer, userId: userId, storedFor: 'a');
          expect(d.on, isFalse);
          expect(d.store, 'a');
        }
      }
    });
  });

  group('the gate', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      exerciseDemosGateValue.value = false;
      exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
    });
    tearDown(() {
      exerciseDemosGateValue.value = false;
      exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
    });

    Future<String?> kept() async => (await SharedPreferences.getInstance())
        .getString(kExerciseDemosOnForKey);

    test('on: the bundle is read once and a name finds its entry', () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => true,
          userId: 'a', assets: assets);
      expect(exerciseDemoFor('Bird dog')?.howTo.id, 'bird-dog');
      await refreshExerciseDemos(() async => true,
          userId: 'a', assets: assets);
      expect(assets.reads, 1);
      expect(await kept(), 'a');
    });

    test('off: nothing is read, found or kept', () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => false,
          userId: 'a', assets: assets);
      expect(assets.reads, 0);
      expect(exerciseDemoFor('Bird dog'), isNull);
      expect(await kept(), isNull);
    });

    test('a failed read with nothing kept is off', () async {
      final assets = _Assets(demoBundle());
      for (final read in <Future<bool?> Function()>[
        () async => null,
        () async => throw StateError('offline'),
      ]) {
        await refreshExerciseDemos(read, userId: 'a', assets: assets);
        expect(exerciseDemosGateValue.value, isFalse);
        expect(await kept(), isNull);
      }
      expect(assets.reads, 0);
    });

    test('no connection after an on: the figure stays, cold start included',
        () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => true,
          userId: 'a', assets: assets);
      await refreshExerciseDemos(() async => null, userId: 'a', assets: assets);
      expect(exerciseDemoFor('Bird dog'), isNotNull);

      exerciseDemosGateValue.value = false;
      exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
      await refreshExerciseDemos(() async => throw StateError('offline'),
          userId: 'a', assets: _Assets(demoBundle()));
      expect(exerciseDemoFor('Bird dog'), isNotNull);
    });

    test('an off after an on turns it off and forgets the on', () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => true,
          userId: 'a', assets: assets);
      await refreshExerciseDemos(() async => false,
          userId: 'a', assets: assets);
      expect(exerciseDemoFor('Bird dog'), isNull);
      expect(await kept(), isNull);
      await refreshExerciseDemos(() async => null, userId: 'a', assets: assets);
      expect(exerciseDemosGateValue.value, isFalse);
    });

    test('an answer that arrives after sign-out is dropped', () async {
      final assets = _Assets(demoBundle());
      final answer = Completer<bool?>();
      final reading = refreshExerciseDemos(() => answer.future,
          userId: 'a', assets: assets);
      await resetExerciseDemos();
      answer.complete(true);
      await reading;
      expect(exerciseDemosGateValue.value, isFalse);
      expect(await kept(), isNull);
      expect(assets.reads, 0);
    });

    test('another user with no connection does not get the first one\'s on',
        () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => true,
          userId: 'a', assets: assets);
      await refreshExerciseDemos(() async => null, userId: 'b', assets: assets);
      expect(exerciseDemosGateValue.value, isFalse);
      expect(exerciseDemoFor('Bird dog'), isNull);
      await refreshExerciseDemos(() async => null,
          userId: null, assets: assets);
      expect(exerciseDemosGateValue.value, isFalse);
    });

    test('sign-out turns the gate off and drops the kept answer', () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => true,
          userId: 'a', assets: assets);
      final reset = resetExerciseDemos();
      expect(exerciseDemosGateValue.value, isFalse,
          reason: 'off before anything is awaited');
      await reset;
      expect(exerciseDemoFor('Bird dog'), isNull);
      expect(await kept(), isNull);
      await refreshExerciseDemos(() async => null, userId: 'a', assets: assets);
      expect(exerciseDemosGateValue.value, isFalse);
    });

    test('a missing asset leaves the gate on with nothing to show', () async {
      await refreshExerciseDemos(() async => true,
          userId: 'a', assets: _Assets(null));
      expect(exerciseDemosGateValue.value, isTrue);
      expect(exerciseDemoFor('Bird dog'), isNull);
    });
  });

  group('the bundle the app ships', () {
    test('every name of every how-to finds its own entry', () {
      final source =
          File('assets/exercise_demos/exercise_demos.json').readAsStringSync();
      final bundle = ExerciseDemoBundle.parse(source);
      final howTos = ((jsonDecode(source) as Map<String, dynamic>)['howto']
          as Map<String, dynamic>)['en'] as Map<String, dynamic>;
      expect(howTos, isNotEmpty);
      for (final entry in howTos.entries) {
        final names = (entry.value as Map<String, dynamic>)['names'] as List;
        expect(names, isNotEmpty, reason: entry.key);
        for (final name in names) {
          expect(bundle.match(name as String)?.howTo.id, entry.key,
              reason: '"$name" should find ${entry.key}');
        }
      }
    });

    test('the asset is declared in pubspec.yaml', () {
      expect(File('pubspec.yaml').readAsStringSync(),
          contains('- assets/exercise_demos/'));
    });
  });

  group('where the gate is driven from', () {
    test('the home screen asks the gate for the signed-in user', () {
      final home = File('lib/screens/home_screen.dart').readAsStringSync();
      expect(
          home,
          contains(
              'refreshExerciseDemos(api.exerciseDemosAnswer, userId: api.userId)'));
    });

    test('the sign-out handler turns the gate off', () {
      final main = File('lib/main.dart').readAsStringSync();
      final signedOut =
          main.indexOf('event.event == AuthChangeEvent.signedOut');
      expect(signedOut, greaterThan(0));
      final next = main.indexOf('} else if (event.event ==', signedOut + 1);
      final branch = main.substring(signedOut, next > 0 ? next : main.length);
      expect(branch, contains('resetExerciseDemos()'),
          reason: "the departing account's answer must not outlive sign-out");
    });
  });
}
