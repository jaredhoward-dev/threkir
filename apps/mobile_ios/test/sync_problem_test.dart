import 'package:core_models/core_models.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/sync_problem.dart';

/// What Sync all says about each way a run can stay behind (decisions § 3389).
void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  String? said(RunPushOutcome outcome, {int parked = 0}) =>
      syncProblem(l10n, outcome, parked: parked);

  test('nothing is said when every run landed', () {
    expect(said(const RunPushOutcome()), isNull);
  });

  for (final (what, outcome, line) in [
    (
      'a map that did not upload',
      const RunPushOutcome(retryable: {'a'}, trackFailed: {'a'}),
      'The map of 1 run could not be uploaded.'
    ),
    (
      'a run the server refused',
      const RunPushOutcome(retryable: {'a'}, refused: {'a': '23514'}),
      'The server did not accept 1 run. If this keeps happening, open the run '
          'and check its details.'
    ),
    (
      'a run the push never reached',
      const RunPushOutcome(retryable: {'a'}, unsent: {'a'}),
      '1 run has not been uploaded yet.'
    ),
    (
      'a run that could not be confirmed',
      const RunPushOutcome(retryable: {'a'}, unconfirmed: {'a'}),
      '1 run was sent, but the app could not check that it arrived.'
    ),
    (
      'an import that could not be compared',
      const RunPushOutcome(retryable: {'a'}, uncompared: {'a'}),
      '1 imported run is waiting, because the app could not check whether your '
          'account already has it.'
    ),
    (
      'a run with no reason given',
      const RunPushOutcome(retryable: {'a'}),
      '1 run has not been uploaded yet.'
    ),
  ]) {
    test('$what is said as that, and that it goes again', () {
      expect(said(outcome), '$line\n${l10n.historySyncTriesAgain}');
    });
  }

  test('two reasons keep a line each, and share the last one', () {
    expect(
        said(const RunPushOutcome(
          retryable: {'a', 'b', 'c'},
          refused: {'a': '23514'},
          unsent: {'b', 'c'},
        )),
        '${l10n.historySyncRefused(1)}\n${l10n.historySyncUnsent(2)}\n'
        '${l10n.historySyncTriesAgain}');
  });

  test('more than two are counted together', () {
    expect(
        said(const RunPushOutcome(
          retryable: {'a', 'b', 'c', 'd'},
          trackFailed: {'a'},
          refused: {'b': '23514'},
          unsent: {'c'},
          unconfirmed: {'d'},
        )),
        '4 runs are still waiting to upload, for different reasons.\n'
        '${l10n.historySyncTriesAgain}');
  });

  test('a push that stopped says what stopped it, not that a map failed', () {
    expect(
        said(RunPushOutcome(
          retryable: const {'a', 'b'},
          interruptedBy: Exception('Not authenticated'),
        )),
        l10n.authErrorNotSignedIn);
  });

  test('a run that needs the runner is named beside the ones that do not', () {
    expect(said(const RunPushOutcome(), parked: 1), l10n.historySyncBlocked(1));
    expect(
        said(const RunPushOutcome(retryable: {'a'}, trackFailed: {'a'}),
            parked: 1),
        '${l10n.historySyncTrackFailed(1)}\n${l10n.historySyncTriesAgain}\n'
        '${l10n.historySyncBlocked(1)}');
  });
}
