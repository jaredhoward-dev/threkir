import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show ListCard, SectionHeader;

import '../backend_timeout.dart';
import '../known_place.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../local_run_store.dart';
import '../near_you.dart';
import '../social_service.dart';
import '../training_service.dart';
import 'near_you_row.dart';

/// Home's one "This week near you" row for a runner with runs (issue #1596):
/// the soonest club event or race close by in the next seven days, skipping
/// events of the clubs the runner is an active member of. It draws nothing until it has a row, and
/// nothing when no place is known, a read fails or nothing qualifies, so
/// Home never waits on it or carries its errors.
class NearYouThisWeek extends StatefulWidget {
  const NearYouThisWeek({
    super.key,
    required this.api,
    this.social,
    this.training,
    this.runStore,
    this.padding = EdgeInsets.zero,
    this.knownPlace,
    this.fetch,
    this.memberClubIds,
    this.now = DateTime.now,
  });

  final ApiClient api;
  final SocialService? social;
  final TrainingService? training;
  final LocalRunStore? runStore;

  /// Applied only when the row shows, so a hidden row leaves no gap.
  final EdgeInsets padding;

  /// Test seam; production reads [bestKnownPlaceWithSource], which never
  /// prompts.
  final Future<SourcedPlace?> Function()? knownPlace;

  /// Test seam; production reads `happening_near`.
  final Future<List<HappeningNearRow>> Function(KnownPlace place)? fetch;

  /// Test seam; production reads the runner's active memberships through
  /// [social], and only when the soonest thing nearby is a club event. With
  /// neither, an event is never shown.
  final Future<Set<String>> Function()? memberClubIds;

  final DateTime Function() now;

  @override
  State<NearYouThisWeek> createState() => _NearYouThisWeekState();
}

class _NearYouThisWeekState extends State<NearYouThisWeek>
    with AutomaticKeepAliveClientMixin {
  HappeningNearRow? _row;

  // Home's list drops a child scrolled far off; without this the row would
  // read again and pop back in on the way up.
  @override
  bool get wantKeepAlive => true;

  late final SocialService _social = widget.social ?? SocialService();

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// The clubs the runner is an active member of, or null when nothing here
  /// can read them.
  Future<Set<String>?> _clubIds() async {
    final seam = widget.memberClubIds;
    if (seam != null) return seam();
    return widget.social?.fetchMyActiveClubIds();
  }

  Future<void> _load() async {
    try {
      final place = await (widget.knownPlace ??
          () => bestKnownPlaceWithSource(
              runStart: runStartFrom(widget.runStore)))();
      if (place == null) return;
      final rows = await (widget.fetch ??
              (p) => widget.api.fetchHappeningNear(lat: p.lat, lng: p.lng))(
          place.place)
          .timeout(kBackendLoadTimeout);
      var pick = pickThisWeekNearYou(rows, widget.now(), const {});
      if (pick?.kind == 'event') {
        final mine = await _clubIds().timeout(kBackendLoadTimeout);
        // Without the runner's clubs the row could be one of their own
        // club's events, which Home already shows.
        pick = mine == null
            ? null
            : pickThisWeekNearYou(rows, widget.now(), mine);
      }
      if (mounted && pick != null) setState(() => _row = pick);
    } catch (e) {
      debugPrint('near you this week: unavailable: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final row = _row;
    if (row == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: widget.padding,
      child: Column(
        key: const ValueKey('near-you-week'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SectionHeader.title(label: l10n.nearYouThisWeekTitle),
          ListCard.row(
            key: const ValueKey('near-you-week-row'),
            leading: NearYouKindBadge(kind: row.kind),
            title: row.name,
            subtitle: nearYouMeta(
                l10n, localeToTag(Localizations.localeOf(context)), row),
            chevron: true,
            onTap: () => openNearYouRow(
              context,
              row,
              api: widget.api,
              social: _social,
              training: widget.training,
            ),
          ),
        ],
      ),
    );
  }
}
