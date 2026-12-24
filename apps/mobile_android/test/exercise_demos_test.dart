// The bundled exercise demonstrations: which movement name finds which entry,
// what an unreadable bundle reads as, and the gate in front of them.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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

  group('the gate', () {
    setUp(() {
      exerciseDemosGateValue.value = false;
      exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
    });
    tearDown(() {
      exerciseDemosGateValue.value = false;
      exerciseDemoBundleValue.value = ExerciseDemoBundle.empty;
    });

    test('on: the bundle is read once and a name finds its entry', () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => true, assets: assets);
      expect(exerciseDemoFor('Bird dog')?.howTo.id, 'bird-dog');
      await refreshExerciseDemos(() async => true, assets: assets);
      expect(assets.reads, 1);
    });

    test('off: nothing is read and nothing is found', () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => false, assets: assets);
      expect(assets.reads, 0);
      expect(exerciseDemoFor('Bird dog'), isNull);
    });

    test('a failed read is off, and turns a gate that was on off', () async {
      final assets = _Assets(demoBundle());
      await refreshExerciseDemos(() async => true, assets: assets);
      await refreshExerciseDemos(() async => throw StateError('offline'),
          assets: assets);
      expect(exerciseDemosGateValue.value, isFalse);
      expect(exerciseDemoFor('Bird dog'), isNull);
    });

    test('a missing asset leaves the gate on with nothing to show', () async {
      await refreshExerciseDemos(() async => true, assets: _Assets(null));
      expect(exerciseDemosGateValue.value, isTrue);
      expect(exerciseDemoFor('Bird dog'), isNull);
    });
  });
}
