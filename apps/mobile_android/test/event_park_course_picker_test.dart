// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/event_park_course_picker.dart';

ParkCourseOption _option(String id, String name,
        [String parkName = 'Pony Pasture', String status = 'open']) =>
    ParkCourseOption(
        id: id, name: name, parkName: parkName, distanceM: 5000, status: status);

List<String> _ids(List<ParkCourseOption> xs) => [for (final o in xs) o.id];

void main() {
  group('parkCourseSearchTerm', () {
    test('is null until two characters are typed', () {
      expect(parkCourseSearchTerm(''), isNull);
      expect(parkCourseSearchTerm(' a '), isNull);
      expect(parkCourseSearchTerm('ab'), 'ab');
    });

    test('trims and leaves the text as typed for the literal match', () {
      expect(parkCourseSearchTerm('  river loop '), 'river loop');
      expect(parkCourseSearchTerm('100%_a*'), '100%_a*');
    });
  });

  group('parkCourseOptionFromRow', () {
    test('reads the name and distance from the segment and the park name '
        'from the park', () {
      final o = parkCourseOptionFromRow({
        'id': 'c1',
        'status': 'seasonal',
        'parks': {'name': 'Belle Isle'},
        'global_segments': {'name': 'Island Loop', 'distance_m': 2400},
      })!;
      expect([o.id, o.name, o.parkName, o.distanceM, o.status],
          ['c1', 'Island Loop', 'Belle Isle', 2400.0, 'seasonal']);
    });

    test('drops a course whose park or segment is hidden', () {
      const segment = {'name': 'Island Loop', 'distance_m': 2400};
      expect(
          parkCourseOptionFromRow({
            'id': 'c1',
            'status': 'open',
            'parks': null,
            'global_segments': segment,
          }),
          isNull);
      expect(
          parkCourseOptionFromRow({
            'id': 'c1',
            'status': 'open',
            'parks': {'name': 'Belle Isle'},
            'global_segments': null,
          }),
          isNull);
    });
  });

  group('mergeParkCourseOptions', () {
    test('lists a course once when both reads return it', () {
      final a = _option('a', 'River Loop', 'River Park');
      expect(_ids(mergeParkCourseOptions([a], [a], 'river')), ['a']);
    });

    test('puts a name that starts with the query first, then one that '
        'contains it, then park matches', () {
      final starts = _option('1', 'River Loop');
      final contains = _option('2', 'Big River Loop');
      final park = _option('3', 'Meadow Mile', 'River Park');
      expect(
          _ids(mergeParkCourseOptions([contains, starts], [park], ' RIVER ')),
          ['1', '2', '3']);
    });

    test('orders by name, then park, within a rank', () {
      final b = _option('1', 'Loop B');
      final a2 = _option('2', 'Loop A', 'Zed Park');
      final a1 = _option('3', 'Loop A', 'Alpha Park');
      expect(_ids(mergeParkCourseOptions([b, a2, a1], [], 'loop')),
          ['3', '2', '1']);
    });

    test('leaves out a closed course and keeps a seasonal one', () {
      final closed = _option('1', 'Loop A', 'Park', 'closed');
      final seasonal = _option('2', 'Loop B', 'Park', 'seasonal');
      expect(_ids(mergeParkCourseOptions([closed, seasonal], [], 'loop')),
          ['2']);
    });

    test('stops at the limit', () {
      final many = [for (var i = 0; i < 5; i++) _option('$i', 'Loop $i')];
      expect(_ids(mergeParkCourseOptions(many, [], 'loop', limit: 3)),
          ['0', '1', '2']);
    });
  });

  group('parkCourseIsPickable', () {
    test('is false only for a closed course', () {
      expect(parkCourseIsPickable(_option('1', 'Loop', 'Park', 'open')), isTrue);
      expect(parkCourseIsPickable(_option('1', 'Loop', 'Park', 'seasonal')),
          isTrue);
      expect(parkCourseIsPickable(_option('1', 'Loop', 'Park', 'closed')),
          isFalse);
    });
  });

  group('parkCourseIdForSave', () {
    test('keeps the picked course on a run or a ride', () {
      expect(parkCourseIdForSave('run', 'c1'), 'c1');
      expect(parkCourseIdForSave('cycle', 'c1'), 'c1');
    });

    test('is null with nothing picked and on an event that is not athletic',
        () {
      expect(parkCourseIdForSave('run', ''), isNull);
      expect(parkCourseIdForSave('class', 'c1'), isNull);
      expect(parkCourseIdForSave('social', 'c1'), isNull);
    });
  });

  group('isParkCourseNotLiveError', () {
    test('recognises the trigger refusal as the data layer throws it', () {
      expect(
          isParkCourseNotLiveError(const PostgrestException(
              message: 'event_park_course_not_live', code: '23514')),
          isTrue);
    });

    test('is false for another CHECK violation on the event and for other '
        'failures', () {
      expect(
          isParkCourseNotLiveError(const PostgrestException(
              message: 'violates check constraint "events_category_check"',
              code: '23514')),
          isFalse);
      expect(
          isParkCourseNotLiveError(const PostgrestException(
              message: 'event_park_course_not_live', code: '42501')),
          isFalse);
      expect(isParkCourseNotLiveError(Exception('event_park_course_not_live')),
          isFalse);
      expect(isParkCourseNotLiveError(null), isFalse);
    });
  });
}
