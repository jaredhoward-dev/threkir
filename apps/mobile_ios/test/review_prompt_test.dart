import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/mascot.dart' show MilestoneKind;
import '../lib/review_prompt.dart';

void main() {
  const policy = ReviewPromptPolicy();
  final now = DateTime(2026, 12, 1, 9);
  final seasoned = ReviewPromptState(
    firstSeenAt: now.subtract(const Duration(days: 30)),
  );

  bool ask({
    ReviewMoment? moment = ReviewMoment.milestone,
    bool recording = false,
    bool hadError = false,
    int completedRuns = 12,
    ReviewPromptState? state,
    String version = '1.4.0',
  }) => policy.shouldAsk(
    moment: moment,
    recording: recording,
    hadError: hadError,
    completedRuns: completedRuns,
    state: state ?? seasoned,
    appVersion: version,
    now: now,
  );

  group('momentFor', () {
    test('a finished park course is a moment, ahead of the rest', () {
      expect(
        ReviewPromptPolicy.momentFor(
          courseFinished: true,
          milestone: MilestoneKind.longest,
          completedRuns: 5,
        ),
        ReviewMoment.courseFinished,
      );
    });

    test('a first 5K or a longest run is a moment, a first run is not', () {
      expect(
        ReviewPromptPolicy.momentFor(
          courseFinished: false,
          milestone: MilestoneKind.first5k,
          completedRuns: 7,
        ),
        ReviewMoment.milestone,
      );
      expect(
        ReviewPromptPolicy.momentFor(
          courseFinished: false,
          milestone: MilestoneKind.firstRun,
          completedRuns: 1,
        ),
        isNull,
      );
    });

    test('the run-count moments, and nothing between them', () {
      for (final n in [5, 10, 25, 50, 100]) {
        expect(
          ReviewPromptPolicy.momentFor(
            courseFinished: false,
            milestone: null,
            completedRuns: n,
          ),
          ReviewMoment.runCount,
          reason: '$n',
        );
      }
      for (final n in [1, 3, 4, 6, 11, 99]) {
        expect(
          ReviewPromptPolicy.momentFor(
            courseFinished: false,
            milestone: null,
            completedRuns: n,
          ),
          isNull,
          reason: '$n',
        );
      }
    });
  });

  group('shouldAsk', () {
    test('a moment on a seasoned install asks', () {
      expect(ask(), isTrue);
    });

    test('never while recording', () {
      expect(ask(recording: true), isFalse);
    });

    test('never after an error', () {
      expect(ask(hadError: true), isFalse);
    });

    test('never without a moment', () {
      expect(ask(moment: null), isFalse);
    });

    test('never before the third run', () {
      expect(ask(completedRuns: 2), isFalse);
      expect(ask(completedRuns: 3), isTrue);
    });

    test('never on first launch, nor within two days of it', () {
      expect(ask(state: const ReviewPromptState()), isFalse);
      expect(
        ask(
          state: ReviewPromptState(
            firstSeenAt: now.subtract(const Duration(days: 1)),
          ),
        ),
        isFalse,
      );
      expect(
        ask(
          state: ReviewPromptState(
            firstSeenAt: now.subtract(const Duration(days: 2)),
          ),
        ),
        isTrue,
      );
    });

    test('once per version', () {
      final asked = ReviewPromptState(
        firstSeenAt: now.subtract(const Duration(days: 400)),
        lastAskedAt: now.subtract(const Duration(days: 200)),
        lastAskedVersion: '1.4.0',
      );
      expect(ask(state: asked), isFalse);
      expect(ask(state: asked, version: '1.5.0'), isTrue);
    });

    test('at most every 120 days, whatever the version', () {
      ReviewPromptState askedDaysAgo(int days) => ReviewPromptState(
        firstSeenAt: now.subtract(const Duration(days: 400)),
        lastAskedAt: now.subtract(Duration(days: days)),
        lastAskedVersion: '1.3.0',
      );
      expect(ask(state: askedDaysAgo(119)), isFalse);
      expect(ask(state: askedDaysAgo(120)), isTrue);
    });
  });

  group('ReviewPrompter', () {
    late int requests;
    late DateTime clock;

    ReviewPrompter prompter({bool available = true}) => ReviewPrompter(
      isAvailable: () async => available,
      request: () async => requests++,
      appVersion: () async => '1.4.0',
      now: () => clock,
    );

    Future<bool> maybeAsk(
      ReviewPrompter p, {
      bool recording = false,
      bool hadError = false,
      ReviewMoment? moment = ReviewMoment.courseFinished,
    }) => p.maybeAsk(
      moment: moment,
      isRecording: () => recording,
      hadError: hadError,
      completedRuns: 8,
    );

    setUp(() {
      requests = 0;
      clock = now;
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'the first evaluation only stamps the install, and asks nothing',
      () async {
        final p = prompter();
        expect(await maybeAsk(p), isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt(kReviewFirstSeenKey), now.millisecondsSinceEpoch);
        expect(requests, 0);
      },
    );

    test(
      'asks once the install is seasoned, then not again this version',
      () async {
        final p = prompter();
        await maybeAsk(p);
        clock = now.add(const Duration(days: 3));
        expect(await maybeAsk(p), isTrue);
        expect(requests, 1);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(kReviewLastVersionKey), '1.4.0');
        clock = now.add(const Duration(days: 300));
        expect(await maybeAsk(p), isFalse);
        expect(requests, 1);
      },
    );

    test('a recording never reads the throttle or asks', () async {
      SharedPreferences.setMockInitialValues({
        kReviewFirstSeenKey: now
            .subtract(const Duration(days: 30))
            .millisecondsSinceEpoch,
      });
      expect(await maybeAsk(prompter(), recording: true), isFalse);
      expect(await maybeAsk(prompter(), hadError: true), isFalse);
      expect(requests, 0);
    });

    test('a recording that starts during the platform reads is not asked '
        'over', () async {
      SharedPreferences.setMockInitialValues({
        kReviewFirstSeenKey: now
            .subtract(const Duration(days: 30))
            .millisecondsSinceEpoch,
      });
      var recording = false;
      final p = ReviewPrompter(
        isAvailable: () async {
          // Done, then Start: the countdown begins while the store is read.
          recording = true;
          return true;
        },
        request: () async => requests++,
        appVersion: () async => '1.4.0',
        now: () => clock,
      );
      final asked = await p.maybeAsk(
        moment: ReviewMoment.courseFinished,
        isRecording: () => recording,
        hadError: false,
        completedRuns: 8,
      );
      expect(asked, isFalse);
      expect(requests, 0);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getInt(kReviewLastAskedKey),
        isNull,
        reason: 'an ask that never reached the store spends no turn',
      );
    });

    test('no store on the device spends nothing', () async {
      SharedPreferences.setMockInitialValues({
        kReviewFirstSeenKey: now
            .subtract(const Duration(days: 30))
            .millisecondsSinceEpoch,
      });
      expect(await maybeAsk(prompter(available: false)), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kReviewLastAskedKey), isNull);
      expect(requests, 0);
    });

    test('a failing store call is swallowed', () async {
      SharedPreferences.setMockInitialValues({
        kReviewFirstSeenKey: now
            .subtract(const Duration(days: 30))
            .millisecondsSinceEpoch,
      });
      final p = ReviewPrompter(
        isAvailable: () async => true,
        request: () async => throw Exception('store down'),
        appVersion: () async => '1.4.0',
        now: () => clock,
      );
      expect(await maybeAsk(p), isFalse);
    });
  });
}
