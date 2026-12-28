import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show ParkCollection, ParkCollectionTickRow, ParkCollectionUnitRow;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show wrappingActionChip;

import '../l10n/gen/app_localizations.dart';
import '../park_collections.dart';
import '../screen_names.dart';
import '../screens/collection_checklist_screen.dart';
import '../screens/collections_screen.dart';

/// The collections strip under Run any time on Races & courses (issue #1586
/// S5, decisions § 2901): one chip per collection with the reader's progress
/// and an "All collections" chip. An auxiliary read: it renders nothing while
/// loading, after a failure or when no collection is committed, so it can
/// never break the tab it sits on (conventions § Layered resilience).
class CollectionsStrip extends StatefulWidget {
  final ApiClient api;

  /// The reader's ticks, read once by the section that also ticks its park
  /// cards with them (decisions § 2945). Null while that read is out or after
  /// it failed: each chip then shows its title alone rather than a count
  /// that would read as "none done".
  final List<ParkCollectionTickRow>? ticks;

  const CollectionsStrip({super.key, required this.api, required this.ticks});

  @override
  State<CollectionsStrip> createState() => _CollectionsStripState();
}

class _CollectionsStripState extends State<CollectionsStrip> {
  List<ParkCollection> _collections = const [];
  List<ParkCollectionUnitRow> _units = const [];
  bool _ready = false;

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
      if (!mounted) return;
      setState(() {
        _collections = results[0] as List<ParkCollection>;
        _units = results[1] as List<ParkCollectionUnitRow>;
        _ready = true;
      });
    } catch (e) {
      debugPrint('collections strip: load failed: $e');
    }
  }

  void _openAll() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.collections.settings,
        builder: (_) => CollectionsScreen(api: widget.api),
      ),
    );
  }

  void _open(ParkCollection collection) {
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
    if (!_ready || _collections.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final ticks = widget.ticks;
    return SingleChildScrollView(
      key: const Key('collections-strip'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          for (final c in _collections) ...[
            wrappingActionChip(
              key: Key('collections-strip-${c.slug}'),
              leading: const Icon(Icons.park_outlined, size: 18),
              label: ticks == null
                  ? c.title
                  : '${c.title} · ${_progress(l10n, c, ticks)}',
              onPressed: () => _open(c),
            ),
            const SizedBox(width: 8),
          ],
          wrappingActionChip(
            key: const Key('collections-strip-all'),
            label: l10n.collectionsAll,
            onPressed: _openAll,
          ),
        ],
      ),
    );
  }

  String _progress(
    AppLocalizations l10n,
    ParkCollection c,
    List<ParkCollectionTickRow> ticks,
  ) {
    final p = progressFromRows(c.id, _units, ticks);
    return l10n.collectionsProgress(p.done, p.total);
  }
}
