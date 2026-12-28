import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppSpace, ListCard, SheetScaffold;

import '../auth_error.dart';
import '../imported_run_id.dart' show ImportAccountChanged;
import '../l10n/gen/app_localizations.dart';
import '../local_route_store.dart';
import 'confirm_destructive.dart';
import 'top_banner.dart';

/// Asks the runner about the routes neither this phone nor the server can
/// place (decisions § 3536). [statsOf] is the line under a route's name.
Future<void> showUnplacedRoutesSheet(
  BuildContext context, {
  required LocalRouteStore store,
  required String Function(cm.Route route) statsOf,
}) async {
  final askedBy = store.account;
  if (askedBy == null) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => UnplacedRoutesSheet(
        store: store, askedBy: askedBy, statsOf: statsOf),
  );
}

class UnplacedRoutesSheet extends StatefulWidget {
  const UnplacedRoutesSheet({
    super.key,
    required this.store,
    required this.askedBy,
    required this.statsOf,
  });

  final LocalRouteStore store;

  /// Who was signed in when the sheet opened: the answers are theirs.
  final String askedBy;
  final String Function(cm.Route route) statsOf;

  @override
  State<UnplacedRoutesSheet> createState() => _UnplacedRoutesSheetState();
}

class _UnplacedRoutesSheetState extends State<UnplacedRoutesSheet> {
  bool _busy = false;

  /// Runs [answer], and closes the sheet once nothing is left to ask.
  Future<void> _place(Future<bool> Function() answer,
      {bool removing = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await answer();
    } catch (e) {
      debugPrint('placing a route failed: $e');
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      showTopBanner(
        context,
        removing && e is ImportAccountChanged
            ? l10n.deleteAfterSignOut
            : friendlyError(l10n, e),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || widget.store.unplacedRoutes.isNotEmpty) return;
    Navigator.pop(context);
  }

  Future<void> _remove(cm.Route route) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.routesUnplacedRemoveTitle,
      body: l10n.routesUnplacedRemoveBody,
      confirmLabel: l10n.coachingRemove,
    );
    if (!ok || !mounted) return;
    await _place(
        () => widget.store.removeUnplaced(route.id, askedBy: widget.askedBy),
        removing: true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SheetScaffold(
      title: Text(l10n.routesUnplacedTitle),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.routesUnplacedBody),
            // Another account's answers are not this sheet's to ask for.
            if (widget.store.account == widget.askedBy)
              for (final route in widget.store.unplacedRoutes) ...[
                const SizedBox(height: AppSpace.md),
                _card(context, l10n, route),
              ],
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, AppLocalizations l10n, cm.Route route) {
    final text = Theme.of(context).textTheme;
    final hidden = widget.store.mayBeAnothers(route);
    return ListCard(
      key: ValueKey('unplaced-route-${route.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(hidden ? l10n.routesUnplacedHidden : route.name,
              style: text.titleMedium),
          Text(widget.statsOf(route), style: text.bodyMedium),
          if (hidden) ...[
            const SizedBox(height: AppSpace.xs),
            Text(l10n.routesUnplacedHiddenBody, style: text.bodyMedium),
          ],
          const SizedBox(height: AppSpace.sm),
          OverflowBar(
            spacing: AppSpace.sm,
            children: hidden
                ? [
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _place(() => widget.store.leaveUnplaced(
                              route.id,
                              askedBy: widget.askedBy)),
                      child: Text(l10n.routesUnplacedNotMine),
                    ),
                  ]
                : [
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _place(() => widget.store.keepUnplaced(
                              route.id,
                              askedBy: widget.askedBy)),
                      child: Text(l10n.routesUnplacedKeep),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => _remove(route),
                      child: Text(l10n.coachingRemove),
                    ),
                  ],
          ),
        ],
      ),
    );
  }
}
