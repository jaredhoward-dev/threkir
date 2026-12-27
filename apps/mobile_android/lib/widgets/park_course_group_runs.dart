import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../course_group_runs.dart';
import '../event_nav.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../recurrence.dart' show wallTimeInZoneOrLocal;
import '../social_service.dart';
import 'unverified_tag.dart';

/// Upcoming group runs that name a park course (issue #1627): the course
/// screen lists its own, the park screen lists every course's and names the
/// course on each row. An auxiliary read of its own: nothing shows until it
/// answers, and none and a failed read both leave the section out, so the
/// screen never depends on it. A row opens the run's page. Five show at first
/// and "Show more" reveals the rest in place; when the read met the server's
/// bound, a line at the end says there may be more (decisions § 3352).
/// Mirrors web `ParkCourseGroupRuns.svelte`.
class ParkCourseGroupRuns extends StatefulWidget {
  /// The courses to list runs for, with their names for the park screen.
  final List<({String id, String name})> courses;

  /// True on the park screen: every row names its course.
  final bool parkScope;
  final SocialService? social;

  const ParkCourseGroupRuns({
    super.key,
    required this.courses,
    this.parkScope = false,
    this.social,
  });

  @override
  State<ParkCourseGroupRuns> createState() => _ParkCourseGroupRunsState();
}

class _ParkCourseGroupRunsState extends State<ParkCourseGroupRuns> {
  late final SocialService _social = widget.social ?? SocialService();
  List<CourseGroupRun> _runs = const [];
  bool _capped = false;
  int _shown = courseGroupRunsShown;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ParkCourseGroupRuns old) {
    super.didUpdateWidget(old);
    if (_key(old.courses) != _key(widget.courses)) _load();
  }

  static String _key(List<({String id, String name})> courses) =>
      [for (final c in courses) c.id].join(',');

  Future<void> _load() async {
    final ids = [for (final c in widget.courses) c.id];
    if (ids.isEmpty) {
      if (_runs.isNotEmpty) setState(() => _runs = const []);
      return;
    }
    try {
      final list = await _social.fetchCourseGroupRuns(ids);
      if (!mounted) return;
      setState(() {
        _runs = list.runs;
        _capped = list.capped;
        _shown = courseGroupRunsShown;
      });
    } catch (e) {
      debugPrint('park course group runs: read failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_runs.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final more = courseGroupRunsMore(_runs.length, _shown);
    final names = {for (final c in widget.courses) c.id: c.name};
    return Column(
      key: const ValueKey('park-group-runs'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            widget.parkScope
                ? l10n.parksGroupRunsParkTitle
                : l10n.parksGroupRunsCourseTitle,
            style: theme.textTheme.titleMedium,
          ),
        ),
        for (final run in _runs.take(_shown))
          ListTile(
            key: ValueKey('park-group-run-${run.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: Row(
              children: [
                Flexible(
                  child: Text(run.title,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
                if (run.hostRun) ...[
                  const SizedBox(width: 8),
                  const UnverifiedTag(),
                ],
              ],
            ),
            subtitle: Text([
              DateFormat.MMMEd(tag)
                  .add_jm()
                  .format(wallTimeInZoneOrLocal(run.next, run.timezone)),
              if (widget.parkScope && names[run.courseId] != null)
                l10n.parksGroupRunsOnCourse(names[run.courseId]!),
              run.hostRun
                  ? l10n.parksGroupRunsPostedBy(run.hostName)
                  : l10n.parksGroupRunsHostedBy(run.hostName),
            ].join(' · ')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openEventPath(context, run.path, social: _social),
          ),
        if (more > 0)
          OutlinedButton(
            key: const ValueKey('park-group-runs-more'),
            onPressed: () => setState(() => _shown += more),
            child: Text(l10n.parksGroupRunsShowMore(more)),
          )
        else if (_capped)
          Text(
            l10n.parksGroupRunsCapped,
            key: const ValueKey('park-group-runs-capped'),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
      ],
    );
  }
}
