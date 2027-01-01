import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show ParkCollection, ParkCollectionTickRow, ParkCollectionUnitRow, ParkListing;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSpace, AsyncView, EmptyState, ListCard, LoadingState, PageHeader, PushedPage;

import '../l10n/gen/app_localizations.dart';
import '../park_collections.dart';
import '../screen_names.dart';
import '../widgets/error_state.dart';
import 'park_courses_screen.dart' show ParkScreen;
import '../widgets/stale_refresh_banner.dart';

/// One collection's checklist (issue #1586 S5, decisions § 2901): every park
/// unit, ticked or not, named by `unit_name` else the park's name, a ticked
/// row opening the park the tick was earned in and a unit with no open course
/// reading "Closed for now". Signed out, the list is the membership view with
/// a sign-in line; the ticks are an auxiliary read whose failure keeps the
/// list and says the progress could not load.
class CollectionChecklistScreen extends StatefulWidget {
  final ApiClient api;
  final ParkCollection collection;

  const CollectionChecklistScreen({
    super.key,
    required this.api,
    required this.collection,
  });

  @override
  State<CollectionChecklistScreen> createState() =>
      _CollectionChecklistScreenState();
}

class _CollectionChecklistScreenState extends State<CollectionChecklistScreen> {
  bool _loading = true;
  bool _failed = false;
  bool _ticksFailed = false;
  List<ChecklistUnit> _units = const [];
  Map<String, ParkListing> _parkById = const {};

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
    List<ParkCollectionUnitRow> rows;
    List<ParkListing> parks;
    try {
      final results = await Future.wait([
        widget.api.fetchParkCollectionUnits(),
        widget.api.fetchParks(),
      ]);
      rows = results[0] as List<ParkCollectionUnitRow>;
      parks = results[1] as List<ParkListing>;
    } catch (e) {
      debugPrint('collection checklist: load failed: $e');
      if (!mounted) return;
      if (_units.isNotEmpty) showStaleRefreshBanner(context, e);
      setState(() {
        _loading = false;
        _failed = _units.isEmpty;
      });
      return;
    }
    var ticks = const <ParkCollectionTickRow>[];
    var ticksFailed = false;
    try {
      ticks = await widget.api.fetchParkCollectionTicks();
    } catch (e) {
      debugPrint('collection checklist: ticks failed: $e');
      ticksFailed = true;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _parkById = {for (final p in parks) p.park.id: p};
      _units = checklistUnits(
        widget.collection.id,
        rows,
        [for (final p in parks) p.park],
        ticks,
      );
      _ticksFailed = ticksFailed;
    });
  }

  void _openUnit(ChecklistUnit unit) {
    final park = unit.linkPark;
    final listing = park == null ? null : _parkById[park.id];
    if (listing == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.park.settings,
        builder: (_) => ParkScreen(api: widget.api, listing: listing),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final progress = collectionProgress(_units);
    final signedIn = widget.api.userId != null;
    // A refresh keeps the last line: dropping it while loading moved the list.
    final subtitle = _units.isEmpty
        ? null
        : _ticksFailed
            ? l10n.collectionsProgressFailed
            : l10n.collectionsProgress(progress.done, progress.total);
    return PushedPage(
      title: widget.collection.title,
      body: NestedScrollView(
        headerSliverBuilder: (context, _) => [
          SliverToBoxAdapter(
            child: PageHeader(
              title: widget.collection.title,
              subtitle: subtitle,
            ),
          ),
        ],
        body: AsyncView<List<ChecklistUnit>>(
          loading: _loading,
          error: _failed ? l10n.collectionsDetailFailed : null,
          data: _units,
          isEmpty: (u) => u.isEmpty,
          loadingState: LoadingState.list(label: l10n.collectionsLoading),
          errorBuilder: (_, _) => AppErrorState(
            message: l10n.collectionsDetailFailed,
            onRetry: _load,
          ),
          empty: EmptyState(
            icon: Icons.park_outlined,
            title: l10n.collectionsChecklistEmpty,
          ),
          onRefresh: _load,
          builder: (context, units) => ListView.builder(
            primary: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, AppSpace.lg),
            itemCount: units.length + (signedIn ? 0 : 1),
            itemBuilder: (context, i) {
              if (!signedIn && i == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.sm),
                  child: Text(
                    l10n.collectionsSignIn,
                    key: const Key('collection-sign-in'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                );
              }
              final unit = units[signedIn ? i : i - 1];
              final done = unit.doneAt != null;
              return ListCard.row(
                key: Key('collection-unit-${unit.unitKey}'),
                title: unit.name,
                leading: Icon(
                  done ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: done
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outline,
                  semanticLabel: done ? l10n.collectionsUnitDone : null,
                ),
                subtitle: !done && !unit.hasOpenCourse
                    ? l10n.collectionsClosedForNow
                    : null,
                chevron: unit.linkPark != null,
                onTap: unit.linkPark == null ? null : () => _openUnit(unit),
              );
            },
          ),
        ),
      ),
    );
  }
}
