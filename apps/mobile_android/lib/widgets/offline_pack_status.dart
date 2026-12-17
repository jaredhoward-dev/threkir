import 'dart:async';

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors, ProgressBar;

import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart' show activeLocaleTag;
import '../offline_tile_pack.dart';
import 'live_run_map.dart' show currentTileUrl;

/// Whether a saved route's map is on the phone: saving, saved, partly saved
/// with a retry, or too long to save. Empty where there is nothing to say.
///
/// Show it only for a route saved for offline. Showing it also fetches
/// whatever the pack is missing, so a download cut short carries on as soon as
/// the runner looks at the route.
class OfflinePackStatusRow extends StatefulWidget {
  const OfflinePackStatusRow({
    super.key,
    required this.routeId,
    required this.line,
    this.packs,
  });

  final String routeId;
  final List<Waypoint> line;

  /// The app's shared store unless a test hands one in.
  final OfflineTilePackStore? packs;

  @override
  State<OfflinePackStatusRow> createState() => _OfflinePackStatusRowState();
}

class _OfflinePackStatusRowState extends State<OfflinePackStatusRow> {
  OfflineTilePackStore get _packs => widget.packs ?? OfflineTilePackStore.shared;
  bool _fetched = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_fetched) _fetch();
  }

  @override
  void didUpdateWidget(OfflinePackStatusRow old) {
    super.didUpdateWidget(old);
    if (old.routeId != widget.routeId ||
        old.line.length != widget.line.length) {
      _fetch();
    }
  }

  void _fetch() {
    _fetched = true;
    if (widget.line.length < 2) return;
    unawaited(_packs.downloadPack(
      widget.routeId,
      [for (final w in widget.line) (lat: w.lat, lng: w.lng)],
      currentTileUrl(context),
    ));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _packs,
        builder: (context, _) => _status(context),
      );

  Widget _status(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final pack = _packs.progressFor(widget.routeId);
    // Rounded down, so a pack short of a few tiles never reads as 100%.
    final percent = NumberFormat.percentPattern(activeLocaleTag).format(
        pack.total == 0 ? 0 : (pack.done * 100 ~/ pack.total) / 100);
    final (icon, colour, text) = switch (pack.status) {
      OfflinePackStatus.absent => (null, null, null),
      OfflinePackStatus.downloading => (
          Icons.downloading,
          scheme.onSurfaceVariant,
          l10n.routeOfflinePackDownloading(percent),
        ),
      OfflinePackStatus.ready => (
          Icons.map_outlined,
          AppSemanticColors.of(context).success,
          l10n.routeOfflinePackReady,
        ),
      OfflinePackStatus.partial => (
          Icons.error_outline,
          scheme.error,
          pack.done == 0
              ? l10n.routeOfflinePackNone
              : l10n.routeOfflinePackPartial(percent),
        ),
      OfflinePackStatus.tooLarge => (
          Icons.error_outline,
          scheme.error,
          l10n.routeOfflinePackTooLarge,
        ),
    };
    if (text == null) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: 20, color: colour),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, style: Theme.of(context).textTheme.bodySmall),
            ),
            if (pack.status == OfflinePackStatus.partial)
              TextButton(
                onPressed: _fetch,
                child: Text(l10n.errorStateRetry),
              ),
          ],
        ),
        if (pack.status == OfflinePackStatus.downloading)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ExcludeSemantics(
              child: ProgressBar(value: pack.done / pack.total),
            ),
          ),
      ],
    );
  }
}
