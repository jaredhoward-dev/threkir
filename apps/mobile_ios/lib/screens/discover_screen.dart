import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:intl/intl.dart';
import 'package:ui_kit/ui_kit.dart'
    show ActiveFilter, AppInsets, AppSearchField, AppSpace, AsyncView, ChoiceChipOption, EmptyState, FilterBar, HubTabBody, ListCard, LoadingState, StatusPill, buildChoiceChip, showFilterSheet;

import '../event_park_course.dart' show parseEventParkCourse;
import '../event_nav.dart';
import '../fab_clearance.dart';
import '../geocoding.dart' show PlaceLookup, PlaceLookupStatus, lookupPlace;
import '../known_place.dart';
import '../l10n/gen/app_localizations.dart';
import '../group_run.dart' show eventPath;
import '../l10n/list_format.dart';
import '../l10n/locale_support.dart' show activeLocaleTag;
import '../minor_units.dart';
import '../preferences.dart' show compactDistanceForPref;
import '../recurrence.dart' show wallTimeInZoneOrLocal;
import '../social_service.dart';
import '../widgets/error_state.dart';
import '../widgets/unverified_tag.dart';

/// Cross-club activity search: the Social hub's Events tab (named Discover
/// until issue #1374). Mirrors
/// `apps/web/src/lib/components/SocialDiscover.svelte`: a search field plus
/// category / cadence / weekday / time-of-day / price filters over the
/// `search_public_events` RPC (public clubs only). Tapping a result opens
/// that club event's detail. A ui_kit `HubTabBody`: in the hub it draws no
/// app bar, pushed on its own it gets a small titled one.
class DiscoverScreen extends StatefulWidget {
  final ApiClient api;
  final SocialService social;

  /// Test seams for Near me and the place field; production reads the best
  /// place the app knows and geocodes through the configured provider.
  final Future<KnownPlace?> Function()? locate;
  final Future<PlaceLookup> Function(String term)? geocoder;

  const DiscoverScreen({
    super.key,
    required this.api,
    required this.social,
    this.locate,
    this.geocoder,
  });

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

class _DiscoverScreenState extends State<DiscoverScreen> {
  final _searchCtl = TextEditingController();
  Timer? _debounce;
  int _searchGen = 0;

  String _query = '';
  String _category = '';
  String _cadence = '';
  String _byday = '';
  String _time = '';
  String _paid = '';

  /// The club-point centroid the RPC ranks by, the geocoded place's radius
  /// (null for Near me, so the RPC's default applies) and the active chip's
  /// value. Nothing here is stored or sent anywhere but the search.
  KnownPlace? _center;
  double? _radiusM;
  String _nearLabel = '';
  String? _nearError;
  bool _locating = false;
  final _nearCtl = TextEditingController();

  bool _loading = true;
  bool _error = false;
  List<PublicEventResult> _results = const [];

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtl.dispose();
    _nearCtl.dispose();
    super.dispose();
  }

  void _scheduleSearch() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _run);
  }

  Future<void> _run() async {
    final gen = ++_searchGen;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final next = await widget.api.searchPublicEvents(
        query: _query.trim().isEmpty ? null : _query.trim(),
        category: _category.isEmpty ? null : _category,
        cadence: _cadence.isEmpty ? null : _cadence,
        byday: _byday.isEmpty ? null : _byday,
        time: _time.isEmpty ? null : _time,
        paid: _paid.isEmpty ? null : _paid,
        center: _center,
        radiusM: _radiusM,
      );
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _results = next;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _results = const [];
        _error = true;
        _loading = false;
      });
    }
  }

  void _onQueryChanged(String value) {
    setState(() => _query = value);
    _scheduleSearch();
  }

  /// A posted group run opens its own page, never its hidden host club.
  void _openEvent(PublicEventResult e) {
    openEventPath(
      context,
      eventPath(e.id, slug: e.clubSlug, hostRun: e.hostRun),
      social: widget.social,
    );
  }

  String _categoryLabel(AppLocalizations l10n, String c) {
    switch (c) {
      case 'run':
        return l10n.eventEditorCatRun;
      case 'cycle':
        return l10n.eventEditorCatCycle;
      case 'class':
        return l10n.eventEditorCatClass;
      case 'social':
        return l10n.eventEditorCatSocial;
      default:
        return c;
    }
  }

  String _weekdayLabel(AppLocalizations l10n, String code) {
    switch (code) {
      case 'MO':
        return l10n.discoverDayMon;
      case 'TU':
        return l10n.discoverDayTue;
      case 'WE':
        return l10n.discoverDayWed;
      case 'TH':
        return l10n.discoverDayThu;
      case 'FR':
        return l10n.discoverDayFri;
      case 'SA':
        return l10n.discoverDaySat;
      case 'SU':
        return l10n.discoverDaySun;
      default:
        return code;
    }
  }

  /// When an event is, on its own clock: "Sat, Dec 19, 8:00 AM" for a one-off,
  /// "Weekly · Sat · 8:00 AM" for a series. A series names no date, because
  /// `search_public_events` returns neither its end nor the occurrences called
  /// off, and `startsAt` is the first one ever.
  String _whenLabel(AppLocalizations l10n, PublicEventResult e) {
    final tag = activeLocaleTag;
    final start = wallTimeInZoneOrLocal(e.startsAt, e.timezone);
    if (e.recurrenceFreq == null) {
      return DateFormat.MMMEd(tag).add_jm().format(start);
    }
    return '${_cadenceLabel(l10n, e, start)} · ${DateFormat.jm(tag).format(start)}';
  }

  String _cadenceLabel(
      AppLocalizations l10n, PublicEventResult e, DateTime start) {
    final freq = switch (e.recurrenceFreq) {
      'weekly' => l10n.discoverWeekly,
      'biweekly' => l10n.discoverBiweekly,
      'monthly' => l10n.discoverMonthly,
      _ => l10n.discoverWeekly,
    };
    final byday = e.recurrenceByday ?? const <String>[];
    final days = formatList(
      l10n,
      [
        for (final d in byday.isEmpty && e.recurrenceFreq != 'monthly'
            ? [_weekdays[start.weekday - 1]]
            : byday)
          _weekdayLabel(l10n, d)
      ],
      kind: ListKind.plain,
    );
    return days.isEmpty ? freq : '$freq · $days';
  }

  String _priceLabel(AppLocalizations l10n, PublicEventResult e) {
    if (e.priceCents == null) return l10n.discoverFree;
    final code = (e.currency ?? 'usd').toUpperCase();
    final amount = fromMinorUnits(e.priceCents!, code);
    try {
      return NumberFormat.simpleCurrency(name: code).format(amount);
    } catch (_) {
      return '${amount.toStringAsFixed(currencyFractionDigits(code))} $code';
    }
  }

  String _cadenceFilterLabel(AppLocalizations l10n, String v) => switch (v) {
        'one_off' => l10n.discoverOneOff,
        'weekly' => l10n.discoverWeekly,
        'biweekly' => l10n.discoverBiweekly,
        'monthly' => l10n.discoverMonthly,
        _ => l10n.discoverCadenceAny,
      };

  String _timeFilterLabel(AppLocalizations l10n, String v) => switch (v) {
        'morning' => l10n.discoverMorning,
        'afternoon' => l10n.discoverAfternoon,
        'evening' => l10n.discoverEvening,
        _ => l10n.discoverTimeAny,
      };

  String _priceFilterLabel(AppLocalizations l10n, String v) => switch (v) {
        'free' => l10n.discoverFree,
        'paid' => l10n.discoverPaid,
        _ => l10n.discoverPriceAny,
      };

  bool get _filtered =>
      _query.trim().isNotEmpty ||
      _category.isNotEmpty ||
      _cadence.isNotEmpty ||
      _byday.isNotEmpty ||
      _time.isNotEmpty ||
      _paid.isNotEmpty ||
      _center != null;

  void _set(VoidCallback change) {
    setState(change);
    _run();
  }

  void _clearFilters() {
    _debounce?.cancel();
    _searchCtl.clear();
    _set(() {
      _query = '';
      _category = '';
      _cadence = '';
      _byday = '';
      _time = '';
      _paid = '';
      _clearNearState();
    });
  }

  void _clearNearState() {
    _nearCtl.clear();
    _center = null;
    _radiusM = null;
    _nearLabel = '';
    _nearError = null;
  }

  void _clearNear() => _set(_clearNearState);

  Future<void> _nearMe() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _locating = true;
      _nearError = null;
    });
    KnownPlace? place;
    try {
      place = await (widget.locate ?? bestKnownPlace)();
    } catch (e) {
      debugPrint('discover: near me failed: $e');
    }
    if (!mounted) return;
    if (place == null) {
      setState(() {
        _locating = false;
        _nearError = l10n.discoverNearUnavailable;
      });
      return;
    }
    _set(() {
      _locating = false;
      _nearCtl.clear();
      _center = place;
      _radiusM = null;
      _nearLabel = l10n.discoverNearMe;
    });
  }

  Future<void> _nearPlace(String raw) async {
    final l10n = AppLocalizations.of(context);
    final term = raw.trim();
    if (term.isEmpty) {
      if (_center != null) _clearNear();
      return;
    }
    setState(() {
      _locating = true;
      _nearError = null;
    });
    PlaceLookup answer;
    try {
      answer = await (widget.geocoder ??
          (q) => lookupPlace(q, apiKey: dotenv.env['MAPTILER_KEY'] ?? ''))(term);
    } catch (e) {
      debugPrint('discover: geocode failed: $e');
      answer = const PlaceLookup.unavailable();
    }
    if (!mounted) return;
    final place = answer.place;
    if (place == null) {
      setState(() {
        _locating = false;
        _nearError = answer.status == PlaceLookupStatus.unavailable
            ? l10n.nearbyAreaSearchUnavailable
            : l10n.discoverNearNoMatch;
      });
      return;
    }
    _set(() {
      _locating = false;
      _center = (lat: place.lat, lng: place.lng);
      _radiusM = place.radiusM;
      _nearLabel = term;
    });
  }

  /// Search, the category as the quick chips, and near (me or a typed place,
  /// decisions § 2912), cadence, weekday, time of day and price in the
  /// Filters sheet, each shown as a removable chip while it is on. The always-open block of a field, two chip rows and three
  /// dropdowns took the first screen before any result (issue #1374).
  FilterBar _filterBar(AppLocalizations l10n) {
    ActiveFilter active(String label, VoidCallback onRemove) => ActiveFilter(
          label: label,
          onRemove: onRemove,
          removeTooltip: l10n.filterBarRemoveFilter(label),
        );
    final filters = [
      if (_cadence.isNotEmpty)
        active(_cadenceFilterLabel(l10n, _cadence),
            () => _set(() => _cadence = '')),
      if (_byday.isNotEmpty)
        active(_weekdayLabel(l10n, _byday), () => _set(() => _byday = '')),
      if (_time.isNotEmpty)
        active(_timeFilterLabel(l10n, _time), () => _set(() => _time = '')),
      if (_paid.isNotEmpty)
        active(_priceFilterLabel(l10n, _paid), () => _set(() => _paid = '')),
      if (_center != null)
        active(l10n.commonLabelValue(l10n.discoverNearLabel, _nearLabel),
            _clearNear),
    ];
    return FilterBar(
      key: const ValueKey('events-filter-bar'),
      search: AppSearchField(
          controller: _searchCtl,
          hint: l10n.discoverSearchPlaceholder,
          clearTooltip: l10n.commonClearSearch,
          onChanged: _onQueryChanged,
        ),
      chips: [
        for (final c in const ['', 'run', 'cycle', 'class', 'social'])
          buildChoiceChip<String>(
            context,
            ChoiceChipOption(
              value: c,
              label: c.isEmpty
                  ? l10n.discoverActivityAll
                  : _categoryLabel(l10n, c),
            ),
            _category,
            (v) => _set(() => _category = v),
          ),
      ],
      activeFilters: filters,
      filtersLabel: l10n.filterBarFilters,
      filtersSemanticLabel:
          filters.isEmpty ? null : l10n.filterBarFiltersCount(filters.length),
      activeFilterCount: filters.length,
      onOpenFilters: _openFilters,
    );
  }

  Future<void> _openFilters() {
    final l10n = AppLocalizations.of(context);
    return showFilterSheet(
      context: context,
      title: l10n.filterBarFilters,
      doneLabel: l10n.filterBarDone,
      builder: (sheetContext, setSheet) {
        final theme = Theme.of(sheetContext);
        Widget group(String heading, List<String> values, String selected,
                String Function(String) label, ValueChanged<String> onPick) =>
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(heading, style: theme.textTheme.titleSmall),
                  const SizedBox(height: AppSpace.sm),
                  // semantics-children: a group name, read once before the controls inside it
                  Semantics(
                    container: true,
                    label: heading,
                    child: Wrap(
                      spacing: AppSpace.sm,
                      children: [
                        for (final v in values)
                          ChoiceChip(
                            label: Text(label(v)),
                            selected: v == selected,
                            onSelected: (_) {
                              onPick(v);
                              setSheet(() {});
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
        Future<void> afterNear(Future<void> action) async {
          await action;
          if (sheetContext.mounted) setSheet(() {});
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            group(
              l10n.discoverCadenceLabel,
              const ['', 'one_off', 'weekly', 'biweekly', 'monthly'],
              _cadence,
              (v) => _cadenceFilterLabel(l10n, v),
              (v) => _set(() => _cadence = v),
            ),
            group(
              l10n.discoverDayLabel,
              const ['', ..._weekdays],
              _byday,
              (v) => v.isEmpty ? l10n.discoverDayAny : _weekdayLabel(l10n, v),
              (v) => _set(() => _byday = v),
            ),
            group(
              l10n.discoverTimeLabel,
              const ['', 'morning', 'afternoon', 'evening'],
              _time,
              (v) => _timeFilterLabel(l10n, v),
              (v) => _set(() => _time = v),
            ),
            group(
              l10n.discoverPriceLabel,
              const ['', 'free', 'paid'],
              _paid,
              (v) => _priceFilterLabel(l10n, v),
              (v) => _set(() => _paid = v),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.discoverNearLabel,
                      style: theme.textTheme.titleSmall),
                  const SizedBox(height: AppSpace.sm),
                  // semantics-children: names the group of near chips; each chip stays its own choice
                  Semantics(
                    container: true,
                    label: l10n.discoverNearLabel,
                    child: Wrap(
                      spacing: AppSpace.sm,
                      children: [
                        ChoiceChip(
                          key: const Key('discover-near-anywhere'),
                          label: Text(l10n.discoverNearAnywhere),
                          selected: _center == null,
                          onSelected: (_) {
                            if (_center != null) _clearNear();
                            setSheet(() {});
                          },
                        ),
                        ChoiceChip(
                          key: const Key('discover-near-me'),
                          label: Text(l10n.discoverNearMe),
                          selected: _center != null &&
                              _nearLabel == l10n.discoverNearMe,
                          onSelected: _locating
                              ? null
                              : (_) {
                                  setSheet(() {});
                                  afterNear(_nearMe());
                                },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  TextField(
                    key: const Key('discover-near-place'),
                    controller: _nearCtl,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      labelText: l10n.discoverNearPlaceholder,
                      prefixIcon: const Icon(Icons.place),
                      isDense: true,
                    ),
                    onSubmitted: (v) {
                      setSheet(() {});
                      afterNear(_nearPlace(v));
                    },
                  ),
                  if (_nearError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpace.sm),
                      child: Text(
                        _nearError!,
                        key: const Key('discover-near-error'),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: theme.colorScheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return HubTabBody(
      title: l10n.socialTabEvents,
      filters: _filterBar(l10n),
      onRefresh: _run,
      body: AsyncView<List<PublicEventResult>>(
        loading: _loading,
        error: _error ? l10n.discoverSearchFailed : null,
        data: _results,
        isEmpty: (r) => r.isEmpty,
        loadingState: LoadingState.list(
          label: l10n.discoverLoading,
          hasLeading: false,
        ),
        errorBuilder: (_, _) =>
            AppErrorState(message: l10n.discoverSearchFailed, onRetry: _run),
        empty: EmptyState(
          icon: Icons.event_busy,
          title: l10n.discoverEmpty,
          ctaLabel: _filtered ? l10n.feedClearFilters : null,
          ctaIcon: Icons.filter_alt_off,
          onCta: _filtered ? _clearFilters : null,
        ),
        builder: (_, results) => ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(AppInsets.gutter, AppSpace.sm,
              AppInsets.gutter, listEndClearance(context)),
          itemCount: results.length,
          separatorBuilder: (_, _) => const SizedBox(height: AppInsets.itemGap),
          itemBuilder: (_, i) => _ResultCard(
            event: results[i],
            title: results[i].title,
            meta: [
              _whenLabel(l10n, results[i]),
              _categoryLabel(l10n, results[i].category),
              if (results[i].discipline case final d? when d.isNotEmpty) d,
              if (parseEventParkCourse(results[i].parkCourse) case final c?)
                l10n.eventCourseRuns(c.name),
              if (results[i].distanceM case final d?)
                l10n.discoverDistanceAway(compactDistanceForPref(d)),
            ].join(' · '),
            price: _priceLabel(l10n, results[i]),
            free: results[i].priceCents == null,
            onTap: () => _openEvent(results[i]),
          ),
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final PublicEventResult event;
  final String title;
  final String meta;
  final String price;
  final bool free;
  final VoidCallback onTap;

  const _ResultCard({
    required this.event,
    required this.title,
    required this.meta,
    required this.price,
    required this.free,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListCard.row(
      margin: EdgeInsets.zero,
      dense: true,
      onTap: onTap,
      title: title,
      titleMaxLines: 1,
      badge: event.hostRun
          ? const UnverifiedTag(key: ValueKey('discover-host-run'))
          : StatusPill(
        label: price,
        foreground: free
            ? theme.colorScheme.onSurfaceVariant
            : theme.colorScheme.onPrimaryContainer,
        fill: free
            ? theme.colorScheme.surfaceContainerHighest
            : theme.colorScheme.primaryContainer,
      ),
      subtitle: event.hostRun
          ? AppLocalizations.of(context).groupRunHostedBy(event.clubName)
          : event.clubName,
      subtitleMaxLines: 1,
      meta: Text(meta,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    );
  }
}
