import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppSearchField,
        EmptyState,
        PageHeader,
        PushedPage,
        SectionHeader;

import '../adaptive_width.dart';
import '../any_time_courses.dart' show parkSearchMatches, parkSearchTerms;
import '../l10n/gen/app_localizations.dart';
import '../park_courses.dart' show groupParksByRegion, regionName;
import 'park_courses_screen.dart' show ParkCard, ParkScreen;
import '../screen_names.dart';

/// The parks a search finds: by a park's own name and place, or by any of its
/// courses' names, so a course name leads to the park that holds it. Every
/// park and course is already loaded, so it is matched on the list
/// ([parkSearchMatches]).
List<ParkListing> parksMatching(
  List<ParkListing> parks,
  Map<String, List<ParkCourseSummary>> coursesByPark,
  String query,
) {
  final terms = parkSearchTerms(query);
  if (terms.isEmpty) return parks;
  return [
    for (final listing in parks)
      if (parkSearchMatches(
            terms,
            parkName: listing.park.name,
            regionCode: listing.park.regionCode,
          ) ||
          (coursesByPark[listing.park.id] ?? const []).any(
            (c) => parkSearchMatches(
              terms,
              courseName: c.name,
              parkName: listing.park.name,
              regionCode: listing.park.regionCode,
            ),
          ))
        listing,
  ];
}

Future<void> _pushPark(
  BuildContext context,
  ApiClient? api,
  ParkListing listing,
) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.park.settings,
        builder: (_) => ParkScreen(api: api, listing: listing),
      ),
    );

/// The parks as a list, grouped by region: what Explore's "Show all parks"
/// opens. Its search is Explore's, so a search typed here narrows the map
/// too once back.
class ParksListScreen extends StatefulWidget {
  final ApiClient? api;
  final List<ParkListing> parks;
  final Map<String, List<ParkCourseSummary>> coursesByPark;
  final TextEditingController search;
  final ValueChanged<String> onSearch;

  /// The parks the signed-in reader has a collection tick in, as the caller
  /// already read them (decisions § 2939); their cards carry a check.
  final Set<String> ticked;

  const ParksListScreen({
    super.key,
    required this.api,
    required this.parks,
    required this.coursesByPark,
    required this.search,
    required this.onSearch,
    this.ticked = const {},
  });

  @override
  State<ParksListScreen> createState() => _ParksListScreenState();
}

class _ParksListScreenState extends State<ParksListScreen> {
  late String _query = widget.search.text;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() => _query = value);
      widget.onSearch(value);
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    widget.search.clear();
    setState(() => _query = '');
    widget.onSearch('');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final groups = groupParksByRegion<ParkListing>(
      parksMatching(widget.parks, widget.coursesByPark, _query),
      regionCodeOf: (p) => p.park.regionCode,
      nameOf: (p) => p.park.name,
    );
    final wide = widthClassOf(context) == WidthClass.expanded;
    Widget card(ParkListing listing) => ParkCard(
          key: ValueKey('parks-park-${listing.park.id}'),
          listing: listing,
          courses: widget.coursesByPark[listing.park.id],
          done: widget.ticked.contains(listing.park.id),
          onTap: () => _pushPark(context, widget.api, listing),
        );
    // One row per region heading and per card (two cards a row when wide),
    // built as they near the screen: every card carries a live tile map, and
    // a column of every park mounted them all at once (decisions § 2699).
    final rows = <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: l10n.parksTitle,
            padding: const EdgeInsets.only(bottom: 8),
          ),
          AppSearchField(
            key: const Key('parks-list-search'),
            controller: widget.search,
            hint: l10n.parksSearchPlaceholder,
            clearTooltip: l10n.commonClearSearch,
            onChanged: _onSearch,
          ),
          if (groups.isEmpty)
            EmptyState(
              key: const Key('parks-no-match'),
              icon: Icons.search_off,
              title: l10n.parksNoMatch(_query.trim()),
              ctaLabel: l10n.commonClearSearch,
              ctaIcon: Icons.close,
              onCta: _clearSearch,
            ),
        ],
      ),
      for (final group in groups) ...[
        Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 8),
          child: SectionHeader.title(label: regionName(group.regionCode)),
        ),
        if (wide)
          for (var i = 0; i < group.parks.length; i += 2)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: card(group.parks[i])),
                const SizedBox(width: 12),
                Expanded(
                  child: i + 1 < group.parks.length
                      ? card(group.parks[i + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            )
        else
          for (final l in group.parks) card(l),
      ],
    ];
    return PushedPage(
      title: l10n.parksTitle,
      body: ListView.builder(
        key: const Key('parks-list'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        itemCount: rows.length,
        itemBuilder: (context, i) =>
            contentColumn(context, maxWidth: 1080, rows[i]),
      ),
    );
  }
}
