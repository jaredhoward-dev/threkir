import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import 'l10n/gen/app_localizations.dart';
import 'preferences.dart';
import 'screens/settings_body_metrics_screen.dart';
import 'settings_sync.dart';
import 'widgets/single_flight.dart';
import 'widgets/top_banner.dart';
import 'screen_names.dart';

/// Heart rate and the food log are kept only with health-data consent
/// (decisions § 2514). The database refuses a food-log write and strips a
/// run's heart rate without it; this file is where the app asks first, so a
/// runner is told why instead of meeting a refusal.

/// Whether the signed-in runner has health-data consent: true / false, or
/// null when it could not be read (offline before this session ever asked).
/// Signed out is false: consent is recorded on the account.
Future<bool?> healthDataConsented(ApiClient? api) async {
  if (api == null) return false;
  try {
    return await api.fetchHealthDataConsented();
  } catch (e) {
    debugPrint('health consent read failed: $e');
    return null;
  }
}

/// Keep each answer the server gives about health-data consent on the phone,
/// for [ensureFoodLogConsent] after a cold start with no signal.
void rememberHealthConsentAnswers(Preferences preferences) {
  ApiClient.onHealthDataConsentAnswer = (userId, consented) {
    unawaited(preferences
        .recordHealthConsentAnswer(userId, consented)
        .catchError((Object e) {
      debugPrint('health consent answer not kept: $e');
    }));
  };
}

/// How long the food form waits for the server when this phone already holds a
/// yes. Offline, the client's own retries hold the read for seven to ten.
const _rememberedConsentWait = Duration(seconds: 3);

/// Whether food may be logged now: the server's answer, or when it cannot be
/// read the last one it gave this account (decisions § 3166). No answer ever
/// read is a no. Only the food log uses this: its rows wait on the phone and
/// the database still refuses them without consent. The other callers of
/// [healthDataConsented] have their own rule for an unknown answer.
Future<bool> _foodLogConsented(
    ApiClient? api, Preferences? preferences) async {
  final prefs = preferences ?? activePreferences;
  bool remembered() {
    final userId = api?.userId;
    return userId != null && (prefs?.healthConsentOnRecord(userId) ?? false);
  }

  final read = healthDataConsented(api);
  if (!remembered()) return await read == true;
  final answer =
      await read.timeout(_rememberedConsentWait, onTimeout: () => null);
  return answer ?? remembered();
}

/// How long a meal photo waits for the server's answer.
const _liveConsentWait = Duration(seconds: 10);

/// Whether the account has health-data consent as the server sees it now:
/// true / false, or null when it could not be asked. Unlike
/// [healthDataConsented] no earlier answer stands in, this session's included.
Future<bool?> _healthDataConsentedNow(ApiClient? api) async {
  if (api?.userId == null) return false;
  try {
    final profile = await api!.fetchMyProfile().timeout(_liveConsentWait);
    return profile?.healthDataConsentAt != null;
  } catch (e) {
    debugPrint('live health consent read failed: $e');
    return null;
  }
}

/// Opens the screen where health-data consent is given (Body metrics).
Future<void> openHealthConsent(
  BuildContext context, {
  required ApiClient? api,
  required SettingsSyncService? settingsSync,
  required Preferences? preferences,
}) async {
  final prefs = preferences ?? activePreferences;
  if (prefs == null) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      settings: ScreenName.bodyMetrics.settings,
      builder: (_) => SettingsBodyMetricsScreen(
        api: api,
        settingsSync: settingsSync,
        preferences: prefs,
      ),
    ),
  );
}

// The consent read is a network round trip before the dialog, so a second
// tap in it would stack a second dialog; one ask is open at a time.
final _consentFlight = SingleFlight();

/// True when food may be logged now. Without consent on record, or an earlier
/// yes to go on when the server cannot be asked, it explains why, offers the
/// consent screen, and checks again on the way back; nothing is stored unless
/// that check then passes. A call while another is still asking returns false.
Future<bool> ensureFoodLogConsent(
  BuildContext context, {
  required ApiClient? api,
  required SettingsSyncService? settingsSync,
  required Preferences? preferences,
}) async {
  var ok = false;
  await _consentFlight.openOnce(() async {
    ok = await _askFoodLogConsent(context,
        consented: () => _foodLogConsented(api, preferences),
        api: api,
        settingsSync: settingsSync,
        preferences: preferences);
  });
  return ok;
}

/// [ensureFoodLogConsent] for a meal photo, which leaves the phone at once
/// rather than waiting behind the database's own check: only a yes the server
/// gives now will do (decisions § 3166). When it cannot be asked, says a photo
/// cannot be logged and returns false.
Future<bool> ensureMealPhotoConsent(
  BuildContext context, {
  required ApiClient? api,
  required SettingsSyncService? settingsSync,
  required Preferences? preferences,
}) async {
  var ok = false;
  await _consentFlight.openOnce(() async {
    ok = await _askFoodLogConsent(context,
        consented: () async {
          final answer = await _healthDataConsentedNow(api);
          if (answer == null && context.mounted) {
            showTopBanner(context,
                AppLocalizations.of(context).platePhotoErrorUnavailable);
          }
          return answer;
        },
        api: api,
        settingsSync: settingsSync,
        preferences: preferences);
  });
  return ok;
}

/// A null from [consented] is an answer that could not be had: it stops here,
/// without asking for a consent the runner may have given.
Future<bool> _askFoodLogConsent(
  BuildContext context, {
  required Future<bool?> Function() consented,
  required ApiClient? api,
  required SettingsSyncService? settingsSync,
  required Preferences? preferences,
}) async {
  final answer = await consented();
  if (answer != false) return answer ?? false;
  if (!context.mounted) return false;
  final l10n = AppLocalizations.of(context);
  final give = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          // Long at 2x text on a narrow phone: the content scrolls rather
          // than pushing the actions under the nav bar.
          scrollable: true,
          title: Text(l10n.healthConsentFoodTitle),
          content: Text(l10n.healthConsentFoodBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.commonCancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.healthConsentGiveAction),
            ),
          ],
        ),
      ) ??
      false;
  if (!give || !context.mounted) return false;
  await openHealthConsent(context,
      api: api, settingsSync: settingsSync, preferences: preferences);
  return await consented() == true;
}

/// The note under a finished run or an import whose heart rate was not kept,
/// with the way to consent.
class HeartRateNotKeptNote extends StatelessWidget {
  const HeartRateNotKeptNote({
    super.key,
    required this.message,
    required this.onGiveConsent,
  });

  final String message;
  final VoidCallback onGiveConsent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return ListCard(
      key: const Key('heart-rate-not-kept'),
      margin: EdgeInsets.zero,
      actions: [
        TextButton(
          onPressed: onGiveConsent,
          child: Text(l10n.healthConsentGiveAction),
        ),
      ],
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Icon(Icons.favorite_border,
                color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(message, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
