import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart' show ApiClient, AppVersionPolicy;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app_version_policy.dart';
import 'l10n/gen/app_localizations.dart';
import 'preferences.dart';
import 'review_prompt.dart' as review;
import 'screen_names.dart';
import 'screens/app_update_required_screen.dart';
import 'screens/run_screen.dart' show runSessionBusy;
import 'widgets/top_banner.dart';

/// The platform name the version policy is kept under.
String appVersionPlatform() => Platform.isIOS ? 'ios' : 'android';

Future<String?> _installedVersion() async {
  final info = await PackageInfo.fromPlatform();
  return info.version;
}

/// Completes once [recording] is false: an update that restarts the app
/// waits for the run to end.
Future<void> whenNotRecording(ValueListenable<bool> recording) {
  if (!recording.value) return Future.value();
  final done = Completer<void>();
  void listener() {
    if (recording.value) return;
    recording.removeListener(listener);
    if (!done.isCompleted) done.complete();
  }

  recording.addListener(listener);
  return done.future;
}

/// The required tier's update: Play's immediate update on Android when Play
/// offers one, otherwise the store listing (always, on iOS). A declined Play
/// update leaves the runner on the blocking page to try again.
Future<void> defaultRequiredUpdate() async {
  if (Platform.isAndroid) {
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability == UpdateAvailability.updateAvailable &&
          info.immediateUpdateAllowed) {
        final result = await InAppUpdate.performImmediateUpdate();
        if (result != AppUpdateResult.inAppUpdateFailed) return;
      }
    } catch (e) {
      debugPrint('app update: Play immediate update unavailable: $e');
    }
  }
  await review.openStoreListing();
}

/// The recommended tier's update: Play's flexible update on Android, which
/// downloads in the background and installs (restarting the app) only once no
/// run is recording; otherwise the store listing.
Future<void> defaultRecommendedUpdate(ValueListenable<bool> recording) async {
  if (Platform.isAndroid) {
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability == UpdateAvailability.updateAvailable &&
          info.flexibleUpdateAllowed) {
        final result = await InAppUpdate.startFlexibleUpdate();
        if (result == AppUpdateResult.success) {
          await whenNotRecording(recording);
          await InAppUpdate.completeFlexibleUpdate();
        }
        return;
      }
    } catch (e) {
      debugPrint('app update: Play flexible update unavailable: $e');
    }
  }
  await review.openStoreListing();
}

/// Reads the app version policy on launch and on a resume after a long
/// background, and acts on it (decisions § 2874): below the minimum, the
/// blocking [AppUpdateRequiredScreen]; below the recommended version, a top
/// banner offering the update, once per recommended version.
///
/// Fail-open: a failed or empty read, or a version it cannot parse, asks for
/// nothing. Nothing is shown while any part of a run is on screen or owed
/// ([runSessionBusy]: a start under way, the countdown, the recording, its
/// summary, or a recovered run awaiting its prompt); the decision waits for
/// the run to be done with.
class AppUpdateGate with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> navigatorKey;
  final Preferences preferences;
  final Future<AppVersionPolicy?> Function() readPolicy;
  final Future<String?> Function() installedVersion;
  final Future<void> Function() requiredUpdate;
  final Future<void> Function() recommendedUpdate;
  final ValueListenable<bool> recording;
  final DateTime Function() now;

  /// How long the app must sit in the background before a resume reads the
  /// policy again.
  final Duration resumeAfter;

  AppUpdateGate({
    required this.navigatorKey,
    required this.preferences,
    required this.readPolicy,
    Future<String?> Function()? installedVersion,
    Future<void> Function()? requiredUpdate,
    Future<void> Function()? recommendedUpdate,
    ValueListenable<bool>? recording,
    DateTime Function()? now,
    this.resumeAfter = const Duration(minutes: 30),
  })  : installedVersion = installedVersion ?? _installedVersion,
        requiredUpdate = requiredUpdate ?? defaultRequiredUpdate,
        recording = recording ?? runSessionBusy,
        recommendedUpdate = recommendedUpdate ??
            (() => defaultRecommendedUpdate(recording ?? runSessionBusy)),
        now = now ?? DateTime.now;

  /// The gate for this platform over [api].
  factory AppUpdateGate.forApi(
    ApiClient api, {
    required GlobalKey<NavigatorState> navigatorKey,
    required Preferences preferences,
  }) {
    final platform = appVersionPlatform();
    return AppUpdateGate(
      navigatorKey: navigatorKey,
      preferences: preferences,
      readPolicy: () => api.fetchAppVersionPolicy(platform),
    );
  }

  bool _checking = false;
  DateTime? _backgroundedAt;
  MaterialPageRoute<void>? _blocking;
  ({AppUpdateRequirement requirement, String? recommended})? _waiting;

  /// Whether the blocking page is up.
  bool get blocking => _blocking?.isActive ?? false;

  /// Starts watching the app lifecycle and reads the policy after the first
  /// frame.
  void start() {
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(check()));
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    recording.removeListener(_onRecordingChanged);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _backgroundedAt ??= now();
      case AppLifecycleState.resumed:
        final since = _backgroundedAt;
        _backgroundedAt = null;
        if (since != null && now().difference(since) >= resumeAfter) {
          unawaited(check());
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Reads the policy and acts on it. Never throws.
  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      final AppVersionPolicy? policy;
      try {
        policy = await readPolicy();
      } catch (e) {
        debugPrint('app update: the version policy read failed: $e');
        return;
      }
      String? installed;
      try {
        installed = await installedVersion();
      } catch (e) {
        debugPrint('app update: the installed version is unknown: $e');
        return;
      }
      final requirement = appUpdateRequirement(
        installed: installed,
        minimum: policy?.minimum,
        recommended: policy?.recommended,
      );
      _apply(requirement, policy?.recommended);
    } finally {
      _checking = false;
    }
  }

  void _apply(AppUpdateRequirement requirement, String? recommended) {
    if (requirement != AppUpdateRequirement.required) _lift();
    if (requirement == AppUpdateRequirement.none) {
      _waiting = null;
      return;
    }
    if (recording.value) {
      if (_waiting == null) recording.addListener(_onRecordingChanged);
      _waiting = (requirement: requirement, recommended: recommended);
      return;
    }
    switch (requirement) {
      case AppUpdateRequirement.required:
        _block();
      case AppUpdateRequirement.recommended:
        if (recommended != null) _prompt(recommended);
      case AppUpdateRequirement.none:
        break;
    }
  }

  void _onRecordingChanged() {
    if (recording.value) return;
    recording.removeListener(_onRecordingChanged);
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null) _apply(waiting.requirement, waiting.recommended);
  }

  void _block() {
    if (blocking) return;
    final navigator = navigatorKey.currentState;
    if (navigator == null) return;
    final route = MaterialPageRoute<void>(
      settings: ScreenName.appUpdateRequired.settings,
      builder: (_) => AppUpdateRequiredScreen(onUpdate: requiredUpdate),
    );
    _blocking = route;
    try {
      unawaited(navigator.push(route));
    } catch (e) {
      _blocking = null;
      debugPrint('app update: the update-required page did not open: $e');
    }
  }

  void _lift() {
    final route = _blocking;
    _blocking = null;
    if (route == null || !route.isActive) return;
    try {
      route.navigator?.removeRoute(route);
    } catch (e) {
      debugPrint('app update: the update-required page did not close: $e');
    }
  }

  void _prompt(String recommended) {
    if (preferences.updatePromptDismissedVersion == recommended) return;
    final context = navigatorKey.currentContext;
    if (context == null) return;
    final l10n = AppLocalizations.of(context);
    showTopBanner(
      context,
      l10n.updateRecommendedMessage,
      actionLabel: l10n.updateRecommendedAction,
      onAction: () => unawaited(_runRecommended()),
      duration: kTopBannerMaxDuration,
    );
    unawaited(_remember(recommended));
  }

  Future<void> _remember(String recommended) async {
    try {
      await preferences.setUpdatePromptDismissedVersion(recommended);
    } catch (e) {
      debugPrint('app update: the prompt could not be remembered: $e');
    }
  }

  Future<void> _runRecommended() async {
    try {
      await recommendedUpdate();
    } catch (e) {
      debugPrint('app update: the recommended update did not open: $e');
      final context = navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      showTopBanner(
        context,
        AppLocalizations.of(context).updateStoreFailed,
        duration: kTopBannerMaxDuration,
      );
    }
  }
}
