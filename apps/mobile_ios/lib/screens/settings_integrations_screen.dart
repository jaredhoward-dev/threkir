import 'dart:async';
import 'dart:io' show Platform;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppBarAction,
        AppMenuButton,
        AppSemanticColors,
        ListRow,
        PageHeader,
        PushedPage,
        SettingsList,
        SettingsSection,
        SheetScaffold;
import 'package:url_launcher/url_launcher.dart';

import '../connected_apps.dart';
import '../widgets/connected_apps_section.dart';
import '../fitness_surface_requests.dart';
import '../auth_error.dart';
import '../integration_visibility.dart';
import '../ble_heart_rate.dart';
import '../ble_readiness_labels.dart';
import '../ble_treadmill.dart';
import '../health_connect_exporter.dart';
import '../l10n/date_format.dart' show formatIsoInstantDay;
import '../l10n/gen/app_localizations.dart';
import '../preferences.dart';
import '../race_provider_labels.dart';
import '../race_service.dart';
import '../settings_sync.dart';
import '../share_sheet.dart';
import '../strava.dart';
import '../strava_wait_message.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/help_button.dart';
import '../widgets/info_tip.dart';
import '../widgets/top_banner.dart';
import 'parkrun_barcode_screen.dart';
import 'plan_calendar_feed_screen.dart';
import 'races_screen.dart';
import 'run_screen.dart' show runSessionBusy;
import 'watch_live_screen.dart';
import '../screen_names.dart';

/// The reason a refused Strava connect or sync gives, in the runner's
/// language. The function's code picks it (`stravaConnectError`) and is never
/// shown itself; web words the same reasons through `stravaConnectAppError`.
String stravaConnectErrorMessage(
    AppLocalizations l10n, StravaConnectError reason) {
  switch (reason) {
    case StravaConnectError.notConfigured:
      return l10n.integrationsStravaErrNotConfigured;
    case StravaConnectError.missingScope:
      return l10n.integrationsStravaErrMissingScope;
    case StravaConnectError.alreadyLinked:
      return l10n.integrationsStravaErrAlreadyLinked;
    case StravaConnectError.codeRejected:
      return l10n.integrationsStravaErrCodeRejected;
    case StravaConnectError.signedOut:
      return l10n.authErrorNotSignedIn;
    case StravaConnectError.reconnect:
      return l10n.integrationsStravaErrReconnect;
    case StravaConnectError.unavailable:
      return l10n.integrationsStravaErrUnavailable;
    case StravaConnectError.generic:
      return l10n.authErrorGeneric;
  }
}

class SettingsIntegrationsScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final BleHeartRate heartRate;
  final BleTreadmill treadmill;
  final Preferences preferences;

  /// Threaded through to [WatchLiveScreen] so the live relay can read the
  /// runner's privacy zones before a watch position leaves the device
  /// (decisions §33).
  final SettingsSyncService? settingsSync;

  /// Test-only DI seam for the race-provider probes; production callsites let
  /// the screen build its own.
  final RaceService? raceService;

  /// Test-only DI seam for the connected apps list; production reads Supabase
  /// Auth's grant list.
  final ConnectedAppsApi? connectedAppsApi;

  const SettingsIntegrationsScreen({
    super.key,
    required this.apiClient,
    required this.heartRate,
    required this.treadmill,
    required this.preferences,
    this.settingsSync,
    this.raceService,
    this.connectedAppsApi,
  });

  @override
  State<SettingsIntegrationsScreen> createState() =>
      _SettingsIntegrationsScreenState();
}

class _SettingsIntegrationsScreenState
    extends State<SettingsIntegrationsScreen> {
  List<IntegrationRow> _integrations = const [];
  bool _integrationsRead = false;
  // Nothing was ever read, so the Strava tile cannot say "Connect".
  bool _integrationsFailed = false;
  bool _stravaBusy = false;

  /// A truncated sync is a state of the connection, not a moment. The banner
  /// says it once and slides away; the lookback window is measured from now,
  /// so the record of "there is more to fetch" has to outlive it or the rest
  /// ages out unnoticed. Null once a walk has reached the end of the window.
  bool? _stravaResumable;

  /// Runs a throttled sync imported without their maps. Read from the runs
  /// themselves, so it is still said after the screen is reopened, until a
  /// sync fetches them.
  int _stravaTracksOwed = 0;

  /// Runs the last sync did not add because they are in Recently deleted.
  int _stravaTrashed = 0;

  /// When a link the runner did not end stopped, until they connect again or
  /// close the notice (decisions § 3397).
  StravaEnd? _stravaEnd;
  bool _stravaJustConnected = false;
  late final RaceService _raceService = widget.raceService ?? RaceService();
  late final ConnectedAppsApi? _connectedApps = widget.connectedAppsApi ??
      (ApiClient.isInitialized ? SupabaseConnectedAppsApi() : null);

  /// Resolved gate answers, keyed by provider. Starts EMPTY, which every gate
  /// reads as `pending` — so no tile is offered before its gate has answered,
  /// and a deployment that configured none of this offers none of it.
  final Map<String, bool?> _verdicts = {};

  /// The account-connection tiles, in render order.
  static const _connectSpecs = [
    IntegrationSpec(provider: 'strava', gate: IntegrationGate.env),
  ];

  @override
  void initState() {
    super.initState();
    _refreshIntegrations();
    _tellStoredStravaRevoke();
    // Synchronous, so the Strava tile never renders and then vanishes.
    _verdicts['strava'] = isStravaConfigured();
    for (final spec in raceImportProviders) {
      _probeRaceProvider(spec.provider);
    }
  }

  /// A probe is a network call (L4): each provider degrades to unavailable on
  /// its own so one unreachable leg neither disables its peers nor takes the
  /// screen down.
  Future<void> _probeRaceProvider(String provider) async {
    var ok = false;
    try {
      ok = await _raceService.isProviderConfigured(provider);
    } catch (e) {
      debugPrint('settings: $provider probe failed: $e');
    }
    if (mounted) setState(() => _verdicts[provider] = ok);
  }

  Future<void> _refreshIntegrations() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    try {
      final list = await api.fetchIntegrations();
      if (!mounted) return;
      setState(() {
        _integrations = list;
        _integrationsRead = true;
        _integrationsFailed = false;
        if (_strava() != null) _stravaEnd = null;
      });
    } catch (e) {
      debugPrint('settings: integrations refresh failed: $e');
      if (mounted && !_integrationsRead) {
        setState(() => _integrationsFailed = true);
      }
      return;
    }
    if (_strava() == null) {
      setState(() => _stravaTracksOwed = 0);
      await _readStravaEnd(api);
      return;
    }
    try {
      final owed = await api.countStravaTracksOwed();
      if (mounted) setState(() => _stravaTracksOwed = owed);
    } catch (e) {
      debugPrint('settings: owed Strava tracks not read: $e');
    }
  }

  Future<void> _readStravaEnd(ApiClient api) async {
    final userId = api.userId;
    try {
      final end = await api.fetchStravaEnd();
      if (!mounted || api.userId != userId || _strava() != null) return;
      setState(() => _stravaEnd = end);
    } catch (e) {
      debugPrint('settings: ended Strava link not read: $e');
    }
  }

  /// One that fails to save is shown again on the next visit.
  Future<void> _closeStravaEnd(String at) async {
    setState(() => _stravaEnd = null);
    try {
      await widget.apiClient?.dismissStravaEnd(at);
    } catch (e) {
      debugPrint('settings: ended Strava notice not closed: $e');
    }
  }

  IntegrationRow? _strava() {
    for (final i in _integrations) {
      if (i.provider == 'strava') return i;
    }
    return null;
  }

  static String _relTime(DateTime t, AppLocalizations l10n) {
    final diff = DateTime.now().toUtc().difference(t.toUtc());
    if (diff.inMinutes < 1) return l10n.integrationsJustNow;
    if (diff.inHours < 1) return l10n.integrationsMinutesAgo(diff.inMinutes);
    if (diff.inDays < 1) return l10n.integrationsHoursAgo(diff.inHours);
    if (diff.inDays < 7) return l10n.integrationsDaysAgo(diff.inDays);
    return l10n.integrationsWeeksAgo((diff.inDays / 7).floor());
  }

  /// [from] is the context to share or report from; pass one that outlives the
  /// screen when the call can come after the runner left it.
  Future<void> _openExternal(String url, {BuildContext? from}) async {
    final at = from ?? context;
    final uri = Uri.parse(url);
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && at.mounted) {
        await shareTextFrom(at, text: url);
      }
    } catch (_) {
      if (!at.mounted) return;
      try {
        await shareTextFrom(at, text: url);
      } catch (e) {
        debugPrint('[SettingsIntegrationsScreen] share fallback failed: $e');
        if (!at.mounted) return;
        final l10n = AppLocalizations.of(at);
        showTopBanner(
            at, l10n.integrationsCouldNotOpen(friendlyError(l10n, e)));
      }
    }
  }

  Future<void> _connectStrava() async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    if (api == null) return;

    if (!isStravaConfigured()) {
      await _openExternal(stravaWebConnectUrl());
      if (!mounted) return;
      showTopBanner(context, l10n.integrationsStravaBrowserHint);
      return;
    }

    setState(() => _stravaBusy = true);
    try {
      final state = mintStravaOAuthState();
      final authUrl =
          stravaAuthUrl(redirectUri: kStravaCallbackUri, state: state);
      final resultUrl = await FlutterWebAuth2.authenticate(
        url: authUrl,
        callbackUrlScheme: kStravaCallbackScheme,
      );
      final cb = parseStravaCallback(resultUrl);
      if (!cb.isSuccess) {
        // The callback URL's `error` names the reason; it is never shown.
        debugPrint('[SettingsIntegrationsScreen] Strava callback: ${cb.error}');
        if (!mounted) return;
        showTopBanner(
          context,
          cb.error == 'access_denied'
              ? l10n.integrationsStravaCancelled
              : l10n.integrationsStravaSignInFailed(
                  l10n.integrationsStravaErrCodeRejected),
        );
        return;
      }
      if (cb.state != state) {
        if (!mounted) return;
        showTopBanner(context, l10n.integrationsStravaCsrfMismatch);
        return;
      }
      final res = await api.completeStravaOAuth(
        code: cb.code!,
        scope: cb.scope ?? '',
        redirectUri: kStravaCallbackUri,
      );
      if (!mounted) return;
      final err = res.error;
      if (err != null) {
        debugPrint('[SettingsIntegrationsScreen] Strava connect error: $err');
        showTopBanner(
          context,
          l10n.integrationsStravaConnectFailed(
              stravaConnectErrorMessage(l10n, stravaConnectError(err))),
        );
        return;
      }
      setState(() {
        _stravaJustConnected = true;
        _integrationsRead = false;
        _stravaTrashed = res.trashed;
      });
      // Connecting triggers a 90-day backfill, and Strava can throttle it
      // (or the walk can stop early for three other reasons). Saying only
      // "Strava connected" is what stops the runner coming back for the
      // rest — which stays fetchable only until it ages out of the window.
      showTopBanner(
        context,
        res.complete
            ? l10n.integrationsStravaConnected
            : res.rateLimited
                ? l10n.integrationsStravaConnectedPartialRateLimited(
                    res.imported,
                    res.skipped,
                    stravaWaitText(l10n, res.retryAfterS),
                  )
                : l10n.integrationsStravaConnectedPartial(
                    res.imported,
                    res.skipped,
                  ),
      );
      await _refreshIntegrations();
    } catch (e) {
      debugPrint('[SettingsIntegrationsScreen] Strava sign-in failed: $e');
      if (!mounted) return;
      // Closing the browser sheet comes back as an exception, not a callback.
      if (e is PlatformException && e.code == 'CANCELED') {
        showTopBanner(context, l10n.integrationsStravaCancelled);
        return;
      }
      showTopBanner(
        context,
        e is StravaConnectFailure
            ? l10n.integrationsStravaConnectFailed(
                stravaConnectErrorMessage(l10n, e.reason))
            : l10n.integrationsStravaSignInFailed(friendlyError(l10n, e)),
      );
    } finally {
      if (mounted) setState(() => _stravaBusy = false);
    }
  }

  /// The window a manual sync asks for defaults to 90 days. Strava's per-user
  /// budget is 100 requests / 15 minutes and the walk spends one per 50
  /// activities, so raising it for every routine sync would be several times
  /// heavier for history the runner already has. Widening is the recovery path
  /// for a truncation left long enough that the missed activities have aged
  /// out of the default window.
  Future<void> _syncStrava({int lookbackDays = kStravaLookbackDefaultDays}) async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    if (api == null) return;
    setState(() {
      _stravaBusy = true;
      _stravaJustConnected = false;
    });
    try {
      final res = await api.syncStrava(lookbackDays: lookbackDays);
      if (!mounted) return;
      setState(() {
        _stravaResumable = res.complete ? null : res.resumable;
        _stravaTracksOwed = res.tracksOwed;
        _stravaTrashed = res.trashed;
      });
      showTopBanner(
        context,
        !res.complete
            ? res.rateLimited
                ? l10n.integrationsSyncPartialRateLimited(
                    res.imported,
                    res.skipped,
                    stravaWaitText(l10n, res.retryAfterS),
                  )
                : l10n.integrationsSyncPartial(res.imported, res.skipped)
            : res.failed > 0
                ? l10n.integrationsSyncResultWithFailed(
                    res.imported,
                    res.skipped,
                    res.failed,
                  )
                : l10n.integrationsSyncResult(res.imported, res.skipped),
      );
      await _refreshIntegrations();
    } catch (e) {
      debugPrint('[SettingsIntegrationsScreen] Strava sync failed: $e');
      if (!mounted) return;
      showTopBanner(
        context,
        l10n.integrationsSyncFailed(e is StravaConnectFailure
            ? stravaConnectErrorMessage(l10n, e.reason)
            : friendlyError(l10n, e)),
      );
    } finally {
      if (mounted) setState(() => _stravaBusy = false);
    }
  }

  Future<void> _disconnectStrava() async {
    final l10n = AppLocalizations.of(context);
    final api = widget.apiClient;
    if (api == null) return;
    final ok = await confirmDestructive(
      context,
      title: l10n.integrationsStravaDisconnectTitle,
      body: l10n.integrationsStravaDisconnectBody,
      confirmLabel: l10n.integrationsDisconnect,
    );
    if (!ok) return;
    if (!mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final userId = api.userId;
    setState(() => _stravaBusy = true);
    try {
      final outcome = await api.disconnectIntegration('strava');
      if (outcome == DisconnectOutcome.grantMayRemain) {
        unawaited(_tellStravaGrantMayRemain(navigator, api, userId, l10n));
      }
      if (!mounted) return;
      // Dropped here, not left to the re-read: that one swallows its failure,
      // and the tile would go on saying connected.
      setState(() => _integrations = [
            for (final i in _integrations)
              if (i.provider != 'strava') i,
          ]);
      if (outcome == DisconnectOutcome.done) {
        showTopBanner(context, l10n.integrationsStravaDisconnected);
      }
      await _refreshIntegrations();
    } catch (e) {
      debugPrint('[SettingsIntegrationsScreen] Strava disconnect failed: $e');
      final message = l10n.integrationsDisconnectFailed(switch (e) {
        StravaDisconnectUnfinished() =>
          l10n.integrationsStravaErrDisconnectUnfinished,
        StravaConnectFailure(:final reason) =>
          stravaConnectErrorMessage(l10n, reason),
        _ => friendlyError(l10n, e),
      });
      if (mounted) {
        showTopBanner(context, message);
      } else {
        unawaited(_tellStravaStillConnected(navigator, api, userId, message));
      }
    } finally {
      if (mounted) setState(() => _stravaBusy = false);
    }
  }

  /// The notices waiting or open, so reopening this screen while one waits out
  /// a run does not stack a second.
  static final Set<(ApiClient, String?)> _grantNotices = {};

  /// Waits out a run before saying it, so the dialog never covers a recording
  /// the runner started while Strava was still answering (decisions § 3371).
  /// Closing it clears the stored notice; one the app was killed over stays
  /// stored for [_tellStoredStravaRevoke].
  Future<void> _tellStravaGrantMayRemain(NavigatorState navigator,
      ApiClient api, String? userId, AppLocalizations l10n) async {
    if (!_grantNotices.add((api, userId))) return;
    try {
      await _runSessionOver();
      if (!navigator.mounted || api.userId != userId) return;
      final open = await _showStravaGrantMayRemain(navigator.context, l10n);
      if (api.userId == userId) unawaited(_clearStoredStravaRevoke(api));
      if (open && navigator.mounted) {
        await _openExternal(kStravaAppsUrl, from: navigator.context);
      }
    } finally {
      _grantNotices.remove((api, userId));
    }
  }

  Future<void> _clearStoredStravaRevoke(ApiClient api) async {
    try {
      await api.clearStravaRevokeUnconfirmed();
    } catch (e) {
      debugPrint('settings: unconfirmed Strava revoke not cleared: $e');
    }
  }

  /// A Disconnect the app was closed on before Strava answered is told here,
  /// on the next visit from any device (decisions § 3380).
  Future<void> _tellStoredStravaRevoke() async {
    final api = widget.apiClient;
    final userId = api?.userId;
    if (api == null || userId == null) return;
    try {
      if (!await api.fetchStravaRevokeUnconfirmed()) return;
    } catch (e) {
      debugPrint('settings: unconfirmed Strava revoke not read: $e');
      return;
    }
    if (!mounted) return;
    await _tellStravaGrantMayRemain(Navigator.of(context, rootNavigator: true),
        api, userId, AppLocalizations.of(context));
  }

  /// The link is still in place and the tile that says so is off screen, so
  /// the failure is said wherever the runner is, after any run.
  Future<void> _tellStravaStillConnected(NavigatorState navigator,
      ApiClient api, String? userId, String message) async {
    await _runSessionOver();
    if (!navigator.mounted || api.userId != userId) return;
    showTopBanner(navigator.context, message);
  }

  /// Completes once no part of a run is on screen or owed. The completer puts
  /// whatever follows outside the recorder's own notification, which can fire
  /// inside its `setState`.
  Future<void> _runSessionOver() async {
    while (runSessionBusy.value) {
      final over = Completer<void>();
      void onChange() {
        if (!runSessionBusy.value && !over.isCompleted) over.complete();
      }

      runSessionBusy.addListener(onChange);
      await over.future;
      runSessionBusy.removeListener(onChange);
    }
  }

  /// A dialog, not a banner or a line on the tile: there is something left for
  /// the runner to do, and the tile itself leaves on a build with no Strava
  /// keys. [root] is the root navigator's context, so it is still said when the
  /// runner left this screen before Strava answered (decisions § 3356).
  /// Resolves whether the runner chose to open Strava.
  Future<bool> _showStravaGrantMayRemain(
      BuildContext root, AppLocalizations l10n) async {
    final open = await showDialog<bool>(
      context: root,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l10n.integrationsStravaGrantTitle),
        content: Text(l10n.integrationsStravaGrantBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.importResultClose),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.integrationsStravaGrantOpen),
          ),
        ],
      ),
    );
    return open == true;
  }

  Widget _integrationSubtitle(String status, String action) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(status),
        Text(
          action,
          style: theme.textTheme.labelMedium
              ?.copyWith(color: AppSemanticColors.ofTheme(theme).primaryText),
        ),
      ],
    );
  }

  void _openRaces() {
    String? key;
    try {
      final raw = (dotenv.env['MAPTILER_KEY'] ?? '').trim();
      if (raw.isNotEmpty) key = raw;
    } catch (e) {
      debugPrint('settings: MAPTILER_KEY unreadable: $e');
    }
    openFitnessSurface(
      context,
      FitnessTab.races,
      fallbackName: ScreenName.races,
      fallback: () => RacesScreen(
        service: _raceService,
        mapTilerKey: key,
        api: widget.apiClient,
      ),
    );
  }

  void _openParkrunBarcode() {
    final api = widget.apiClient;
    if (api == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.parkrunBarcode.settings,
      builder: (_) => ParkrunBarcodeScreen(api: api),
    ));
  }

  String _lookbackLabel(AppLocalizations l10n, int days) => switch (days) {
        180 => l10n.integrationsStravaLookback180,
        365 => l10n.integrationsStravaLookback365,
        _ => l10n.integrationsStravaLookback90,
      };

  /// Ask for a window wider than the default. Neither client could raise the
  /// lookback above 90 days, so a truncation left long enough for the missed
  /// activities to age out of that window had no in-app recovery at all — the
  /// only remaining path was the Strava bulk export.
  Future<void> _pickStravaLookback() async {
    final l10n = AppLocalizations.of(context);
    var choice = kStravaLookbackDefaultDays;
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          scrollable: true,
          title: Text(l10n.integrationsStravaLookbackTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final days in kStravaLookbackOptions)
                RadioListTile<int>(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_lookbackLabel(l10n, days)),
                  value: days,
                  groupValue: choice,
                  onChanged: (v) => setLocal(() => choice = v ?? choice),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.commonCancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(choice),
              child: Text(l10n.integrationsSyncNow),
            ),
          ],
        ),
      ),
    );
    if (picked != null) await _syncStrava(lookbackDays: picked);
  }

  Widget _buildStravaTile() {
    final l10n = AppLocalizations.of(context);
    final s = _strava();
    final connected = s != null;
    final unread = !connected && _integrationsFailed;
    final last = s?.lastSyncAt;
    final subtitle = !connected
        ? l10n.integrationsStravaConnectSubtitle
        : last == null
            ? l10n.integrationsStravaWaitingFirstSync
            : l10n.integrationsStravaLastSync(_relTime(last, l10n));
    final resumable = _stravaResumable;
    final end = connected ? null : _stravaEnd;
    return ListTile(
      leading: const Icon(Icons.sync, color: Color(0xFFFC4C02)),
      title: infoTipTitle(
        l10n.integrationsStravaName,
        InfoTipButton(
          label: l10n.integrationsInfoAbout(l10n.integrationsStravaName),
          title: l10n.integrationsStravaName,
          body: l10n.integrationsStravaInfo,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unread)
            Text(
              l10n.asyncSwitchLoadFailed,
              key: const ValueKey('strava-unread'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          else if (end == null)
            Text(subtitle)
          else ...[
            Text(
              (end.heldElsewhere
                  ? l10n.integrationsStravaEndedElsewhere
                  : l10n.integrationsStravaEnded)(formatIsoInstantDay(
                  end.at, Localizations.localeOf(context).toLanguageTag())),
              key: const ValueKey('strava-ended'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _stravaBusy ? null : _connectStrava,
                  child: Text(l10n.integrationsStravaConnect),
                ),
                TextButton(
                  onPressed: () => _closeStravaEnd(end.at),
                  child: Text(l10n.commonDismiss),
                ),
              ],
            ),
          ],
          if (connected && _stravaJustConnected)
            Text(
              l10n.integrationsStravaFirstImportReach,
              key: const ValueKey('strava-first-import-reach'),
            ),
          if (connected && resumable != null)
            Text(
              resumable
                  ? l10n.integrationsSyncPartialNoteResumable
                  : l10n.integrationsSyncPartialNote,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (connected && _stravaTracksOwed > 0)
            Text(
              l10n.integrationsStravaTracksOwed(_stravaTracksOwed),
              key: const ValueKey('strava-tracks-owed'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (connected && _stravaTrashed > 0)
            Text(
              l10n.recentlyDeletedRunsNotAdded(_stravaTrashed),
              key: const ValueKey('strava-runs-in-trash'),
            ),
        ],
      ),
      trailing: _stravaBusy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : connected
              ? AppMenuButton(
                  key: const ValueKey('strava-menu'),
                  actions: [
                    AppBarAction(
                      icon: const Icon(Icons.sync),
                      label: l10n.integrationsSyncNow,
                      description: l10n.integrationsSyncNowDescription,
                      onPressed: _syncStrava,
                    ),
                    AppBarAction(
                      icon: const Icon(Icons.history),
                      label: l10n.integrationsStravaSyncHistory,
                      description:
                          l10n.integrationsStravaSyncHistoryDescription,
                      onPressed: _pickStravaLookback,
                    ),
                    AppBarAction(
                      icon: const Icon(Icons.link_off),
                      label: l10n.integrationsDisconnect,
                      description: l10n.integrationsDisconnectDescription,
                      destructive: true,
                      onPressed: _disconnectStrava,
                    ),
                  ],
                )
              : unread
                  ? Icon(Icons.refresh, semanticLabel: l10n.errorStateRetry)
                  : const Icon(Icons.chevron_right),
      onTap: _stravaBusy
          ? null
          : connected
              ? _syncStrava
              : unread
                  ? _refreshIntegrations
                  : _connectStrava,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final signedIn = widget.apiClient?.userId != null;
    return PushedPage(
      title: l10n.integrationsTitle,
      pinned: const [HelpButton(routes: ['/settings/integrations'])],
      body: SafeArea(
        child: SettingsList(
          header: [PageHeader(title: l10n.integrationsTitle)],
          sections: [
            SettingsSection(label: l10n.integrationsSectionServices, rows: [
            if (signedIn) ...[
              // Only what this deployment can honour. A tile whose gate has not
              // answered, or has answered no, is not drawn — except while a
              // connected row for it exists, which keeps a disconnect reachable
              // after the configuration behind it goes away.
              for (final gated in visibleIntegrations(
                _connectSpecs,
                _verdicts,
                [for (final i in _integrations) i.provider],
              ))
                if (gated.spec.provider == 'strava') _buildStravaTile(),
              ListRow.nav(
                key: const ValueKey('integrations-parkrun-barcode'),
                icon: Icons.badge_outlined,
                title: l10n.parkrunBarcodeTitle,
                subtitle: l10n.parkrunBarcodeTileSubtitle,
                onTap: _openParkrunBarcode,
              ),
              if (widget.apiClient case final api?)
                ListRow.nav(
                  key: const ValueKey('integrations-plan-calendar-feed'),
                  icon: Icons.calendar_month,
                  title: l10n.planCalendarFeedTitle,
                  subtitle: l10n.planCalendarFeedTileSubtitle,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      settings: ScreenName.planCalendarFeed.settings,
                      builder: (_) => PlanCalendarFeedScreen(
                        loadStatus: api.planCalendarFeedStatus,
                        rotate: api.rotatePlanCalendarFeed,
                        revoke: api.revokePlanCalendarFeed,
                        supabaseUrl: dotenv.isInitialized
                            ? dotenv.env['SUPABASE_URL']
                            : null,
                      ),
                    ),
                  ),
                ),
              // Each race tile used to stay tappable whatever its probe said,
              // on the reasoning that it is a secondary deep link into the race
              // calendar and the calendar's search never needed a provider key
              // (decisions § 488). What it advertises, though, is THAT
              // provider's import, and the calendar has its own entry point on
              // the fitness hub — so a tile for a leg this deployment cannot run
              // is an offer with nothing behind it. The explainer a runner
              // actually needs stays on the race whose result they are trying to
              // import (§ 488 amendment).
              for (final spec in raceImportProviders)
                if (_verdicts[spec.provider] ?? false)
                  if (raceProviderLabels(l10n)[spec.provider] case final p?)
                    ListTile(
                      isThreeLine: true,
                      leading: Icon(p.icon),
                      title: infoTipTitle(
                        p.name,
                        InfoTipButton(
                          label: l10n.integrationsInfoAbout(p.name),
                          title: p.name,
                          body: p.info,
                        ),
                      ),
                      subtitle: _integrationSubtitle(p.connect, p.open),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openRaces,
                    ),
            ] else
              ListTile(
                leading: const Icon(Icons.lock_outline),
                title: Text(l10n.integrationsSignInTitle),
                subtitle: Text(l10n.integrationsSignInSubtitle),
              ),
            ]),
            if (_connectedApps case final apps? when signedIn)
              SettingsSection(label: l10n.connectedAppsHeading, rows: [
                ConnectedAppsSection(api: apps),
              ]),
            SettingsSection(label: l10n.integrationsSectionSensors, rows: [
              HeartRateMonitorTile(heartRate: widget.heartRate),
              TreadmillTile(treadmill: widget.treadmill),
              ListRow.nav(
                icon: Icons.watch_outlined,
                title: l10n.watchLiveTitle,
                subtitle: l10n.watchLiveTileSubtitle,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: ScreenName.watchLive.settings,
                    builder: (_) => WatchLiveScreen(
                      apiClient: widget.apiClient,
                      settingsSync: widget.settingsSync,
                    ),
                  ),
                ),
              ),
              if (Platform.isAndroid)
                ListRow.toggle(
                  icon: Icons.health_and_safety,
                  title: l10n.integrationsHealthConnectTitle,
                  subtitle: l10n.integrationsHealthConnectSubtitle,
                  value: widget.preferences.writeToHealthConnect,
                  onChanged: _toggleHealthConnectWrite,
                ),
            ]),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleHealthConnectWrite(bool enable) async {
    if (!enable) {
      await widget.preferences.setWriteToHealthConnect(false);
      if (mounted) setState(() {});
      return;
    }
    // Turning on requires the Health Connect WRITE grant; only flip the
    // pref if the user actually grants it, so a denied prompt doesn't
    // leave the toggle on with nothing being written.
    bool granted = false;
    try {
      granted = await HealthConnectExporter.requestWritePermission();
    } catch (e) {
      debugPrint('Health Connect write-permission request failed: $e');
    }
    await widget.preferences.setWriteToHealthConnect(granted);
    if (!mounted) return;
    setState(() {});
    if (!granted) {
      showTopBanner(context, AppLocalizations.of(context).integrationsHealthConnectDenied);
    }
  }
}

class HeartRateMonitorTile extends StatefulWidget {
  final BleHeartRate heartRate;
  const HeartRateMonitorTile({super.key, required this.heartRate});

  @override
  State<HeartRateMonitorTile> createState() => _HeartRateMonitorTileState();
}

class _HeartRateMonitorTileState extends State<HeartRateMonitorTile> {
  String? _pairedName;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final name = await widget.heartRate.pairedName();
    if (!mounted) return;
    setState(() {
      _pairedName = name;
      _loading = false;
    });
  }

  Future<void> _pair() async {
    final device = await showModalBottomSheet<BleDeviceCandidate>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _HeartRateScanSheet(heartRate: widget.heartRate),
    );
    if (device != null) {
      try {
        await widget.heartRate.pair(device);
      } catch (e) {
        debugPrint('[SettingsIntegrationsScreen] HR pair failed: $e');
        if (mounted) {
          final l10n = AppLocalizations.of(context);
          showTopBanner(
              context, l10n.integrationsHrPairFailed(friendlyError(l10n, e)));
        }
      }
      await _refresh();
    }
  }

  Future<void> _forget() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.integrationsHrTitle,
      body: l10n.integrationsHrForgetConfirm,
      confirmLabel: l10n.integrationsHrForget,
    );
    if (!ok) return;
    await widget.heartRate.forget();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final paired = _pairedName;
    return ListRow.action(
      icon: Icons.favorite_border,
      title: l10n.integrationsHrTitle,
      subtitle: _loading
            ? l10n.integrationsHrChecking
            : paired != null
                ? l10n.integrationsHrPaired(paired)
                : l10n.integrationsHrNotPaired,
      trailing: paired == null
          ? null
          : IconButton(
              icon: const Icon(Icons.close),
              tooltip: l10n.integrationsHrForget,
              onPressed: _forget,
            ),
      onTap: _pair,
    );
  }
}

class _HeartRateScanSheet extends StatefulWidget {
  final BleHeartRate heartRate;
  const _HeartRateScanSheet({required this.heartRate});

  @override
  State<_HeartRateScanSheet> createState() => _HeartRateScanSheetState();
}

class _HeartRateScanSheetState extends State<_HeartRateScanSheet> {
  List<BleDeviceCandidate> _results = const [];
  bool _scanning = true;
  StreamSubscription<List<BleDeviceCandidate>>? _sub;

  /// Why the adapter refused the scan, or null when it served one. Without
  /// it the sheet's only outcome is an empty list, which reads as "no strap
  /// nearby" whether the strap is asleep, the radio is off, or the Bluetooth
  /// grant was denied — and on iOS the last of those is the one state the
  /// sheet can never scan its way out of.
  BleReadiness? _unavailable;

  @override
  void initState() {
    super.initState();
    _startScan();
  }

  /// Start (or restart) the scan. Re-entrant: the previous subscription is
  /// cancelled first, which is what stops the old scan in the transport.
  void _startScan() {
    _sub?.cancel();
    setState(() {
      _results = const [];
      _scanning = true;
      _unavailable = null;
    });
    _sub = widget.heartRate.scan().listen(
      (list) {
        if (mounted) setState(() => _results = list);
      },
      onDone: () {
        if (mounted) setState(() => _scanning = false);
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() {
          _scanning = false;
          _unavailable =
              e is BleUnavailable ? e.reason : BleReadiness.initialising;
        });
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// Deep-link to the app's own OS settings page, the only place a denied
  /// Bluetooth grant can be restored on iOS. Never throws — a sheet that
  /// crashes on the remedy is worse than one that merely sits there.
  Future<void> _openAppSettings() async {
    try {
      await openAppSettings();
    } catch (e) {
      debugPrint('openAppSettings (BLE grant) failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SheetScaffold(
      padding: const EdgeInsets.all(16),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.integrationsHrScanTitle,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (_scanning)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            l10n.integrationsHrScanHint,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 12),
          if (_unavailable != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                bleReadinessMessage(l10n, _unavailable!) ??
                    l10n.bleUnavailableUnknown,
              ),
            ),
            // A named reason the runner cannot act on is only half the
            // fix, so each one carries the control that matches it: the
            // Settings app for a denied grant, another scan for a reason
            // that could clear on its own, and nothing at all for a phone
            // with no BLE radio.
            if (bleReadinessNeedsAppSettings(_unavailable!))
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  onPressed: _openAppSettings,
                  child: Text(l10n.bleOpenSettings),
                ),
              )
            else if (bleReadinessIsRetryable(_unavailable!))
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  onPressed: _startScan,
                  child: Text(l10n.bleScanRetry),
                ),
              ),
          ] else if (_results.isEmpty && !_scanning)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(l10n.integrationsHrScanEmpty),
            ),
          ..._results.map((r) {
            return ListTile(
              leading: const Icon(Icons.bluetooth),
              title: Text(r.name),
              subtitle: Text(l10n.integrationsHrRssi(r.rssi)),
              onTap: () => Navigator.of(context).pop(r),
            );
          }),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.integrationsCancel),
            ),
          ),
        ],
      ),
    );
  }
}

/// Settings tile to pair / forget a BLE FTMS treadmill. Mirrors
/// [HeartRateMonitorTile]; takes the app-owned [BleTreadmill] singleton so the
/// belt paired here is the same instance the run screen reads for treadmill
/// mode. While connected it shows the live belt speed so the user can confirm
/// the pairing works.
class TreadmillTile extends StatefulWidget {
  final BleTreadmill treadmill;
  const TreadmillTile({super.key, required this.treadmill});

  @override
  State<TreadmillTile> createState() => _TreadmillTileState();
}

class _TreadmillTileState extends State<TreadmillTile> {
  String? _pairedName;
  bool _loading = true;
  double? _liveSpeedKmh;
  StreamSubscription<TreadmillSample>? _sampleSub;

  @override
  void initState() {
    super.initState();
    _refresh();
    _sampleSub = widget.treadmill.stream.listen(
      (s) {
        if (mounted) setState(() => _liveSpeedKmh = s.instantaneousSpeedKmh);
      },
      onError: (Object e) => debugPrint('treadmill sample stream error: $e'),
    );
  }

  @override
  void dispose() {
    _sampleSub?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final name = await widget.treadmill.pairedName();
    if (!mounted) return;
    setState(() {
      _pairedName = name;
      _loading = false;
    });
  }

  Future<void> _pair() async {
    final device = await showModalBottomSheet<BleTreadmillCandidate>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _TreadmillScanSheet(treadmill: widget.treadmill),
    );
    if (device != null) {
      try {
        await widget.treadmill.pair(device);
      } catch (e) {
        debugPrint('[SettingsIntegrationsScreen] treadmill pair failed: $e');
        if (mounted) {
          final l10n = AppLocalizations.of(context);
          showTopBanner(context,
              l10n.integrationsTreadmillPairFailed(friendlyError(l10n, e)));
        }
      }
      await _refresh();
    }
  }

  Future<void> _forget() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.integrationsTreadmillTitle,
      body: l10n.integrationsTreadmillForgetConfirm,
      confirmLabel: l10n.integrationsTreadmillForget,
    );
    if (!ok) return;
    await widget.treadmill.forget();
    if (mounted) setState(() => _liveSpeedKmh = null);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final paired = _pairedName;
    final live = _liveSpeedKmh;
    return ListRow.action(
      icon: Icons.directions_run,
      title: l10n.integrationsTreadmillTitle,
      subtitle: _loading
            ? l10n.integrationsTreadmillChecking
            : live != null
                ? UnitFormat.speedFromKmh(live, activeDistanceUnit)
                : paired != null
                    ? l10n.integrationsTreadmillPaired(paired)
                    : l10n.integrationsTreadmillNotPaired,
      trailing: paired == null
          ? null
          : IconButton(
              icon: const Icon(Icons.close),
              tooltip: l10n.integrationsTreadmillForget,
              onPressed: _forget,
            ),
      onTap: _pair,
    );
  }
}

class _TreadmillScanSheet extends StatefulWidget {
  final BleTreadmill treadmill;
  const _TreadmillScanSheet({required this.treadmill});

  @override
  State<_TreadmillScanSheet> createState() => _TreadmillScanSheetState();
}

class _TreadmillScanSheetState extends State<_TreadmillScanSheet> {
  List<BleTreadmillCandidate> _results = const [];
  bool _scanning = true;
  StreamSubscription<List<BleTreadmillCandidate>>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.treadmill.scan().listen(
      (list) {
        if (mounted) setState(() => _results = list);
      },
      onDone: () {
        if (mounted) setState(() => _scanning = false);
      },
      onError: (Object e) {
        debugPrint('treadmill scan error: $e');
        if (mounted) setState(() => _scanning = false);
      },
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SheetScaffold(
      padding: const EdgeInsets.all(16),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.integrationsTreadmillScanTitle,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (_scanning)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            l10n.integrationsTreadmillScanHint,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 12),
          if (_results.isEmpty && !_scanning)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(l10n.integrationsTreadmillScanEmpty),
            ),
          ..._results.map((r) {
            return ListTile(
              leading: const Icon(Icons.bluetooth),
              title: Text(r.name),
              subtitle: Text(l10n.integrationsHrRssi(r.rssi)),
              onTap: () => Navigator.of(context).pop(r),
            );
          }),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.integrationsCancel),
            ),
          ),
        ],
      ),
    );
  }
}
