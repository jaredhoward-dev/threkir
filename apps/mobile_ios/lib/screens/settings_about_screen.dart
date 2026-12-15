import 'dart:io';

import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ui_kit/ui_kit.dart'
    show ListRow, PageHeader, PushedPage, SettingsList, SettingsSection;

import '../l10n/gen/app_localizations.dart';
import '../legal_links.dart';
import '../review_prompt.dart' as review;
import '../widgets/top_banner.dart';

/// The result of an update check, decoupled from the `in_app_update` plugin
/// enums so the screen (and its tests) don't depend on the platform channel.
/// [idle] is the mount state — the check is user-initiated, so opening the
/// screen costs no Play round-trip.
enum AppUpdateStatus { idle, checking, available, upToDate, unavailable }

/// Default update check — Google Play In-App Updates (Android only). A
/// non-Play build (dev, sideload, iOS) has no update channel, so it reports
/// [AppUpdateStatus.unavailable] and the screen says so rather than
/// surfacing an error. L4: any plugin error fails closed to `unavailable`,
/// never a crash on the About screen.
Future<AppUpdateStatus> defaultCheckUpdate() async {
  if (!Platform.isAndroid) return AppUpdateStatus.unavailable;
  try {
    final info = await InAppUpdate.checkForUpdate();
    return info.updateAvailability == UpdateAvailability.updateAvailable
        ? AppUpdateStatus.available
        : AppUpdateStatus.upToDate;
  } catch (_) {
    return AppUpdateStatus.unavailable;
  }
}

/// Default update trigger — Play's immediate in-app update flow. On success
/// Play downloads + installs + restarts the app; a failure/decline throws and
/// the caller surfaces a banner.
Future<void> defaultPerformUpdate() async {
  await InAppUpdate.performImmediateUpdate();
}

/// Settings → About & updates: the installed version, the update path, and
/// the open-source licenses. Mirrors web's `/settings/licenses` plus the
/// version + update rows a web build has no need for.
class SettingsAboutScreen extends StatefulWidget {
  /// Test seams for the update path — production uses the top-level defaults.
  final Future<AppUpdateStatus> Function()? checkUpdate;
  final Future<void> Function()? performUpdate;

  /// Test seam for the "Rate Threkir" row; production opens the store
  /// listing through `in_app_review`.
  final Future<void> Function()? openStoreListing;

  const SettingsAboutScreen({
    super.key,
    this.checkUpdate,
    this.performUpdate,
    this.openStoreListing,
  });

  @override
  State<SettingsAboutScreen> createState() => _SettingsAboutScreenState();
}

class _SettingsAboutScreenState extends State<SettingsAboutScreen> {
  late final Future<String> _version = _loadVersion();
  AppUpdateStatus _status = AppUpdateStatus.idle;
  bool _updating = false;

  Future<String> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.buildNumber.isEmpty
          ? info.version
          : '${info.version} (${info.buildNumber})';
    } catch (_) {
      return '';
    }
  }

  Future<void> _checkForUpdate() async {
    if (_status == AppUpdateStatus.checking) return;
    setState(() => _status = AppUpdateStatus.checking);
    final check = widget.checkUpdate ?? defaultCheckUpdate;
    final status = await check();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _update() async {
    if (_updating) return;
    final perform = widget.performUpdate ?? defaultPerformUpdate;
    final check = widget.checkUpdate ?? defaultCheckUpdate;
    setState(() => _updating = true);
    try {
      await perform();
      // The immediate flow restarts the app on success; if control returns
      // (a declined / no-op update), re-check so the row reflects reality.
      final status = await check();
      if (mounted) setState(() => _status = status);
    } catch (_) {
      if (mounted) {
        showTopBanner(context, AppLocalizations.of(context).aboutUpdateFailed);
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _rate() async {
    final open = widget.openStoreListing ?? review.openStoreListing;
    try {
      await open();
    } catch (e) {
      debugPrint('opening the store listing failed: $e');
      if (mounted) {
        showTopBanner(context, AppLocalizations.of(context).aboutRateFailed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return PushedPage(
      title: l10n.aboutTitle,
      body: SafeArea(
        child: FutureBuilder<String>(
          future: _version,
          builder: (context, version) => SettingsList(
            header: [PageHeader(title: l10n.aboutTitle)],
            sections: [
              SettingsSection(
                rows: [
                  ListTile(
                    leading: const Icon(Icons.info_outline),
                    title: Text(l10n.aboutVersion),
                    subtitle: Text(version.data ?? ''),
                  ),
                  _updateRow(theme, l10n),
                  // Opens the store page itself, never a "do you like Threkir?"
                  // question first: App Review allows only the system prompt to
                  // ask, and this row is the runner's own choice (decisions
                  // § 2685).
                  ListRow.nav(
                    key: const Key('rate-app'),
                    icon: Icons.star_outline,
                    title: l10n.aboutRateApp,
                    subtitle: l10n.aboutRateAppSubtitle,
                    external: true,
                    onTap: _rate,
                  ),
                  ListRow.nav(
                    icon: Icons.description,
                    title: l10n.licensesOpenSource,
                    subtitle: l10n.licensesOpenSourceSubtitle,
                    onTap: () => showLicensePage(context: context),
                  ),
                ],
              ),
              // Same four documents web links from its settings nav footer.
              // Signed-in users had no route to any of them on mobile — the
              // only links lived on the pre-account sign-up screen.
              SettingsSection(
                label: l10n.aboutLegalSection,
                rows: [
                  for (final doc in LegalDoc.values)
                    ListRow.nav(
                      icon: Icons.gavel_outlined,
                      title: legalDocLabel(l10n, doc),
                      external: true,
                      onTap: () => openLegalDoc(context, doc),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _updateRow(ThemeData theme, AppLocalizations l10n) {
    switch (_status) {
      case AppUpdateStatus.idle:
        return ListRow.action(
          key: const Key('update-check'),
          icon: Icons.system_update,
          title: l10n.aboutCheckForUpdates,
          onTap: _checkForUpdate,
        );
      case AppUpdateStatus.checking:
        return ListRow.action(
          key: const Key('update-checking'),
          icon: Icons.system_update,
          title: l10n.aboutCheckingUpdate,
          busy: true,
          onTap: null,
        );
      case AppUpdateStatus.available:
        return ListTile(
          key: const Key('update-available'),
          leading: Icon(Icons.system_update, color: theme.colorScheme.primary),
          title: Text(l10n.aboutUpdateAvailable),
          subtitle: Text(l10n.aboutUpdateAvailableSubtitle),
          trailing: _updating
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : FilledButton(onPressed: _update, child: Text(l10n.aboutUpdate)),
        );
      case AppUpdateStatus.upToDate:
        return ListTile(
          key: const Key('update-uptodate'),
          leading: Icon(
            Icons.check_circle_outline,
            color: theme.colorScheme.primary,
          ),
          title: Text(l10n.aboutUpToDate),
          trailing: const Icon(Icons.refresh),
          onTap: _checkForUpdate,
        );
      case AppUpdateStatus.unavailable:
        // Dev / sideload / iOS build: no Play update channel. Say so rather
        // than hiding the row — the user just asked, and silence reads as a
        // broken button.
        return ListTile(
          key: const Key('update-unavailable'),
          leading: const Icon(Icons.system_update),
          title: Text(l10n.aboutCheckForUpdates),
          subtitle: Text(l10n.aboutUpdateUnavailable),
        );
    }
  }
}
