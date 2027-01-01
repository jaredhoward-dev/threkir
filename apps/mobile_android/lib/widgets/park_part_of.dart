import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show ParkCollection, ParkCollectionTickRow, ParkCollectionUnitRow;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../l10n/gen/app_localizations.dart';
import '../park_collections.dart';
import '../screen_names.dart';
import '../screens/collection_checklist_screen.dart';

/// The "Part of: National parks, 4 of 34" line under a park's or a course's
/// name (issue #1586 S5, decisions § 2901), one tap per collection opening
/// its checklist. Owns its own read, so the two pages share one widget rather
/// than three fetches each; an auxiliary read that renders nothing while
/// loading, after a failure, or when the park is in no collection.
class ParkPartOf extends StatefulWidget {
  final ApiClient api;
  final String parkId;

  const ParkPartOf({super.key, required this.api, required this.parkId});

  @override
  State<ParkPartOf> createState() => _ParkPartOfState();
}

class _ParkPartOfState extends State<ParkPartOf> {
  List<PartOfLine> _lines = const [];
  Map<String, ParkCollection> _bySlug = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        widget.api.fetchParkCollections(),
        widget.api.fetchParkCollectionUnits(),
      ]);
      final collections = results[0] as List<ParkCollection>;
      final units = results[1] as List<ParkCollectionUnitRow>;
      var ticks = const <ParkCollectionTickRow>[];
      try {
        ticks = await widget.api.fetchParkCollectionTicks();
      } catch (e) {
        debugPrint('park part of: ticks failed: $e');
      }
      if (!mounted) return;
      setState(() {
        _bySlug = {for (final c in collections) c.slug: c};
        _lines = partOfCollections(widget.parkId, collections, units, ticks);
      });
    } catch (e) {
      debugPrint('park part of: load failed: $e');
    }
  }

  void _open(PartOfLine line) {
    final collection = _bySlug[line.slug];
    if (collection == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.collection.settings,
        builder: (_) => CollectionChecklistScreen(
          api: widget.api,
          collection: collection,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_lines.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final link = theme.textTheme.bodyMedium?.copyWith(
      color: AppSemanticColors.ofTheme(theme).primaryText,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      key: const Key('park-part-of'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(l10n.collectionsPartOf(''), style: muted),
          for (var i = 0; i < _lines.length; i++) ...[
            InkWell(
              key: Key('park-part-of-${_lines[i].slug}'),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => _open(_lines[i]),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
                child: Text(
                  '${_lines[i].title}, '
                  '${l10n.collectionsProgress(_lines[i].progress.done, _lines[i].progress.total)}'
                  '${i < _lines.length - 1 ? ' ·' : ''}',
                  style: link,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
