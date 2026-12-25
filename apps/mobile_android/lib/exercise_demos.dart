import 'dart:convert';

import 'package:core_models/core_models.dart' show normaliseExerciseName;
import 'package:flutter/foundation.dart' show debugPrint;

import 'exercise_demo_pose.dart';

/// The how-to text for one movement (docs/features/exercise_demos.md § How-to
/// file). English content, outside the i18n catalogue.
class ExerciseHowTo {
  const ExerciseHowTo({
    required this.id,
    required this.demo,
    required this.names,
    required this.title,
    required this.figureLabel,
    required this.setup,
    required this.steps,
    required this.feel,
    required this.avoid,
    required this.easier,
    required this.sides,
    required this.reviewed,
  });

  /// Throws on a file that is not a how-to file; the bundle reader skips it.
  factory ExerciseHowTo.fromJson(Map<String, dynamic> json) => ExerciseHowTo(
        id: json['id'] as String,
        demo: json['demo'] as String,
        names: [for (final n in json['names'] as List) n as String],
        title: json['title'] as String,
        figureLabel: json['figure_label'] as String,
        setup: json['setup'] as String,
        steps: [for (final s in json['steps'] as List) s as String],
        feel: json['feel'] as String,
        avoid: json['avoid'] as String,
        easier: json['easier'] as String,
        sides: json['sides'] as String,
        reviewed: _reviewed(json['reviewed']),
      );

  static bool _reviewed(Object? raw) {
    if (raw is! Map) return false;
    final by = raw['by'];
    final on = raw['on'];
    return by is String &&
        by.trim().isNotEmpty &&
        on is String &&
        on.trim().isNotEmpty;
  }

  final String id;
  final String demo;
  final List<String> names;
  final String title;
  final String figureLabel;
  final String setup;
  final List<String> steps;
  final String feel;
  final String avoid;
  final String easier;
  final String sides;

  /// Whether a qualified person has checked the form: only when the file
  /// names who and when. Anything else reads as not checked.
  final bool reviewed;
}

class ExerciseDemo {
  const ExerciseDemo({required this.movement, required this.howTo});

  final DemoMovement movement;
  final ExerciseHowTo howTo;
}

/// The bundled demonstrations, keyed by folded movement name.
class ExerciseDemoBundle {
  const ExerciseDemoBundle._(this._byName);

  static const ExerciseDemoBundle empty = ExerciseDemoBundle._({});

  /// Reads `assets/exercise_demos/exercise_demos.json`. Anything unreadable
  /// is left out: a bad bundle has no demonstrations, a bad entry is skipped,
  /// and a how-to whose drawing is missing is skipped. Never throws.
  factory ExerciseDemoBundle.parse(String source) {
    try {
      final json = jsonDecode(source) as Map<String, dynamic>;
      final movements = <String, DemoMovement>{};
      for (final e in (json['movements'] as Map<String, dynamic>).entries) {
        try {
          movements[e.key] =
              DemoMovement.fromJson(e.value as Map<String, dynamic>);
        } catch (err) {
          debugPrint('exercise demos: movement ${e.key} skipped: $err');
        }
      }
      final howto = (json['howto'] as Map<String, dynamic>)['en']
          as Map<String, dynamic>;
      final byName = <String, ExerciseDemo>{};
      for (final raw in howto.values) {
        try {
          final text = ExerciseHowTo.fromJson(raw as Map<String, dynamic>);
          final movement = movements[text.demo];
          if (movement == null) continue;
          final demo = ExerciseDemo(movement: movement, howTo: text);
          for (final name in text.names) {
            final key = normaliseExerciseName(name);
            if (key.isNotEmpty) byName.putIfAbsent(key, () => demo);
          }
        } catch (err) {
          debugPrint('exercise demos: how-to entry skipped: $err');
        }
      }
      return ExerciseDemoBundle._(byName);
    } catch (err) {
      debugPrint('exercise demos: bundle unreadable: $err');
      return empty;
    }
  }

  final Map<String, ExerciseDemo> _byName;

  bool get isEmpty => _byName.isEmpty;

  /// The demonstration for a movement's free-text [name]: the entry one of
  /// whose names folds to the same key. Equality only, never a guess.
  ExerciseDemo? match(String name) {
    final key = normaliseExerciseName(name);
    return key.isEmpty ? null : _byName[key];
  }
}
