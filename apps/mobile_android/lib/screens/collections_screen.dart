import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show
        ParkCollection,
        ParkCollectionTickRow,
        ParkCollectionUnitRow,
        ParkListing,
        UserSavedPlaceRow;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSpace, AsyncView, EmptyState, ListCard, LoadingState, PageHeader, PushedPage, SectionHeader;

import '../known_place.dart';
import '../l10n/gen/app_localizations.dart';
import '../park_collections.dart';
import '../preferences.dart' show compactDistanceForPref;
import '../screen_names.dart';
import '../widgets/error_state.dart';
import 'collection_checklist_screen.dart';
import 'park_courses_screen.dart' show ParkScreen;

/// Every active park collection with the reader's progress (issue #1586 S5,
/// decisions § 2901): the mobile twin of web's `/collections`. The
/// collections and the membership view are one read each; the owner-only
/// ticks are a third, auxiliary read whose failure keeps the list and says
/// the progress could not load (conventions § Layered resilience). Parks near
/// you closes the list (decisions § 2912): the parks read and the place are
/// two more auxiliary steps, each failing into its own line under the heading.
/// With the server's `saved_place` gate open (decisions § 2953), a signed-in
/// runner may keep the place on their account, coarse and owner-only, and the
/// list starts from it; with the gate shut no saved-place control renders.
class CollectionsScreen extends StatefulWidget {
  final ApiClient api;

  /// Test seam for the near-you centre; production takes [bestKnownPlace].
  final Future<KnownPlace?> Function()? locate;

  const CollectionsScreen({super.key, required this.api, this.locate});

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

  List<ParkListing>? _parks;
  bool _parksFailed = false;
  KnownPlace? _place;
  bool _locating = true;
  int _radiusKm = nearYouDefaultRadiusKm;

  bool _saveAllowed = false;
  UserSavedPlaceRow? _saved;
  // True while the list is measured from the saved place itself.
  bool _fromSaved = false;
  // 'saving' | 'saved' | 'saveFailed' | 'forgetFailed', null when quiet.
  String? _saveState;

  @override
  void initState() {
    super.initState();
    _load();
    _loadParks();
    _locate();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final allowed = await widget.api.savedPlaceEnabled();
    if (!mounted || !allowed) return;
    UserSavedPlaceRow? saved;
    try {
      saved = await widget.api.fetchMySavedPlace();
    } catch (e) {
      // Unread, a stored place looks like none, and Save would overwrite it.
      debugPrint('collections: saved place failed: $e');
      return;
    }
    if (!mounted) return;
    setState(() {
      _saveAllowed = true;
      _saved = saved;
    });
    if (saved != null) _useSaved();
  }

  void _useSaved() {
    final saved = _saved;
    if (saved == null) return;
    setState(() {
      _place = (lat: saved.lat, lng: saved.lng);
      _fromSaved = true;
      _locating = false;
      _saveState = null;
    });
  }

  void _useDevice() {
    setState(() {
      _fromSaved = false;
      _saveState = null;
    });
    _locate();
  }

  Future<void> _savePlace() async {
    final place = _place;
    if (place == null) return;
    setState(() => _saveState = 'saving');
    try {
      final saved = await widget.api.saveMyPlace(place.lat, place.lng, null);
      if (!mounted) return;
      setState(() {
        _saved = saved;
        _fromSaved = true;
        _saveState = 'saved';
      });
    } catch (e) {
      debugPrint('collections: saving the place failed: $e');
      if (!mounted) return;
      setState(() => _saveState = 'saveFailed');
    }
  }

  Future<void> _forgetSaved() async {
    try {
      await widget.api.clearMySavedPlace();
      if (!mounted) return;
      setState(() {
        _saved = null;
        _saveState = null;
      });
      if (_fromSaved) _useDevice();
    } catch (e) {
      debugPrint('collections: forgetting the saved place failed: $e');
      if (!mounted) return;
      setState(() => _saveState = 'forgetFailed');
    }
  }

  Future<void> _loadParks() async {
    try {
      final parks = await widget.api.fetchParks();
      if (!mounted) return;
      setState(() {
        _parks = parks;
        _parksFailed = false;
      });
    } catch (e) {
      debugPrint('collections: parks failed: $e');
      if (!mounted) return;
      setState(() => _parksFailed = true);
    }
  }

  Future<void> _locate() async {
    setState(() => _locating = true);
    KnownPlace? place;
    try {
      place = await (widget.locate ?? bestKnownPlace)();
    } catch (e) {
      debugPrint('collections: place failed: $e');
    }
    if (!mounted) return;
    setState(() {
      // A saved place read while the fix was pending wins: the runner chose it.
      if (!_fromSaved) _place = place;
      _locating = false;
    });
  }

  Widget _savedPlaceControls(AppLocalizations l10n, TextStyle? muted) {
    final saved = _saved;
    final place = _place;
    final status = switch (_saveState) {
      'saved' => l10n.collectionsSavedPlaceSaved,
      'saveFailed' => l10n.collectionsSavedPlaceSaveFailed,
      'forgetFailed' => l10n.collectionsSavedPlaceForgetFailed,
      _ => null,
    };
    return Column(
      key: const Key('collections-saved-place'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_fromSaved)
          Text(
            saved?.label != null
                ? l10n.collectionsSavedPlaceFrom(saved!.label!)
                : l10n.collectionsSavedPlaceFromUnnamed,
            key: const Key('collections-saved-place-from'),
            style: muted,
          ),
        Wrap(
          spacing: AppSpace.sm,
          children: [
            if (place != null && !_fromSaved && !_locating)
              OutlinedButton.icon(
                key: const Key('collections-saved-place-save'),
                onPressed: _saveState == 'saving' ? null : _savePlace,
                icon: const Icon(Icons.bookmark_outline),
                label: Text(l10n.collectionsSavedPlaceSave),
              ),
            if (saved != null && !_fromSaved)
              OutlinedButton.icon(
                key: const Key('collections-saved-place-use'),
                onPressed: _useSaved,
                icon: const Icon(Icons.bookmark_outline),
                label: Text(l10n.collectionsSavedPlaceUseUnnamed),
              ),
            if (_fromSaved)
              TextButton(
                key: const Key('collections-saved-place-device'),
                onPressed: _useDevice,
                child: Text(l10n.collectionsSavedPlaceUseDevice),
              ),
            if (saved != null)
              TextButton(
                key: const Key('collections-saved-place-forget'),
                onPressed: _forgetSaved,
                child: Text(l10n.collectionsSavedPlaceForget),
              ),
          ],
        ),
        Text(l10n.collectionsSavedPlaceNote, style: muted),
        if (status != null)
          Semantics(
            liveRegion: true,
            child: Text(status,
                key: const Key('collections-saved-place-status'), style: muted),
          ),
      ],
    );
  }

  void _openPark(ParkListing listing) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.park.settings,
        builder: (_) => ParkScreen(api: widget.api, listing: listing),
      ),
    );
  }

  Widget _nearYou(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final parks = _parks;
    final place = _place;
    Widget body;
    if (_locating) {
      body = Text(l10n.collectionsNearLocating, style: muted);
    } else if (place == null) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.collectionsNearUnknown, style: muted),
          TextButton(
            key: const Key('collections-near-retry'),
            onPressed: _locate,
            child: Text(l10n.collectionsNearRetry),
          ),
        ],
      );
    } else if (_parksFailed) {
      body = Text(l10n.collectionsNearParksFailed, style: muted);
    } else if (parks == null) {
      body = const SizedBox.shrink();
    } else {
      final byId = {for (final p in parks) p.park.id: p};
      final near = parksNear(
          [for (final p in parks) p.park], place, _radiusKm);
      body = near.isEmpty
          ? Text(
              l10n.collectionsNearEmpty(
                  compactDistanceForPref(_radiusKm * 1000)),
              key: const Key('collections-near-empty'),
              style: muted,
            )
          : Column(
              children: [
                for (final n in near)
                  ListCard.row(
                    key: Key('collections-near-${n.park.id}'),
                    title: n.park.name,
                    subtitle: l10n.collectionsNearAway(
                        compactDistanceForPref(n.distanceM)),
                    chevron: true,
                    onTap: () => _openPark(byId[n.park.id]!),
                  ),
              ],
            );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpace.lg),
        SectionHeader.title(label: l10n.collectionsNearTitle),
        Text(l10n.collectionsNearIntro, style: muted),
        const SizedBox(height: AppSpace.sm),
        Text(l10n.collectionsNearRadius, style: theme.textTheme.labelLarge),
        const SizedBox(height: AppSpace.xs),
        // semantics-children: names the group of radius chips; each chip stays its own choice
        Semantics(
          container: true,
          label: l10n.collectionsNearRadius,
          child: Wrap(
            spacing: AppSpace.sm,
            children: [
              for (final r in nearYouRadiiKm)
                ChoiceChip(
                  key: Key('collections-near-radius-$r'),
                  label: Text(compactDistanceForPref(r * 1000)),
                  selected: r == _radiusKm,
                  onSelected: (_) => setState(() => _radiusKm = r),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        if (_saveAllowed) ...[
          _savedPlaceControls(l10n, muted),
          const SizedBox(height: AppSpace.sm),
        ],
        body,
      ],
    );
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
                itemCount: collections.length + 1,
                itemBuilder: (context, i) {
                  if (i == collections.length) return _nearYou(context, l10n);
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
