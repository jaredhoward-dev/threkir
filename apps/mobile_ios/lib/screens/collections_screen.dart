import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show ParkCollection, ParkCollectionTickRow, ParkCollectionUnitRow;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSpace, AsyncView, EmptyState, ListCard, LoadingState, PageHeader, PushedPage;

import '../l10n/gen/app_localizations.dart';
import '../park_collections.dart';
import '../screen_names.dart';
import '../widgets/error_state.dart';
import 'collection_checklist_screen.dart';

/// Every active park collection with the reader's progress (issue #1586 S5,
/// decisions § 2901): the mobile twin of web's `/collections`. The
/// collections and the membership view are one read each; the owner-only
/// ticks are a third, auxiliary read whose failure keeps the list and says
/// the progress could not load (conventions § Layered resilience).
class CollectionsScreen extends StatefulWidget {
  final ApiClient api;

  const CollectionsScreen({super.key, required this.api});

  @override
  State<CollectionsScreen> createState() => _CollectionsScreenState();
}

class _CollectionsScreenState extends State<CollectionsScreen> {
  bool _loading = true;
  bool _failed = false;
  bool _ticksFailed = false;
  List<ParkCollection> _collections = const [];
  List<ParkCollectionUnitRow> _units = const [];
  List<ParkCollectionTickRow> _ticks = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    List<ParkCollection> collections;
    List<ParkCollectionUnitRow> units;
    try {
      final results = await Future.wait([
        widget.api.fetchParkCollections(),
        widget.api.fetchParkCollectionUnits(),
      ]);
      collections = results[0] as List<ParkCollection>;
      units = results[1] as List<ParkCollectionUnitRow>;
    } catch (e) {
      debugPrint('collections: load failed: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
      return;
    }
    var ticks = const <ParkCollectionTickRow>[];
    var ticksFailed = false;
    try {
      ticks = await widget.api.fetchParkCollectionTicks();
    } catch (e) {
      debugPrint('collections: ticks failed: $e');
      ticksFailed = true;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _collections = collections;
      _units = units;
      _ticks = ticks;
      _ticksFailed = ticksFailed;
    });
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
    final l10n = AppLocalizations.of(context);
    return PushedPage(
      title: l10n.collectionsTitle,
      body: Column(
        children: [
          PageHeader(title: l10n.collectionsTitle),
          Expanded(
            child: AsyncView<List<ParkCollection>>(
              loading: _loading,
              error: _failed ? l10n.collectionsFailed : null,
              data: _collections,
              isEmpty: (c) => c.isEmpty,
              loadingState: LoadingState.list(
                label: l10n.collectionsLoading,
                hasLeading: false,
              ),
              errorBuilder: (_, _) => AppErrorState(
                message: l10n.collectionsFailed,
                onRetry: _load,
              ),
              empty: EmptyState(
                icon: Icons.park_outlined,
                title: l10n.collectionsEmptyTitle,
                body: l10n.collectionsEmptyBody,
              ),
              onRefresh: _load,
              builder: (context, collections) => ListView.builder(
                primary: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, AppSpace.lg),
                itemCount: collections.length,
                itemBuilder: (context, i) {
                  final c = collections[i];
                  final progress = progressFromRows(c.id, _units, _ticks);
                  return ListCard.row(
                    key: Key('collection-${c.slug}'),
                    title: c.title,
                    subtitle: c.description,
                    meta: Text(
                      _ticksFailed
                          ? l10n.collectionsProgressFailed
                          : l10n.collectionsProgress(
                              progress.done, progress.total),
                    ),
                    chevron: true,
                    onTap: () => _open(c),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
