import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppInsets, AppSearchField, AppSpace, ListRow, SettingsList, SettingsSection;

import '../ble_heart_rate.dart';
import '../ble_treadmill.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_gear_store.dart';
import '../local_food_store.dart';
import '../local_gym_store.dart';
import '../local_route_store.dart';
import '../local_run_store.dart';
import '../dev_auto_login.dart';
import '../fab_clearance.dart' show listEndClearance;
import '../preferences.dart';
import '../settings_sync.dart';
import '../sim_watch_link.dart';
import '../social_service.dart';
import '../widgets/top_banner.dart';
import 'devices_screen.dart';
import 'follow_requests_screen.dart';
import 'gear_screen.dart';
import 'help_screen.dart';
import 'line_calibration_screen.dart';
import 'settings_about_screen.dart';
import 'settings_account_screen.dart';
import 'settings_body_metrics_screen.dart';
import 'settings_integrations_screen.dart';
import 'settings_preferences_screen.dart';
import 'settings_pro_screen.dart';
import 'settings_safety_screen.dart';
import 'sign_in_screen.dart';
import 'sim_watch_screen.dart';
import 'your_shares_screen.dart';
import '../screen_names.dart';

/// The You tab's settings list: a search over every row, then web's groups
/// in web's order — Profile, Preferences, Apps & data, Account & legal
/// (`apps/web/src/routes/settings/+layout.svelte`), so one IA serves both
/// platforms (issue #1374).
///
/// The search matches a row's title on this list and on every Preferences
/// page (`PreferencesRow`). A result for a row here opens what that row
/// opens; a result for a Preferences row opens its page landed on the row:
/// scrolled into view, highlighted and announced (decisions § 2494,
/// amended). A result is keyed by its row's stable id, not its title. The host (`YouScreen`) supplies the scaffold, the page title and
/// the identity card through [header].
class SettingsScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final Preferences preferences;
  final LocalRunStore? runStore;
  final LocalRouteStore? routeStore;
  final LocalGymStore? gymStore;
  final LocalFoodStore? foodStore;
  final LocalGearStore? gearStore;
  final BleHeartRate heartRate;
  final BleTreadmill treadmill;
  final SettingsSyncService? settingsSync;

  /// Backend URL used to gate the developer section. Defaults to the
  /// runtime SUPABASE_URL; only a loopback backend shows the section,
  /// same isolation rail as the seed auto-login.
  final String? devBackendUrl;

  /// Drawn above the search, inside the same scroll — the You tab's title
  /// and identity card.
  final List<Widget> header;

  /// Rows the host leads the Profile group with (the parkrun barcode
  /// shortcut, when this device holds one).
  final List<Widget> profileRows;

  /// Fires when a sub-screen pushed from here is popped, so the host can
  /// re-read what that screen may have changed (the account screen edits the
  /// display name and avatar the You header draws).
  final VoidCallback? onSubScreenClosed;

  /// Reads the share_attribution gate and backs Your shares; the global
  /// client when null.
  final SocialService? social;

  const SettingsScreen({
    super.key,
    this.apiClient,
    required this.preferences,
    required this.heartRate,
    required this.treadmill,
    this.runStore,
    this.routeStore,
    this.gymStore,
    this.foodStore,
    this.gearStore,
    this.settingsSync,
    this.devBackendUrl,
    this.header = const [],
    this.profileRows = const [],
    this.onSubScreenClosed,
    this.social,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// Rows on a page You opens, so the search finds them too: "password" is on
/// Account, not here. Each must be a row its page draws in the state it is
/// listed for; `you_screen_test.dart` opens the pages and checks.
@visibleForTesting
List<String> accountSearchRows(AppLocalizations l10n,
        {required bool signedIn, required bool hasRunStore}) =>
    [
      if (signedIn) ...[
        l10n.settingsAccountSignOut,
        l10n.youEditProfile,
      ] else
        l10n.settingsAccountSignIn,
      if (hasRunStore) ...[
        l10n.settingsAccountImport,
        l10n.settingsAccountAccountExport,
        l10n.settingsAccountFullBackup,
        l10n.settingsAccountExportCsv,
        l10n.settingsAccountRestoreTile,
      ],
      if (signedIn) ...[
        l10n.settingsAccountChangeEmail,
        l10n.settingsAccountChangePassword,
        l10n.settingsAccountDeleteAccount,
      ],
    ];

/// As [accountSearchRows], for Integrations.
@visibleForTesting
List<String> integrationsSearchRows(AppLocalizations l10n,
        {required bool signedIn}) =>
    [
      if (signedIn) ...[
        l10n.parkrunBarcodeTitle,
        l10n.planCalendarFeedTitle,
      ],
      l10n.integrationsHrTitle,
      l10n.integrationsTreadmillTitle,
      l10n.watchLiveTitle,
    ];

/// One searchable destination: its stable id, what it is called, where it
/// lives (null for a row on this list), the line under it, which the search
/// matches too, and how to open it.
typedef _Entry = ({
  String id,
  String title,
  String? where,
  String? summary,
  VoidCallback? open,
});

class _SettingsScreenState extends State<SettingsScreen> {
  late final SocialService _social = widget.social ?? SocialService();
  final TextEditingController _search = TextEditingController();

  // What the rows' own pages hold, gathered as the rows are built.
  final List<_Entry> _inside = [];

  // Your shares is offered only while the share_attribution gate is open
  // (decisions § 2268).
  bool _sharesEnabled = false;

  @override
  void initState() {
    super.initState();
    _loadSharesGate();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadSharesGate() async {
    if (widget.apiClient?.userId == null || !_social.isReady) return;
    final on = await _social.shareAttributionEnabled();
    if (mounted && on) setState(() => _sharesEnabled = true);
  }

  Future<void> _open(
      ScreenName name, Widget Function(BuildContext) builder) async {
    await Navigator.push(
        context, MaterialPageRoute(settings: name.settings, builder: builder));
    widget.onSubScreenClosed?.call();
  }

  Future<void> _openAfterSignIn(
      ScreenName name, Widget Function(BuildContext) builder) async {
    final api = widget.apiClient;
    if (api == null) {
      showTopBanner(
          context, AppLocalizations.of(context).settingsBackendNotConfigured);
      return;
    }
    if (api.userId != null) {
      _open(name, builder);
      return;
    }
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: ScreenName.signIn.settings,
        builder: (_) => SignInScreen(apiClient: api),
      ),
    );
    if (ok == true && mounted) {
      setState(() {});
      _open(name, builder);
    }
  }

  void _openPreferences(PreferencesPage page, {PreferencesRow? focus}) =>
      _open(
          ScreenName.settingsPreferences,
          (_) => SettingsPreferencesScreen(
            page: page,
            focus: focus,
            apiClient: widget.apiClient,
            preferences: widget.preferences,
            settingsSync: widget.settingsSync,
            gymStore: widget.gymStore,
            foodStore: widget.foodStore,
            runStore: widget.runStore,
          ),
        );

  /// The landing's rows, grouped. Each row is also a search entry, so the
  /// list and the search cannot disagree about what is here.
  List<(String, List<(ListRow, _Entry)>)> _groups(AppLocalizations l10n) {
    final api = widget.apiClient;
    final signedIn = api?.userId != null;
    _inside.clear();
    (ListRow, _Entry) row({
      required String id,
      Key? key,
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback? onTap,
      List<String> inside = const [],
    }) {
      for (final (i, t) in inside.indexed) {
        _inside.add((id: '$id-$i', title: t, where: title, summary: null, open: onTap));
      }
      return (
          ListRow.nav(
            key: key,
            icon: icon,
            title: title,
            subtitle: subtitle,
            onTap: onTap,
          ),
          (id: id, title: title, where: null, summary: subtitle, open: onTap),
        );
    }
    final gearStore = widget.gearStore;
    return [
      (
        l10n.settingsSectionProfile,
        [
          row(
            id: 'you-account',
            icon: Icons.person_outline,
            title: l10n.settingsAccountTitle,
            subtitle: l10n.settingsTabAccountSubtitle,
            inside: accountSearchRows(l10n,
                signedIn: signedIn, hasRunStore: widget.runStore != null),
            onTap: () => _open(
                ScreenName.settingsAccount,
                (_) => SettingsAccountScreen(
                  apiClient: widget.apiClient,
                  preferences: widget.preferences,
                  settingsSync: widget.settingsSync,
                  runStore: widget.runStore,
                  routeStore: widget.routeStore,
                  gymStore: widget.gymStore,
                  foodStore: widget.foodStore,
                ),
              ),
          ),
          row(
            id: 'you-bodyMetrics',
            icon: Icons.monitor_weight_outlined,
            title: l10n.bodyMetricsTitle,
            subtitle: l10n.bodyMetricsTileSubtitle,
            onTap: () => _openAfterSignIn(
                ScreenName.bodyMetrics,
                (_) => SettingsBodyMetricsScreen(
                  api: widget.apiClient,
                  settingsSync: widget.settingsSync,
                  preferences: widget.preferences,
                  gymStore: widget.gymStore,
                ),
              ),
          ),
          row(
            id: 'you-safety',
            icon: Icons.health_and_safety,
            title: l10n.safetyTitle,
            subtitle: l10n.safetyTileSubtitle,
            onTap: () => _openAfterSignIn(
                ScreenName.settingsSafety,
                (_) => SettingsSafetyScreen(
                  api: widget.apiClient,
                  settingsSync: widget.settingsSync,
                ),
              ),
          ),
          // Follow requests were reachable only from a switch deep in the
          // privacy rows, and only once the profile was private (#1374).
          if (signedIn)
            row(
              id: 'you-followRequests',
              key: const ValueKey('you-follow-requests'),
              icon: Icons.person_add_alt,
              title: l10n.followRequestsTitle,
              subtitle: l10n.youFollowRequestsSubtitle,
              onTap: () => _open(
                  ScreenName.followRequests,
                  (_) => FollowRequestsScreen(api: api!),
                ),
            ),
        ],
      ),
      (
        l10n.prefsTitle,
        [
          for (final page in PreferencesPage.values)
            row(
              id: 'you-prefs-${page.name}',
              key: ValueKey('you-prefs-${page.name}'),
              icon: preferencesPageIcon(page),
              title: preferencesPageTitle(l10n, page),
              subtitle: preferencesPageSummary(l10n, page),
              onTap: () => _openPreferences(page),
            ),
        ],
      ),
      (
        l10n.settingsSectionAppsData,
        [
          row(
            id: 'you-integrations',
            icon: Icons.link,
            title: l10n.integrationsTitle,
            subtitle: l10n.settingsTabIntegrationsSubtitle,
            inside: integrationsSearchRows(l10n, signedIn: signedIn),
            onTap: () => _open(
                ScreenName.settingsIntegrations,
                (_) => SettingsIntegrationsScreen(
                  apiClient: widget.apiClient,
                  heartRate: widget.heartRate,
                  treadmill: widget.treadmill,
                  preferences: widget.preferences,
                  settingsSync: widget.settingsSync,
                ),
              ),
          ),
          row(
            id: 'you-devices',
            icon: Icons.devices,
            title: l10n.devicesTitle,
            subtitle: signedIn
                ? l10n.settingsTabDevicesSubtitle
                : l10n.settingsDevicesSignedOutSubtitle,
            onTap: () => _openAfterSignIn(
                ScreenName.devices,
                (_) => DevicesScreen(
                  api: widget.apiClient!,
                  currentDeviceId: widget.preferences.deviceId,
                ),
              ),
          ),
          // A null onTap renders the row disabled with its reason, never a
          // tappable row that silently does nothing (#666 I16).
          row(
            id: 'you-gear',
            icon: Icons.directions_run,
            title: l10n.gearTitle,
            subtitle: gearStore == null
                ? l10n.settingsGearUnavailable
                : l10n.settingsTabGearSubtitle,
            onTap: gearStore == null
                ? null
                : () => _open(
                    ScreenName.gear,
                    (_) => GearScreen(
                      api: widget.apiClient,
                      preferences: widget.preferences,
                      store: gearStore,
                      runStore: widget.runStore,
                    ),
                  ),
          ),
          if (_sharesEnabled)
            row(
              id: 'you-shares',
              icon: Icons.share_outlined,
              title: l10n.sharesTitle,
              subtitle: l10n.sharesTileSubtitle,
              onTap: () => _openAfterSignIn(
                  ScreenName.yourShares,
                  (_) => YourSharesScreen(social: _social),
                ),
            ),
        ],
      ),
      (
        l10n.settingsSectionAccountLegal,
        [
          row(
            id: 'you-pro',
            icon: Icons.favorite_outline,
            title: l10n.proTitle,
            subtitle: l10n.settingsTabProSubtitle,
            onTap: () => _open(
                ScreenName.settingsPro,
                (_) => SettingsProScreen(apiClient: widget.apiClient),
              ),
          ),
          row(
            id: 'you-about',
            icon: Icons.info_outline,
            title: l10n.aboutTitle,
            subtitle: l10n.settingsTabAboutSubtitle,
            onTap: () => _open(
                ScreenName.settingsAbout,
                (_) => const SettingsAboutScreen(),
              ),
          ),
          row(
            id: 'you-help',
            icon: Icons.help_outline,
            title: l10n.helpTitle,
            subtitle: l10n.helpSettingsSubtitle,
            onTap: () => _open(ScreenName.help, (_) => const HelpScreen()),
          ),
        ],
      ),
    ];
  }

  /// False for a Preferences row its page leaves out as things stand, so a
  /// result never opens a page without the row it named.
  bool _preferenceDrawn(PreferencesRow r) => switch (r) {
        PreferencesRow.cueSplits ||
        PreferencesRow.cueStartFinish ||
        PreferencesRow.cueOffRoute ||
        PreferencesRow.cuePaceAlerts ||
        PreferencesRow.cueWorkoutSteps ||
        PreferencesRow.cueCutoffCatchUp ||
        PreferencesRow.cueMarkerTargets ||
        PreferencesRow.cuePhaseTransitions ||
        PreferencesRow.cueGuidedRun ||
        PreferencesRow.cueParkCourse ||
        PreferencesRow.splitPaceMode =>
          widget.preferences.audioCues,
        PreferencesRow.showGym ||
        PreferencesRow.showNutrition =>
          widget.gymStore != null && widget.foodStore != null,
        PreferencesRow.privateProfile ||
        PreferencesRow.readReceipts ||
        PreferencesRow.messageRequests =>
          widget.apiClient != null,
        // On You itself, and on the page only while the profile is private.
        PreferencesRow.followRequests => false,
        _ => true,
      };

  /// Rows that match [query]: the landing's own rows, then every row of
  /// every Preferences page, each opening its page landed on the row. Account
  /// and Integrations rows open their page.
  List<Widget> _results(
    AppLocalizations l10n,
    String query,
    List<(String, List<(ListRow, _Entry)>)> groups,
  ) {
    final q = query.toLowerCase();
    bool hit(String? text) => text?.toLowerCase().contains(q) ?? false;
    final entries = <_Entry>[
      for (final (_, rows) in groups)
        for (final (_, entry) in rows) entry,
      ..._inside,
      for (final r in PreferencesRow.values.where(_preferenceDrawn))
        (
          id: r.name,
          title: preferencesRowTitle(l10n, r),
          where: preferencesPageTitle(l10n, r.page),
          summary: null,
          open: () => _openPreferences(r.page, focus: r),
        ),
    ];
    return [
      for (final e in entries)
        if (hit(e.title) || hit(e.summary))
          ListRow.nav(
            key: ValueKey('settings-search-result-${e.id}'),
            title: e.title,
            subtitle: e.where ?? e.summary,
            onTap: e.open,
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final backendUrl = widget.devBackendUrl ?? maybeDevBackendUrl();
    final localBackend = isLocalSupabaseUrl(backendUrl);
    final query = _search.text.trim();
    final groups = _groups(l10n);
    final results = query.isEmpty ? null : _results(l10n, query, groups);
    return SettingsList(
      // You is a shell page with no button of its own, so its last row ends
      // clear of the docked centre button, as a hub tab's does (IK-9).
      padding: EdgeInsets.only(bottom: listEndClearance(context)),
      header: [
        ...widget.header,
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppInsets.gutter, AppSpace.sm, AppInsets.gutter, 0),
          child: AppSearchField(
            key: const ValueKey('settings-search'),
            controller: _search,
            hint: l10n.settingsSearchHint,
            clearTooltip: l10n.commonClearSearch,
            onChanged: (_) => setState(() {}),
          ),
        ),
        if (results != null && results.isEmpty)
          Padding(
            key: const ValueKey('settings-search-empty'),
            padding: const EdgeInsets.fromLTRB(
                AppInsets.gutter, AppSpace.lg, AppInsets.gutter, 0),
            child: Text(
              l10n.settingsSearchNoResults(query),
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
      ],
      sections: results != null
          ? [SettingsSection(rows: results)]
          : [
              for (final (i, (label, rows)) in groups.indexed)
                SettingsSection(
                  label: label,
                  rows: [
                    if (i == 0) ...widget.profileRows,
                    for (final (row, _) in rows) row,
                  ],
                ),
              if (kDebugMode)
                SettingsSection(rows: [
                  LineCalibrationEntry(
                    onOpen: () => _open(
                        ScreenName.lineCalibration,
                        (_) => const LineCalibrationScreen(),
                      ),
                  ),
                ]),
              if (localBackend)
                SettingsSection(
                  label: l10n.settingsSectionDeveloper,
                  rows: [
                    ListRow.nav(
                      icon: Icons.watch_outlined,
                      title: l10n.simWatchTitle,
                      subtitle: l10n.settingsTabSimWatchSubtitle,
                      onTap: () => _open(
                          ScreenName.simWatch,
                          (_) => const SimWatchScreen(),
                        ),
                    ),
                  ],
                ),
            ],
    );
  }
}
