import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

/// Two states, and the difference between them is the whole point: a retryable
/// failure comes back on its own, a blocked one never will. decisions § 1070.
void main() {
  test('a run named by neither set landed', () {
    const outcome = RunPushOutcome();
    expect(outcome.failedIds, isEmpty);
    expect(outcome.failedCount, 0);
    expect(outcome.isEmpty, isTrue);
  });

  test('failedIds is the union — the set a caller subtracts before marking',
      () {
    const outcome = RunPushOutcome(
      retryable: {'r-net'},
      blocked: {'r-big': RunPushBlockReason.trackTooLarge},
    );
    expect(outcome.failedIds, {'r-net', 'r-big'});
    expect(outcome.failedCount, 2);
    expect(outcome.isEmpty, isFalse);
  });

  test('a blocked-only outcome is still a failure', () {
    // A caller that reads only `retryable` would mark a parked run synced and
    // lose it: the row was never upserted.
    const outcome = RunPushOutcome(
      blocked: {'r-big': RunPushBlockReason.trackTooLarge},
    );
    expect(outcome.isEmpty, isFalse);
    expect(outcome.failedIds, {'r-big'});
  });

  test('copyWith changes only what it names', () {
    final cause = Exception('down');
    final outcome = RunPushOutcome(
      retryable: const {'a'},
      blocked: const {'b': RunPushBlockReason.trackTooLarge},
      refused: const {'c': '23514'},
      trackFailed: const {'d'},
      unsent: const {'e'},
      unconfirmed: const {'f'},
      interruptedBy: cause,
      uncompared: const {'g'},
      alreadyStored: const {'h': 'i'},
      holdsMore: const {'h'},
      inTrash: const {'j'},
    ).copyWith(retryable: {'z'});
    expect(outcome.retryable, {'z'});
    expect(outcome.blocked, {'b': RunPushBlockReason.trackTooLarge});
    expect(outcome.refused, {'c': '23514'});
    expect(outcome.trackFailed, {'d'});
    expect(outcome.unsent, {'e'});
    expect(outcome.unconfirmed, {'f'});
    expect(outcome.interruptedBy, cause);
    expect(outcome.copyWith(explained: true).interruptedBy, isNull);
    expect(outcome.uncompared, {'g'});
    expect(outcome.alreadyStored, {'h': 'i'});
    expect(outcome.holdsMore, {'h'});
    expect(outcome.inTrash, {'j'});
  });

  test('the reason names are on-disk values', () {
    // `LocalRunStore`'s `blocked_runs.json` persists `reason.name`, so a rename
    // orphans every run already parked under the old spelling — which then
    // reads as retryable again and resumes the loop the park exists to stop.
    expect(RunPushBlockReason.trackTooLarge.name, 'trackTooLarge');
    expect(RunPushBlockReason.durationOutOfRange.name, 'durationOutOfRange');
    // An app version from before this one drops the name it does not know and
    // sends the run, so a downgrade brings a deleted run back, never loses it.
    expect(RunPushBlockReason.deletedElsewhere.name, 'deletedElsewhere');
    expect(RunPushBlockReason.alreadyInAccount.name, 'alreadyInAccount');
    expect(RunPushBlockReason.otherCopyInTrash.name, 'otherCopyInTrash');
    expect(RunPushBlockReason.values, hasLength(5),
        reason: 'decisions § 986 refused a taxonomy with no reachable member; '
            'each member is earned by measuring a permanent failure (§ 1009, '
            '§ 2359) or a run the runner must decide about (§ 3160), and '
            'brings a sidecar-compatibility question with it');
  });
}
