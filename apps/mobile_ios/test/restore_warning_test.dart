import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/backup.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/loggable_message.dart';
import '../lib/restore_warning.dart';

class _PostgrestShaped implements Exception {
  @override
  String toString() =>
      'PostgrestException(message: new row for relation "runs" violates '
      'check constraint "runs_hr_series_url_path_shape", code: 23514)';
}

void main() {
  // One warning of every kind, each carrying a raw failure whose text must
  // never reach the sentence. Iterating the enum means a new kind is covered
  // the moment it exists.
  List<RestoreWarning> everyKind() => [
        for (final kind in RestoreWarningKind.values)
          RestoreWarning(
            kind,
            itemId: 'run-abc',
            index: 4,
            columns: const ['legacy_pace'],
            error: _PostgrestShaped(),
          ),
      ];

  for (final locale in AppLocalizations.supportedLocales) {
    final l10n = lookupAppLocalizations(locale);

    test('$locale: no warning renders the caught failure as text', () {
      for (final w in everyKind()) {
        final text = restoreWarningText(l10n, w);
        expect(text, isNotEmpty, reason: w.kind.name);
        expect(text, isNot(contains('runs_hr_series_url_path_shape')),
            reason: w.kind.name);
        expect(text, isNot(contains('PostgrestException')),
            reason: w.kind.name);
      }
    });
  }

  final l10n = lookupAppLocalizations(const Locale('en'));

  test('a failure reads as its classified reason', () {
    final text = restoreWarningText(
      l10n,
      RestoreWarning(RestoreWarningKind.run,
          itemId: 'run-abc', error: _PostgrestShaped()),
    );
    expect(text, l10n.importRestoreWarnRun('run-abc', l10n.authErrorGeneric));
  });

  test('a row with no id is named by its 1-based position', () {
    expect(
      restoreWarningText(
          l10n, const RestoreWarning(RestoreWarningKind.runNoId, index: 0)),
      l10n.importRestoreWarnRunNoId(1),
    );
    expect(
      restoreWarningText(l10n,
          const RestoreWarning(RestoreWarningKind.route, index: 2)),
      l10n.importRestoreWarnRoute('#3', l10n.authErrorGeneric),
    );
  });

  test('a row whose id names a path is not said to have no id', () {
    for (final (isRun, noId, unusable) in [
      (true, l10n.importRestoreWarnRunNoId(3),
          l10n.importRestoreWarnRunUnusableId(3)),
      (false, l10n.importRestoreWarnRouteNoId(3),
          l10n.importRestoreWarnRouteUnusableId(3)),
    ]) {
      RestoreWarning of(Object? id) =>
          RestoreWarning.unusableId(id, isRun: isRun, index: 2);
      for (final id in [null, '', 7]) {
        expect(restoreWarningText(l10n, of(id)), noId, reason: '$id');
      }
      final named = of('../../jane-doe');
      expect(restoreWarningText(l10n, named), unusable);
      expect('$named', isNot(contains('jane-doe')));
    }
  });

  test('a gym workout or food entry with no usable id is named by position', () {
    expect(
        restoreWarningText(l10n,
            const RestoreWarning(RestoreWarningKind.gymUnusableId, index: 2)),
        l10n.importRestoreWarnGymUnusableId(3));
    expect(
        restoreWarningText(l10n,
            const RestoreWarning(RestoreWarningKind.foodUnusableId, index: 2)),
        l10n.importRestoreWarnFoodUnusableId(3));
  });

  test('the log line carries no archive-written text', () {
    // Reason: debugPrint output becomes a Sentry breadcrumb once the reader
    // consents, and the archive is a user-supplied file, so its row ids and
    // its JSON keys are text a stranger chose.
    final w = RestoreWarning(RestoreWarningKind.columnsDropped,
        itemId: 'Jane Doe 07700 900123',
        index: 4,
        columns: const ['home_address_42_acacia_avenue', 'b'],
        error: _PostgrestShaped());
    final line = '$w';
    expect(line, isNot(contains('Jane Doe')));
    expect(line, isNot(contains('home_address')));
    expect(line, isNot(contains('runs_hr_series_url_path_shape')));
    expect(line,
        'columnsDropped <invalid> #4 columns=2 ${loggableMessage('${_PostgrestShaped()}')}');
    expect(line, contains('PostgrestException'));
    expect(line, contains('23514'));
  });

  test('a uuid-shaped id stays in the log line', () {
    const id = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
    expect('${const RestoreWarning(RestoreWarningKind.run, itemId: id)}',
        'run $id');
  });

  test('an incomplete archive leads the list', () {
    final result = RestoreResult()
      ..warn(const RestoreWarning(RestoreWarningKind.runNoId, index: 0));
    BackupService.noteIncompleteArchive(
        {'complete': false, 'incomplete': ['tracks']}, result);
    expect(result.warnings.map((w) => w.kind), [
      RestoreWarningKind.archiveIncomplete,
      RestoreWarningKind.runNoId,
    ]);
    expect(result.archiveIncompleteSections, ['tracks']);
  });
}
