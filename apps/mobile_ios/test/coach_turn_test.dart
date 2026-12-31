import 'package:flutter_test/flutter_test.dart';

import '../lib/coach_turn.dart';

TurnMessage _user(String? id, String content) =>
    (id: id, role: 'user', content: content);
TurnMessage _coach(String? id, String content) =>
    (id: id, role: 'assistant', content: content);

int _index(List<TurnMessage> shown, String id, String role, String content) =>
    liveRowIndex(shown, id: id, role: role, content: content);

void main() {
  test('only a refusal proves a question was not saved', () {
    for (final status in [400, 401, 403, 404, 409, 429]) {
      expect(mayHaveSaved(status), isFalse, reason: '$status');
    }
    for (final status in [null, 200, 500, 502, 503, 504]) {
      expect(mayHaveSaved(status), isTrue, reason: '$status');
    }
  });

  test('a saved question is a row that was not there before', () {
    final rows = [
      _user('a', 'How far?'),
      _coach('b', 'Easy 5k.'),
      _user('c', 'How far?'),
    ];
    expect(savedQuestionId(rows, {'a', 'b'}, 'How far?'), 'c');
  });

  test('the same question asked earlier is not proof this one was saved', () {
    final rows = [_user('a', 'How far?'), _coach('b', 'Easy 5k.')];
    expect(savedQuestionId(rows, {'a', 'b'}, 'How far?'), isNull);
    expect(savedQuestionId([_coach('d', 'How far?')], {}, 'How far?'), isNull);
    expect(savedQuestionId([_user('d', 'How fast?')], {}, 'How far?'), isNull);
  });

  test('a live row lands on the bubble already drawn for it', () {
    final shown = [
      _user('a', 'One'),
      _user(null, 'Two'),
      _coach(null, 'Run ea'),
    ];
    expect(_index(shown, 'a', 'user', 'One'), 0);
    expect(_index(shown, 'x', 'user', 'Two'), 1);
    expect(_index(shown, 'y', 'assistant', 'Run easy today.'), 2);
  });

  test('a live row that is no bubble on screen is a message of its own', () {
    final shown = [_user('a', 'One'), _user(null, 'Two'), _coach(null, '')];
    expect(_index(shown, 'x', 'user', 'Three'), -1);
    expect(_index(shown, 'x', 'user', 'One'), -1);
    expect(_index(shown, 'y', 'assistant', 'Run easy.'), -1);
  });

  test('an answer is cut until something follows it', () {
    const none = (questionId: 'a', partial: '', turnId: null);
    const part = (questionId: 'a', partial: 'Run ea', turnId: 't1');
    final one = _user('a', 'One');
    expect(stillCut([one], none), isTrue);
    expect(stillCut([one, _coach(null, 'Run ea')], part), isTrue);
    expect(stillCut([one, _coach('b', 'Run easy.')], none), isFalse);
    expect(stillCut([one, _coach('b', 'Run easy.')], part), isFalse);
    expect(
      stillCut([one, _coach('b', 'Run ea'), _user('c', 'Two')], part),
      isFalse,
    );
    expect(stillCut([_user('z', 'One')], none), isFalse);
    expect(stillCut([one], null), isFalse);
  });

  test('a question left without a reply is cut only once it is overdue', () {
    final asked = DateTime.utc(2026, 6, 1, 8);
    final late = asked.add(coachReplyOverdue + const Duration(seconds: 1));
    expect(overdueQuestion(_user('a', 'One'), asked, late), (
      questionId: 'a',
      partial: '',
      turnId: null,
    ));
    expect(
      overdueQuestion(
        _user('a', 'One'),
        asked,
        asked.add(const Duration(seconds: 30)),
      ),
      isNull,
    );
    expect(overdueQuestion(_coach('b', 'Run easy.'), asked, late), isNull);
    expect(overdueQuestion(_user(null, 'One'), asked, late), isNull);
    expect(overdueQuestion(_user('a', 'One'), null, late), isNull);
    expect(overdueQuestion(null, asked, late), isNull);
  });

  test('only a 409 that names the question says the server has it in hand', () {
    expect(turnInHand(409, 'coach_turn_answering'), isTrue);
    expect(turnInHand(409, 'coach_turn_answered'), isTrue);
    expect(turnInHand(409, null), isFalse);
    expect(turnInHand(503, 'coach_turn_answering'), isFalse);
  });

  test('an answer has arrived when the conversation ends with one that is '
      'new', () {
    final rows = [_user('a', 'How far?'), _coach('b', 'Easy 5k.')];
    expect(answerArrived(rows, {'a'}), isTrue);
    expect(answerArrived(rows, {'a', 'b'}), isFalse);
    expect(answerArrived(rows.sublist(0, 1), {}), isFalse);
    expect(answerArrived([], {}), isFalse);
  });

  test('an answer the server has given may have been on screen already', () {
    final rows = [_user('a', 'How far?'), _coach('b', 'Easy 5k.')];
    const known = {'a', 'b'};
    expect(answeredInView(rows, known, null), isTrue);
    expect(answeredInView(rows, known, 'How far?'), isFalse);
    expect(answeredInView(rows.sublist(0, 1), known, null), isFalse);
  });

  test('the cut question typed again is the same question', () {
    const cut = (questionId: 'c', partial: '', turnId: 't1');
    final shown = [
      _user('a', 'How far?'),
      _coach('b', 'Easy 5k.'),
      _user('c', 'How fast?'),
    ];
    expect(isCutQuestion(shown, cut, 'How fast?'), isTrue);
    expect(isCutQuestion(shown, cut, 'How far?'), isFalse);
    expect(
      isCutQuestion([...shown, _coach('d', 'Easy.')], cut, 'How fast?'),
      isFalse,
    );
    expect(isCutQuestion(shown, null, 'How fast?'), isFalse);
  });

  test('a question asked after the one that stopped is seen', () {
    final shown = [_user('a', 'How far?'), _coach('b', 'Easy 5k.')];
    final later = [...shown, _user('c', 'How fast?')];
    expect(askedAfter(shown, 'a'), isFalse);
    expect(askedAfter(later, 'a'), isTrue);
    expect(askedAfter(later, 'c'), isFalse);
    expect(askedAfter(shown, 'gone'), isFalse);
  });

  test('an id is repeated only for the same ask, about the same question', () {
    AskedTurn asked(String? text, {String? question}) => (
      text: text,
      anchorId: null,
      questionId: question,
      planId: 'p1',
      turnId: 't1',
    );
    String? id(
      AskedTurn? last,
      String? text, {
      String? anchor,
      String? question,
      String? plan = 'p1',
    }) => repeatedTurnId(
      last,
      text: text,
      anchorId: anchor,
      questionId: question,
      planId: plan,
    );
    final sent = asked('How far?');
    final again = asked(null, question: 'a');
    expect(id(sent, 'How far?'), 't1');
    expect(id(sent, 'How fast?'), isNull);
    expect(id(sent, 'How far?', anchor: 'x'), isNull);
    expect(id(sent, 'How far?', plan: null), isNull);
    expect(id(again, null, question: 'a'), 't1');
    expect(id(again, null, question: 'c'), isNull);
    expect(id(asked(null), null), isNull);
    expect(id(null, 'How far?'), isNull);
    final thread = [_coach('b', 'Easy 5k.'), _user('c', 'How fast?')];
    expect(askedQuestionId(thread, null), 'c');
    expect(askedQuestionId(thread, 'How far?'), isNull);
    expect(askedQuestionId(thread.sublist(0, 1), null), isNull);
    expect(askedQuestionId([], null), isNull);
  });
}
