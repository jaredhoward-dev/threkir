import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ui_kit/ui_kit.dart' show SectionHeader;
import 'package:url_launcher/url_launcher.dart';

import '../course_drive.dart' show MapsApp, mapsStartUrl;
import '../l10n/gen/app_localizations.dart';
import '../park_courses.dart' show CourseEnds, formatLatLng;
import '../preferences.dart' show UnitFormat, activeDistanceUnit;
import '../walk_in.dart' show CourseWalkIn, DirectionsEnd, courseDirections;
import 'top_banner.dart';

/// Getting to a course's start: the route guide's own note on where to park
/// and walk in, directions to the start in the phone's maps app, and the
/// start and finish as coordinates to copy. Mirrors web's `CourseEndsBlock`.
/// [ends] comes from `courseEnds` over the line the screen already draws.
class CourseEndsCard extends StatelessWidget {
  final CourseEnds ends;

  /// Test seam; production opens the link in the maps app.
  final Future<bool> Function(Uri uri)? launch;

  /// The guide's getting-there note, in the guide's own language.
  final String? gettingThere;

  /// Whether "Get directions to the start" is the screen's one filled action:
  /// not when the screen has Run this course.
  final bool primary;

  /// The walk to the start: directions then end where it begins, and one
  /// sentence says the rest.
  final CourseWalkIn? walkIn;

  const CourseEndsCard({
    super.key,
    required this.ends,
    this.launch,
    this.gettingThere,
    this.primary = true,
    this.walkIn,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final note = gettingThere;
    final walk = walkIn;
    final where = courseDirections(ends.start, walk);
    void directions() => openCourseDirections(context, where.to, launch);
    final directionsLabel = courseDirectionsLabel(
      l10n,
      where.end,
      start: l10n.parksEndsGetDirections,
    );
    return Column(
      key: const Key('course-ends'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader.title(label: l10n.parkGuideGettingThere),
        const SizedBox(height: 4),
        if (note != null) ...[
          Text(note, key: const Key('park-course-guide-getting-there')),
          const SizedBox(height: 8),
        ],
        if (walk != null) ...[
          Text(
            () {
              final distance =
                  UnitFormat.shortDistance(walk.distanceM, activeDistanceUnit);
              return walk.carPark != null
                  ? l10n.parksWalkInFromCarPark(distance)
                  : l10n.parksWalkInFromTrail(distance);
            }(),
            key: const Key('course-ends-walk-in'),
          ),
          const SizedBox(height: 8),
        ],
        if (primary)
          FilledButton.icon(
            key: const Key('course-ends-get-directions'),
            onPressed: directions,
            icon: const Icon(Icons.directions),
            label: Text(directionsLabel),
          )
        else
          OutlinedButton.icon(
            key: const Key('course-ends-get-directions'),
            onPressed: directions,
            icon: const Icon(Icons.directions),
            label: Text(directionsLabel),
          ),
        const SizedBox(height: 8),
        ..._points(l10n),
      ],
    );
  }

  List<Widget> _points(AppLocalizations l10n) {
    final finish = ends.finish;
    return [
      if (finish == null)
        _EndRow(
          which: 'start-finish',
          label: l10n.parksLegendStartFinish,
          copyLabel: l10n.parksEndsCopyStartFinish,
          point: ends.start,
          launch: launch,
        )
      else ...[
        _EndRow(
          which: 'start',
          label: l10n.parksLegendStart,
          copyLabel: l10n.parksEndsCopyStart,
          point: ends.start,
          launch: launch,
        ),
        _EndRow(
          which: 'finish',
          label: l10n.parksLegendFinish,
          copyLabel: l10n.parksEndsCopyFinish,
          directionsLabel: l10n.parksEndsDirectionsFinish,
          point: finish,
          launch: launch,
        ),
      ],
    ];
  }
}

/// What a directions button to a course says: where a walk to the start
/// begins when directions end there, else [start], the place's own words for
/// the start line.
String courseDirectionsLabel(
  AppLocalizations l10n,
  DirectionsEnd end, {
  required String start,
}) =>
    switch (end) {
      DirectionsEnd.start => start,
      DirectionsEnd.carPark => l10n.parksEndsGetDirectionsCarPark,
      DirectionsEnd.trail => l10n.parksEndsGetDirectionsTrail,
    };

/// Opens directions to [point] in the platform's own maps app, with the Drive
/// this course hand-off's link; says so when no maps app takes it.
Future<void> openCourseDirections(
  BuildContext context,
  ({double lat, double lng}) point,
  Future<bool> Function(Uri uri)? launch,
) async {
  final l10n = AppLocalizations.of(context);
  final app = Platform.isIOS ? MapsApp.apple : MapsApp.google;
  var opened = false;
  try {
    opened =
        await (launch ??
            (u) => launchUrl(u, mode: LaunchMode.externalApplication))(
          Uri.parse(mapsStartUrl(app, point.lat, point.lng)),
        );
  } catch (e) {
    debugPrint('CourseEndsCard: Maps launch failed: $e');
  }
  if (!opened && context.mounted) {
    showTopBanner(context, l10n.courseDriveOpenFailed);
  }
}

class _EndRow extends StatelessWidget {
  final String which;
  final String label;
  final String copyLabel;

  /// Set on a separate finish; the start's directions is the card's button.
  final String? directionsLabel;
  final ({double lat, double lng}) point;
  final Future<bool> Function(Uri uri)? launch;

  const _EndRow({
    required this.which,
    required this.label,
    required this.copyLabel,
    this.directionsLabel,
    required this.point,
    required this.launch,
  });

  Future<void> _copy(BuildContext context, String text) async {
    final l10n = AppLocalizations.of(context);
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) showTopBanner(context, l10n.parksEndsCopied);
    } catch (e) {
      debugPrint('CourseEndsCard: copy failed: $e');
      if (context.mounted) showTopBanner(context, l10n.parksEndsCopyFailed);
    }
  }

  Future<void> _directions(BuildContext context) =>
      openCourseDirections(context, point, launch);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final text = formatLatLng(point);
    return Padding(
      key: Key('course-ends-$which'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.titleSmall),
          SelectableText(
            text,
            key: Key('course-ends-$which-coords'),
            style: theme.textTheme.bodyLarge?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              Semantics(
                label: copyLabel,
                button: true,
                excludeSemantics: true,
                onTap: () => _copy(context, text),
                child: OutlinedButton.icon(
                  key: Key('course-ends-$which-copy'),
                  onPressed: () => _copy(context, text),
                  icon: const Icon(Icons.content_copy),
                  label: Text(l10n.parksEndsCopy),
                ),
              ),
              if (directionsLabel != null)
                Semantics(
                  label: directionsLabel,
                  button: true,
                  excludeSemantics: true,
                  onTap: () => _directions(context),
                  child: OutlinedButton.icon(
                    key: Key('course-ends-$which-directions'),
                    onPressed: () => _directions(context),
                    icon: const Icon(Icons.directions),
                    label: Text(l10n.parksEndsDirections),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
