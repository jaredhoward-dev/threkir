import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppIconSize, PageHeader, PushedPage;

import '../l10n/gen/app_localizations.dart';
import '../screen_names.dart';
import '../widgets/top_banner.dart';

/// The page an installed build below the policy's minimum version sees
/// (decisions § 2874). It cannot be left: the route refuses a pop and shows no
/// back button, so the only way on is the update. Saved activities stay on the
/// device and sync once the updated app opens.
class AppUpdateRequiredScreen extends StatefulWidget {
  /// Starts the update: Play's immediate update on Android when Play offers
  /// one, otherwise the store listing. Throws when neither could be opened.
  final Future<void> Function() onUpdate;

  const AppUpdateRequiredScreen({super.key, required this.onUpdate});

  @override
  State<AppUpdateRequiredScreen> createState() =>
      _AppUpdateRequiredScreenState();
}

class _AppUpdateRequiredScreenState extends State<AppUpdateRequiredScreen> {
  bool _updating = false;

  Future<void> _update() async {
    if (_updating) return;
    setState(() => _updating = true);
    try {
      await widget.onUpdate();
    } catch (e) {
      debugPrint('app update: the required update did not open: $e');
      if (mounted) {
        showTopBanner(
          context,
          AppLocalizations.of(context).updateStoreFailed,
          duration: kTopBannerMaxDuration,
        );
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: PushedPage(
        title: l10n.updateRequiredTitle,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              PageHeader(title: l10n.updateRequiredTitle),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.system_update,
                      size: AppIconSize.illustration,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      l10n.updateRequiredBody,
                      style: theme.textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: const Key('update-required-action'),
                        onPressed: _updating ? null : _update,
                        icon: _updating
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.system_update),
                        label: Text(l10n.updateRequiredAction),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The route the blocking page is pushed on. It reports no way back, so the
/// page's bar shows no back button.
class AppUpdateRequiredRoute extends MaterialPageRoute<void> {
  AppUpdateRequiredRoute({required Future<void> Function() onUpdate})
      : super(
          builder: (_) => AppUpdateRequiredScreen(onUpdate: onUpdate),
          settings: ScreenName.appUpdateRequired.settings,
        );

  @override
  bool get impliesAppBarDismissal => false;
}
