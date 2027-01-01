// The compiler makes every caller hand a store a mark. This finds one that
// takes it too late to say whose the row is (decisions § 3475).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Where a mark is taken when its action starts. A form takes its own in
/// `initState`, because what is typed or listed there belongs to whoever
/// opened it, so a new entry here needs a reason a form's would not do.
const _taken = {
  'backup.dart _fillHeldGymSets': 'one answer from the server',
  'backup.dart _restoreOffline': 'one restore',
  'changed_items.dart _showFood': 'one answer from the server',
  'changed_items.dart _showRoutine': 'one answer from the server',
  'gym_session_draft.dart refreshOpenGymDraft': 'one answer from the server',
  'local_gym_store.dart _carryOutOwed':
      'for whoever is signed in once a sign-out under way is done',
  'local_gym_store.dart pullOne': 'one answer from the server',
  'local_routine_store.dart saveAsNew': 'copies a row the store holds',
  'local_routine_store.dart upsertFromServer': 'runs inside refreshWith',
  'modality_log.dart logFoodFrom': 'before consent is asked for',
  'nutrition_saved_foods.dart saveEntriesAsMeal': 'before a name is asked for',
  'nutrition_saved_foods.dart saveEntriesAsRecipe':
      'before a name is asked for',
  'restored_items.dart _pull': 'one answer from the server',
  'screens/checkpoint_checkin_screen.dart _buildBody':
      'as a bib is typed; the screen stays open for many stamps',
  'screens/gym_detail_screen.dart _deleteInner': 'compared, not written with',
  'screens/gym_screen.dart _discardDraft': 'before it is confirmed',
  'screens/gym_screen.dart _saveDraftAsIs': 'one tap on a card',
  'screens/nutrition_screen.dart _accountCheck': 'compared, not written with',
  'screens/nutrition_screen.dart _addUsual': 'one tap on a food',
  'screens/nutrition_screen.dart _openLogSheet': 'before consent is asked for',
  'screens/routine_detail_screen.dart _delete': 'compared, not written with',
  'screens/routine_detail_screen.dart _edit': 'before the form is opened',
  'screens/routine_detail_screen.dart _startSession':
      'before the server is asked for a draft',
};

final _header = RegExp(r'^(?:  )?(?!return|await|if|for|final)(?:static )?'
    r'\w+(?:<.*>)?\??(?: Function\(\))? (\w+)\(');

/// The function around [at] in [code], and its text up to there.
({String name, String before}) _enclosing(String code, int at) {
  final lines = code.substring(0, at).split('\n');
  for (var i = lines.length - 1; i >= 0; i--) {
    final m = _header.firstMatch(lines[i]);
    if (m == null) continue;
    return (
      name: m.group(1)!,
      before: lines.sublist(i).join('\n'),
    );
  }
  return (name: '?', before: '');
}

/// What a source file under `lib/` does wrong, and where it takes a mark.
({List<String> wrong, Set<String> taken}) _check(String path, String source) {
  final code = source
      .split('\n')
      .map((l) => l.trimLeft().startsWith('//') ? '' : l)
      .join('\n');
  final wrong = <String>[];
  final taken = <String>{};
  if (path != 'offline_sync_store.dart') {
    for (final m in RegExp(r'\baccountMark\b').allMatches(code)) {
      final (:name, :before) = _enclosing(code, m.start);
      final where = '$path $name';
      if (RegExp(r'\blate\b[^;{]*$').hasMatch(before)) {
        wrong.add('$where: a late initialiser takes it at the first save');
      }
      // A store has to be open to give one, and another branch of a switch is
      // not before it.
      final waited = before
          .split(RegExp(r'\n +case [^\n]*:\n'))
          .last
          .replaceAll(RegExp(r'await _\w*[sS]tore\(\)'), '');
      if (RegExp(r'\bawait\b').hasMatch(waited)) {
        wrong.add('$where: takes it after an await');
      }
      if (name == 'initState') continue;
      taken.add(where);
      if (!_taken.containsKey(where)) {
        wrong.add('$where: take it in initState, or list it here');
      }
    }
    for (final m in RegExp(r'(?<!super)\.persist\(|(?<![.\w])persist\(')
        .allMatches(code)) {
      wrong.add('$path ${_enclosing(code, m.start).name}: '
          'a new row goes through addRow, which asks for a mark');
    }
  }
  return (wrong: wrong, taken: taken);
}

void main() {
  test('every mark is taken before the action it is for waits', () {
    final wrong = <String>[];
    final taken = <String>{};
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final found =
          _check(f.path.substring('lib/'.length), f.readAsStringSync());
      wrong.addAll(found.wrong);
      taken.addAll(found.taken);
    }
    expect(wrong, isEmpty);
    expect(_taken.keys.toSet().difference(taken), isEmpty,
        reason: 'listed, but takes no mark any more');
  });

  test('main says who is signed in, or nobody\'s form can be saved after they '
      'come back (decisions § 3512)', () {
    expect(
        File('lib/main.dart').readAsStringSync(),
        contains(
            'OfflineSyncStore.currentUserIdProvider = () => api?.userId;'));
  });

  test('a caller that skips it is found', () {
    List<String> wrong(String body) => _check('screens/new_screen.dart', body)
        .wrong
        .map((w) => w.split(': ').last)
        .toList();
    const late = 'takes it after an await';
    const unlisted = 'take it in initState, or list it here';

    expect(wrong('''
  Future<void> _save() async {
    final ok = await ask();
    await store.createLocal(mark: store.accountMark(), name: 'A');
  }
'''), [late, unlisted]);
    expect(wrong('''
  Future<void> _save() async {
    await store.createLocal(mark: store.accountMark(), name: 'A');
  }
'''), [late, unlisted]);
    expect(wrong('''
  void initState() {
    super.initState();
    _mark = widget.store.accountMark();
  }
'''), isEmpty);
    expect(wrong('''
  void initState() {
    super.initState();
  }

  late final _mark = widget.store.accountMark();
'''), ['a late initialiser takes it at the first save']);
    expect(wrong('''
  Future<void> _save() async {
    store.persist(row);
  }
'''), ['a new row goes through addRow, which asks for a mark']);
  });
}
