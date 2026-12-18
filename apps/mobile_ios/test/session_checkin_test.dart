import 'package:flutter_test/flutter_test.dart';

import '../lib/session_checkin.dart';

void main() {
  test('the picker offers 0 through 10', () {
    expect(sessionCheckinScores, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
  });

  test('a score is an integer from 0 to 10', () {
    expect(isSessionCheckinScore(0), isTrue);
    expect(isSessionCheckinScore(10), isTrue);
    expect(isSessionCheckinScore(11), isFalse);
    expect(isSessionCheckinScore(-1), isFalse);
    expect(isSessionCheckinScore(4.5), isFalse);
    expect(isSessionCheckinScore('4'), isFalse);
  });

  test('parseSessionCheckin keeps a well-formed check-in', () {
    expect(parseSessionCheckin({'label': 'Back?', 'score': 3}),
        const SessionCheckin(label: 'Back?', score: 3));
  });

  test('parseSessionCheckin fails closed on a bad shape', () {
    expect(parseSessionCheckin(null), isNull);
    expect(parseSessionCheckin(const []), isNull);
    expect(parseSessionCheckin({'label': '', 'score': 3}), isNull);
    expect(parseSessionCheckin({'label': 'Back?', 'score': 12}), isNull);
    expect(parseSessionCheckin({'score': 3}), isNull);
  });

  test('a blank or missing label means the plan does not ask', () {
    expect(sessionCheckinLabel(null), isNull);
    expect(sessionCheckinLabel('   '), isNull);
    expect(sessionCheckinLabel(''), isNull);
    expect(sessionCheckinLabel(' Back? '), 'Back?');
  });

  test('the picker is shown only with health-data consent', () {
    expect(shouldAskSessionCheckin('Back?', true), isTrue);
    expect(shouldAskSessionCheckin('Back?', false), isFalse);
    expect(shouldAskSessionCheckin(null, true), isFalse);
  });

  test('the last check-in is the newest valid one of this plan', () {
    final rows = <Map<String, dynamic>>[
      {
        'metadata': {
          'session_plan_id': 'other',
          'session_checkin': {'label': 'x', 'score': 9},
        },
      },
      {
        'metadata': {'session_plan_id': 'p1'},
      },
      {
        'metadata': {
          'session_plan_id': 'p1',
          'session_checkin': {'label': 'x', 'score': 4},
        },
      },
      {
        'metadata': {
          'session_plan_id': 'p1',
          'session_checkin': {'label': 'x', 'score': 2},
        },
      },
    ];
    expect(lastSessionCheckin(rows, 'p1'),
        const SessionCheckin(label: 'x', score: 4));
  });

  test('the last check-in passes over a blank label, a bad score and a bad shape',
      () {
    final rows = <Map<String, dynamic>>[
      {
        'metadata': {
          'session_plan_id': 'p1',
          'session_checkin': {'label': '  ', 'score': 3},
        },
      },
      {
        'metadata': {
          'session_plan_id': 'p1',
          'session_checkin': {'label': 'x', 'score': 11},
        },
      },
      {
        'metadata': {'session_plan_id': 'p1', 'session_checkin': 'bad'},
      },
      {'metadata': null},
      {},
    ];
    expect(lastSessionCheckin(rows, 'p1'), isNull);
    final later = [
      ...rows,
      {
        'metadata': {
          'session_plan_id': 'p1',
          'session_checkin': {'label': 'y', 'score': 0},
        },
      },
    ];
    expect(lastSessionCheckin(later, 'p1'),
        const SessionCheckin(label: 'y', score: 0));
  });
}
