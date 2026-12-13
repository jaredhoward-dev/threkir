import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:ui_kit/ui_kit.dart'
    show ListCard, ListSkeleton, SectionHeader;

import '../geocoding.dart' show GeocodedPlace, geocodePlace;
import '../known_place.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../local_run_store.dart';
import '../map_view_memory.dart' show lastRunStart;
import '../near_you.dart';
import '../preferences.dart';
import '../quiet_location.dart';
import '../race_service.dart';
import '../screen_names.dart';
import '../screens/challenges_screen.dart';
import '../screens/explore_screen.dart';
import '../screens/plans_screen.dart';
import '../screens/races_screen.dart' show showRaceListingForm;
import '../screens/social_screen.dart' show SocialTab;
import '../social_service.dart';
import '../social_surface_requests.dart';
import '../training_service.dart';
import 'club_form_sheet.dart';
import 'error_state.dart';
import 'near_you_row.dart';

enum _Phase { locating, ask, loading, rows, fallback, error }

/// What is close to the runner (issue #1596): club events, clubs, races,
/// park courses and routes from `happening_near`, for a new runner's Home
/// and the Social feed's no-follows state. Auxiliary to its host: every
/// failure stays inside the section.
class NearYouSection extends StatefulWidget {
  const NearYouSection({
    super.key,
    required this.api,
    this.social,
    this.training,
    this.preferences,
    this.runStore,
    this.knownPlace,
    this.locate = locateForBrowse,
    this.geocoder,
    this.fetch,
  });

  final ApiClient api;
  final SocialService? social;
  final TrainingService? training;
  final Preferences? preferences;
  final LocalRunStore? runStore;

  /// Test seam; production reads [bestKnownPlaceWithSource], which never
  /// prompts.
  final Future<SourcedPlace?> Function()? knownPlace;

  /// Test seam for "Use my location", the one path that may prompt.
  final Future<Position> Function() locate;

  /// Test seam; production geocodes through [geocodePlace].
  final Future<GeocodedPlace?> Function(String query)? geocoder;

  /// Test seam; production reads `happening_near`.
  final Future<List<HappeningNearRow>> Function(KnownPlace place)? fetch;

  @override
  State<NearYouSection> createState() => _NearYouSectionState();
}

class _NearYouSectionState extends State<NearYouSection> {
  _Phase _phase = _Phase.locating;
  KnownPlace? _place;
  String? _placeName;
  KnownPlaceSource _source = KnownPlaceSource.fix;
  String? _notice;
  bool _busy = false;
  bool _typing = false;
  final _placeCtrl = TextEditingController();
  List<HappeningNearRow> _rows = const [];
  int _gen = 0;

  late final SocialService _social = widget.social ?? SocialService();

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void dispose() {
    _placeCtrl.dispose();
    super.dispose();
  }

  Future<void> _resolve() async {
    SourcedPlace? place;
    try {
      place = await (widget.knownPlace ??
          () => bestKnownPlaceWithSource(
              runStart: runStartFrom(widget.runStore)))();
    } catch (e) {
      debugPrint('near you: no known place: $e');
    }
    if (!mounted) return;
    if (place == null) {
      setState(() => _phase = _Phase.ask);
      return;
    }
    await _load(place.place, null, source: place.source);
  }

  Future<void> _load(
    KnownPlace place,
    String? name, {
    KnownPlaceSource source = KnownPlaceSource.fix,
  }) async {
    final gen = ++_gen;
    setState(() {
      _place = place;
      _placeName = name;
      _source = source;
      _notice = null;
      _phase = _Phase.loading;
    });
    try {
      final rows = await (widget.fetch ??
              (p) => widget.api.fetchHappeningNear(lat: p.lat, lng: p.lng))(place)
          .timeout(const Duration(seconds: 20));
      if (!mounted || gen != _gen) return;
      final picked = pickNearYouRows(rows);
      setState(() {
        _rows = picked;
        _phase = picked.isEmpty ? _Phase.fallback : _Phase.rows;
      });
    } catch (e) {
      debugPrint('near you: read failed: $e');
      if (!mounted || gen != _gen) return;
      setState(() => _phase = _Phase.error);
    }
  }

  Future<void> _useLocation() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final l10n = AppLocalizations.of(context);
    try {
      final fix = await widget.locate();
      if (!mounted) return;
      _placeCtrl.clear();
      setState(() {
        _busy = false;
        _typing = false;
      });
      await _load((lat: fix.latitude, lng: fix.longitude), null);
    } catch (e) {
      debugPrint('near you: locate failed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = l10n.nearYouLocationUnavailable;
      });
    }
  }

  void _typePlace() {
    if (_busy) return;
    setState(() {
      _typing = true;
      _notice = null;
    });
  }

  Future<void> _lookUp(String text) async {
    final query = text.trim();
    if (query.isEmpty || _busy) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _notice = null;
    });
    GeocodedPlace? found;
    try {
      found = await (widget.geocoder ??
          (q) => geocodePlace(q, apiKey: dotenv.env['MAPTILER_KEY'] ?? ''))(query);
    } catch (e) {
      debugPrint('near you: place lookup failed: $e');
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (found == null) {
      setState(() => _notice = l10n.nearYouPlaceNotFound);
      return;
    }
    _placeCtrl.clear();
    setState(() => _typing = false);
    await _load((lat: found.lat, lng: found.lng), found.name);
  }

  Widget _placeField(AppLocalizations l10n) => TextField(
        key: const ValueKey('near-you-place-field'),
        controller: _placeCtrl,
        autofocus: true,
        enabled: !_busy,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          labelText: l10n.nearYouTypePlace,
          hintText: l10n.nearYouPlaceHint,
          suffixIcon: IconButton(
            key: const ValueKey('near-you-place-submit'),
            icon: const Icon(Icons.search),
            tooltip: l10n.nearYouTypePlace,
            onPressed: _busy ? null : () => _lookUp(_placeCtrl.text),
          ),
        ),
        onSubmitted: _lookUp,
      );

  Future<void> _push(ScreenName name, Widget Function() screen) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        settings: name.settings,
        builder: (_) => screen(),
      ));

  void _openMap(Preferences prefs) {
    _push(
      ScreenName.explore,
      () => ExploreScreen(
        apiClient: widget.api,
        preferences: prefs,
        lastRunStart: lastRunStart(widget.runStore),
      ),
    );
  }

  Future<void> _openRow(HappeningNearRow row) => openNearYouRow(
        context,
        row,
        api: widget.api,
        social: _social,
        training: widget.training,
      );

  Future<void> _startClub() async {
    final slug = await showClubFormSheet(context, social: _social);
    if (slug == null || !mounted) return;
    await openNearYouClub(context, slug,
        api: widget.api, social: _social, training: widget.training);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final prefs = widget.preferences ?? activePreferences;
    final muted = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      key: const ValueKey('near-you'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader.title(
          label: l10n.nearYouTitle,
          trailing: prefs == null
              ? null
              : TextButton(
                  key: const ValueKey('near-you-see-map'),
                  onPressed: () => _openMap(prefs),
                  child: Text(l10n.nearYouSeeMap),
                ),
        ),
        if (_place != null)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              Text(
                switch ((_placeName, _source)) {
                  (final name?, _) => l10n.nearYouNearPlace(name),
                  (_, KnownPlaceSource.mapView) => l10n.nearYouNearLastMap,
                  (_, KnownPlaceSource.runStart) => l10n.nearYouNearLastRun,
                  (_, KnownPlaceSource.fix) => l10n.nearYouNearHere,
                },
                key: const ValueKey('near-you-place'),
                style: muted,
              ),
              TextButton(
                key: const ValueKey('near-you-change'),
                onPressed: _busy ? null : _typePlace,
                child: Text(l10n.nearYouChange),
              ),
            ],
          ),
        if (_typing && _phase != _Phase.ask)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _placeField(l10n),
          ),
        if (_notice != null && _phase != _Phase.ask)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_notice!,
                style: muted?.copyWith(color: theme.colorScheme.error)),
          ),
        ...switch (_phase) {
          _Phase.locating || _Phase.loading => [
              ListSkeleton.section(
                key: const ValueKey('near-you-loading'),
                label: l10n.commonLoading,
              ),
            ],
          _Phase.ask => [_askCard(l10n, theme, muted)],
          _Phase.error => [
              AppErrorState.inline(
                key: const ValueKey('near-you-error'),
                message: l10n.nearYouError,
                onRetry: () {
                  final place = _place;
                  if (place == null) {
                    _resolve();
                  } else {
                    _load(place, _placeName, source: _source);
                  }
                },
              ),
            ],
          _Phase.fallback => _fallback(l10n, muted),
          _Phase.rows => [
              for (final row in _rows)
                ListCard.row(
                  key: ValueKey('near-you-row-${row.kind}-${row.id}'),
                  leading: NearYouKindBadge(kind: row.kind),
                  title: row.name,
                  subtitle: nearYouMeta(
                      l10n, localeToTag(Localizations.localeOf(context)), row),
                  chevron: true,
                  onTap: () => _openRow(row),
                ),
            ],
        },
      ],
    );
  }

  Widget _askCard(AppLocalizations l10n, ThemeData theme, TextStyle? muted) {
    return ListCard.flush(
      key: const ValueKey('near-you-ask'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.nearYouAskBody, style: theme.textTheme.bodyMedium),
            if (_notice != null) ...[
              const SizedBox(height: 8),
              Text(_notice!,
                  style: muted?.copyWith(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('near-you-use-location'),
              onPressed: _busy ? null : _useLocation,
              icon: const Icon(Icons.my_location),
              label: Text(l10n.nearYouUseLocation),
            ),
            const SizedBox(height: 8),
            if (_typing)
              _placeField(l10n)
            else
              OutlinedButton.icon(
                key: const ValueKey('near-you-type-place'),
                onPressed: _busy ? null : _typePlace,
                icon: const Icon(Icons.search),
                label: Text(l10n.nearYouTypePlace),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _fallback(AppLocalizations l10n, TextStyle? muted) {
    final training = widget.training;
    return [
      Padding(
        key: const ValueKey('near-you-fallback'),
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(l10n.nearYouFallbackBody, style: muted),
      ),
      ListCard.row(
        key: const ValueKey('near-you-fallback-challenges'),
        leading: const Icon(Icons.emoji_events_outlined),
        title: l10n.challengesTitle,
        chevron: true,
        onTap: () => openSocialSurface(
          context,
          SocialTab.challenges,
          fallbackName: ScreenName.challenges,
          fallback: () => ChallengesScreen(social: _social),
        ),
      ),
      if (training != null)
        ListCard.row(
          key: const ValueKey('near-you-fallback-plans'),
          leading: const Icon(Icons.event_note),
          title: l10n.plansTitle,
          chevron: true,
          onTap: () => _push(
            ScreenName.plans,
            () => PlansScreen(
              training: training,
              apiClient: widget.api,
              runStore: widget.runStore,
            ),
          ),
        ),
      ListCard.row(
        key: const ValueKey('near-you-fallback-club'),
        leading: const Icon(Icons.groups_outlined),
        title: l10n.nearYouStartClub,
        chevron: true,
        onTap: _startClub,
      ),
      ListCard.row(
        key: const ValueKey('near-you-fallback-race'),
        leading: const Icon(Icons.flag_outlined),
        title: l10n.racesSubmitRace,
        chevron: true,
        onTap: () =>
            showRaceListingForm(context, RaceService(api: widget.api)),
      ),
    ];
  }
}
