import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:ui_kit/ui_kit.dart' show FilterSheetGroup, wrappingChoiceChip;

import '../geocoding.dart' show GeocodedPlace, PlaceLookup, PlaceLookupStatus;
import '../l10n/gen/app_localizations.dart';
import 'locate_problem.dart';

/// The Near filter of the Events tab and of Races & courses: nothing, where
/// the runner is, or a typed place, looked up once typing pauses. A screen
/// owns one, reads [place] into its search and searches again on [onChanged];
/// [NearFilterGroup] draws it (decisions § 3493).
class NearFilter extends ChangeNotifier {
  static const lookupPause = Duration(milliseconds: 350);
  static const _minPlaceLength = 2;

  /// The one call here that may raise the system's location prompt.
  final Future<Position> Function() locate;
  final Future<PlaceLookup> Function(String place) lookup;

  /// [place] is another one, or none.
  final VoidCallback onChanged;

  NearFilter({
    required this.locate,
    required this.lookup,
    required this.onChanged,
  });

  final placeController = TextEditingController();
  Timer? _pause;

  /// A position or a lookup that answers after its count has moved on sets
  /// nothing.
  int _locateSeq = 0;
  int _lookupSeq = 0;
  bool _disposed = false;

  GeocodedPlace? _place;
  String? _term;
  bool _locating = false;
  Object? _locateError;
  PlaceLookupStatus? _placeFailure;

  /// What the search is centred on; null narrows nothing.
  GeocodedPlace? get place => _place;

  /// [place] is where the runner is, not somewhere they typed.
  bool get isNearMe => _place != null && _term == null;
  bool get locating => _locating;

  LocateProblem? locateProblem(AppLocalizations l10n) =>
      switch (_locateError) {
        final error? => LocateProblem.from(l10n, error),
        _ => null,
      };

  /// Why the typed place filters nothing.
  String? placeError(AppLocalizations l10n) => switch (_placeFailure) {
        null => null,
        PlaceLookupStatus.unavailable => l10n.nearbyAreaSearchUnavailable,
        _ => l10n.discoverNearNoMatch,
      };

  /// The active filter chip's text; null while nothing is on.
  String? chipLabel(AppLocalizations l10n) {
    if (_place == null) return null;
    final term = _term;
    return term == null ? l10n.discoverNearMe : l10n.racesNearChip(term);
  }

  /// Centres on where the runner is. A refusal or no position says why and
  /// leaves the filter, and a place still being looked up, as they were.
  Future<void> nearMe() async {
    if (_locating) return;
    final seq = ++_locateSeq;
    _locating = true;
    _locateError = null;
    notifyListeners();
    final Position fix;
    try {
      fix = await locate();
    } catch (e) {
      debugPrint('NearFilter: locate failed: $e');
      if (_disposed || seq != _locateSeq) return;
      _locating = false;
      _locateError = e;
      notifyListeners();
      return;
    }
    if (_disposed || seq != _locateSeq) return;
    _dropLookup();
    _locating = false;
    _placeFailure = null;
    placeController.clear();
    _set(
      GeocodedPlace(
        name: '',
        lng: fix.longitude,
        lat: fix.latitude,
        radiusM: null,
        placeType: null,
      ),
      null,
    );
  }

  /// The place found last stays until the new one is, or can't be.
  void placeTyped(String value) {
    _dropLookup();
    _dropFix();
    _placeFailure = null;
    final term = value.trim();
    if (term.length < _minPlaceLength) {
      _set(null, null);
      return;
    }
    _pause = Timer(lookupPause, () => unawaited(_lookUp(term)));
    notifyListeners();
  }

  /// The keyboard's search key: looks up now what is waiting for the pause,
  /// or again what could not be looked up.
  void placeSubmitted(String value) {
    final term = value.trim();
    if (term.length < _minPlaceLength) return;
    final waiting = _pause?.isActive ?? false;
    if (!waiting && _placeFailure != PlaceLookupStatus.unavailable) return;
    unawaited(_lookUp(term));
  }

  Future<void> _lookUp(String term) async {
    _dropLookup();
    final seq = _lookupSeq;
    PlaceLookup answer;
    try {
      answer = await lookup(term);
    } catch (e) {
      debugPrint('NearFilter: place lookup failed: $e');
      answer = const PlaceLookup.unavailable();
    }
    if (_disposed || seq != _lookupSeq) return;
    final found = answer.place;
    _placeFailure = found == null ? answer.status : null;
    _set(found, found == null ? null : term);
  }

  void anywhere() {
    final had = _place != null;
    reset();
    if (had) onChanged();
  }

  /// [anywhere] for a caller that searches again by itself.
  void reset() {
    _dropLookup();
    _dropFix();
    _placeFailure = null;
    placeController.clear();
    _place = null;
    _term = null;
    notifyListeners();
  }

  void _dropLookup() {
    _pause?.cancel();
    _lookupSeq++;
  }

  void _dropFix() {
    _locateSeq++;
    _locating = false;
    _locateError = null;
  }

  void _set(GeocodedPlace? place, String? term) {
    final changed = !identical(place, _place);
    _place = place;
    _term = term;
    notifyListeners();
    if (changed) onChanged();
  }

  @override
  void dispose() {
    _disposed = true;
    _pause?.cancel();
    placeController.dispose();
    super.dispose();
  }
}

/// The Near group that opens the Filters sheet of the Events tab and of
/// Races & courses: Anywhere and Near me over a place field. Near me is the
/// one control in either sheet that may raise the system's location prompt
/// (decisions § 3481).
class NearFilterGroup extends StatelessWidget {
  /// Starts the keys of the controls: `<prefix>-near-me` and so on.
  final String keyPrefix;
  final NearFilter filter;

  const NearFilterGroup({
    super.key,
    required this.keyPrefix,
    required this.filter,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: filter,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FilterSheetGroup(
            title: l10n.discoverNearLabel,
            chips: [
              wrappingChoiceChip(
                key: Key('$keyPrefix-near-anywhere'),
                label: l10n.discoverNearAnywhere,
                selected: filter.place == null,
                onSelected: (_) => filter.anywhere(),
              ),
              wrappingChoiceChip(
                key: Key('$keyPrefix-near-me'),
                label: l10n.discoverNearMe,
                selected: filter.isNearMe,
                onSelected:
                    filter.locating ? null : (_) => unawaited(filter.nearMe()),
              ),
            ],
          ),
          TextField(
            key: Key('$keyPrefix-near-place'),
            controller: filter.placeController,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.place),
              labelText: l10n.racesNearPlace,
              isDense: true,
              errorText: filter.placeError(l10n),
              errorMaxLines: 5,
            ),
            onChanged: filter.placeTyped,
            onSubmitted: filter.placeSubmitted,
          ),
          if (filter.locateProblem(l10n) case final problem?)
            LocateProblemNote(
              key: Key('$keyPrefix-near-problem'),
              problem: problem,
              onRetry: () => unawaited(filter.nearMe()),
            ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
