import 'package:flutter/foundation.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mascot.dart' show MilestoneKind;

/// Threkir's App Store id, the one web's store badge links
/// (`apps/web/src/lib/marketing/platforms.ts`). iOS needs it to open the
/// listing's write-a-review page; Android finds the listing by package name.
const kAppStoreId = '6819364574';

/// A moment worth asking for a store rating at. Every one follows a run the
/// runner has just finished and seen saved (decisions § 2685).
enum ReviewMoment {
  /// A park course timed to its finish.
  courseFinished,

  /// The first 5K or the longest run yet, from what the phone holds.
  milestone,

  /// The 5th, 10th, 25th, 50th or 100th run this phone holds.
  runCount,
}

/// What the throttle remembers on this device. Device-local, like
/// `hold_to_stop_learned`: whether this phone has asked is a fact about the
/// install, and the store throttles per install too.
@immutable
class ReviewPromptState {
  /// The first time this install evaluated a prompt, so "not on first launch"
  /// holds for an install that predates the feature as well.
  final DateTime? firstSeenAt;
  final DateTime? lastAskedAt;
  final String? lastAskedVersion;

  const ReviewPromptState({
    this.firstSeenAt,
    this.lastAskedAt,
    this.lastAskedVersion,
  });
}

/// When to ask for a store rating. Pure, so every rule has a test.
///
/// Apple allows only the system prompt (`SKStoreReviewController`), never a
/// custom "do you like the app?" gate in front of it, and Play forbids
/// incentives; so there is no pre-prompt, no sentiment question and no
/// reward. This class only picks a good moment and holds back. The OS
/// throttles further (Apple shows it at most three times in 365 days, Play
/// applies an undisclosed quota) and may show nothing at all.
class ReviewPromptPolicy {
  const ReviewPromptPolicy();

  /// Runs this phone must hold before any ask: never on a first run.
  static const minCompletedRuns = 3;

  /// Days since this install first evaluated a prompt: never on the day the
  /// app was first opened.
  static const minDaysSinceFirstSeen = 2;

  /// Days between asks, whatever the version: three a year at most, Apple's
  /// own ceiling.
  static const minDaysBetweenAsks = 120;

  /// The run counts that are a moment of their own.
  static const runCountMoments = {5, 10, 25, 50, 100};

  /// The moment a clean finish earns, most notable first, or null.
  static ReviewMoment? momentFor({
    required bool courseFinished,
    required MilestoneKind? milestone,
    required int completedRuns,
  }) {
    if (courseFinished) return ReviewMoment.courseFinished;
    if (milestone != null && milestone != MilestoneKind.firstRun) {
      return ReviewMoment.milestone;
    }
    if (runCountMoments.contains(completedRuns)) return ReviewMoment.runCount;
    return null;
  }

  /// Whether to ask now. [recording] is any live recording state (counting
  /// down, recording, paused); [hadError] is a failed save or sync, or a DNF.
  bool shouldAsk({
    required ReviewMoment? moment,
    required bool recording,
    required bool hadError,
    required int completedRuns,
    required ReviewPromptState state,
    required String appVersion,
    required DateTime now,
  }) {
    if (recording || hadError || moment == null) return false;
    if (completedRuns < minCompletedRuns) return false;
    final firstSeen = state.firstSeenAt;
    if (firstSeen == null ||
        now.difference(firstSeen) <
            const Duration(days: minDaysSinceFirstSeen)) {
      return false;
    }
    if (appVersion.isNotEmpty && state.lastAskedVersion == appVersion) {
      return false;
    }
    final lastAsked = state.lastAskedAt;
    if (lastAsked != null &&
        now.difference(lastAsked) < const Duration(days: minDaysBetweenAsks)) {
      return false;
    }
    return true;
  }
}

const kReviewFirstSeenKey = 'review_prompt_first_seen_ms';
const kReviewLastAskedKey = 'review_prompt_last_asked_ms';
const kReviewLastVersionKey = 'review_prompt_last_version';

/// Runs [ReviewPromptPolicy] against this device's state and, when it says
/// yes, asks the store's own in-app review sheet. Every failure is logged and
/// swallowed: a rating prompt must never disturb the run it follows.
class ReviewPrompter {
  final ReviewPromptPolicy policy;
  final Future<SharedPreferences> Function() _prefs;
  final Future<bool> Function() _isAvailable;
  final Future<void> Function() _request;
  final Future<String> Function() _appVersion;
  final DateTime Function() _now;

  ReviewPrompter({
    this.policy = const ReviewPromptPolicy(),
    Future<SharedPreferences> Function()? prefs,
    Future<bool> Function()? isAvailable,
    Future<void> Function()? request,
    Future<String> Function()? appVersion,
    DateTime Function()? now,
  }) : _prefs = prefs ?? SharedPreferences.getInstance,
       _isAvailable = isAvailable ?? InAppReview.instance.isAvailable,
       _request = request ?? InAppReview.instance.requestReview,
       _appVersion = appVersion ?? _installedVersion,
       _now = now ?? DateTime.now;

  static Future<String> _installedVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  /// Asks for a rating if [moment] earns one and the throttle allows it.
  /// Returns whether the store was asked (the OS may still show nothing).
  ///
  /// [isRecording] is read twice: before any I/O, and again right before the
  /// store is asked, because the platform reads between them take real time
  /// and a runner who taps Done and then Start is counting down by then.
  Future<bool> maybeAsk({
    required ReviewMoment? moment,
    required bool Function() isRecording,
    required bool hadError,
    required int completedRuns,
  }) async {
    if (isRecording() || hadError || moment == null) return false;
    try {
      final prefs = await _prefs();
      final now = _now();
      var firstSeenMs = prefs.getInt(kReviewFirstSeenKey);
      if (firstSeenMs == null) {
        firstSeenMs = now.millisecondsSinceEpoch;
        await prefs.setInt(kReviewFirstSeenKey, firstSeenMs);
      }
      final lastMs = prefs.getInt(kReviewLastAskedKey);
      final state = ReviewPromptState(
        firstSeenAt: DateTime.fromMillisecondsSinceEpoch(firstSeenMs),
        lastAskedAt: lastMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(lastMs),
        lastAskedVersion: prefs.getString(kReviewLastVersionKey),
      );
      final version = await _appVersion();
      if (!policy.shouldAsk(
        moment: moment,
        recording: isRecording(),
        hadError: hadError,
        completedRuns: completedRuns,
        state: state,
        appVersion: version,
        now: now,
      )) {
        return false;
      }
      if (!await _isAvailable()) return false;
      if (isRecording()) return false;
      // Stamped before the call: a sheet the OS declines to show still spends
      // this version's turn, so a quiet OS is not asked after every run.
      await prefs.setInt(kReviewLastAskedKey, now.millisecondsSinceEpoch);
      await prefs.setString(kReviewLastVersionKey, version);
      await _request();
      return true;
    } catch (e) {
      debugPrint('review prompt failed: $e');
      return false;
    }
  }
}

/// The app-wide prompter the run screen asks through.
final ReviewPrompter appReviewPrompter = ReviewPrompter();

/// Opens Threkir's store listing (on iOS, its write-a-review page) from the
/// Settings row. The runner asked, so this is not throttled; a failure throws
/// for the caller to report.
Future<void> openStoreListing() =>
    InAppReview.instance.openStoreListing(appStoreId: kAppStoreId);
