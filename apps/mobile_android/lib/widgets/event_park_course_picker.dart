import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show ActionListTile, AppSearchField;

import '../event_park_course_picker.dart';
import '../l10n/gen/app_localizations.dart';
import '../preferences.dart' show formatDistanceForPref;
import '../social_service.dart';

enum _Phase { idle, searching, done, failed }

/// The optional "Runs a park course" field (issue #1627). It links the
/// course; nothing of the course is copied onto the event, so a distance left
/// empty is read from the course. Picking one shows the host the course's
/// group-permit line. Mirrors web `EventParkCoursePicker.svelte`.
class EventParkCoursePicker extends StatefulWidget {
  final SocialService social;

  /// The course the event already names, or null.
  final String? initialCourseId;
  final ValueChanged<String?> onChanged;

  /// The server's refusal of the picked course, already translated; the form
  /// clears it when the pick changes.
  final String? refusal;

  const EventParkCoursePicker({
    super.key,
    required this.social,
    required this.onChanged,
    this.initialCourseId,
    this.refusal,
  });

  @override
  State<EventParkCoursePicker> createState() => _EventParkCoursePickerState();
}

class _EventParkCoursePickerState extends State<EventParkCoursePicker> {
  static const _searchDelay = Duration(milliseconds: 250);

  final _query = TextEditingController();
  Timer? _timer;
  int _searchSeq = 0;
  String? _courseId;
  ParkCourseOption? _chosen;
  bool _chosenUnreadable = false;
  List<ParkCourseOption> _results = const [];
  _Phase _phase = _Phase.idle;

  @override
  void initState() {
    super.initState();
    _courseId = widget.initialCourseId;
    if (_courseId case final id?) _loadChosen(id);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadChosen(String id) async {
    try {
      final option = await widget.social.fetchParkCourseOption(id);
      if (!mounted || _courseId != id) return;
      setState(() {
        _chosen = option;
        _chosenUnreadable = option == null;
      });
    } catch (e) {
      debugPrint('park course picker: linked course read failed: $e');
      if (!mounted || _courseId != id) return;
      setState(() => _chosenUnreadable = true);
    }
  }

  void _onQuery(String text) {
    _timer?.cancel();
    final seq = ++_searchSeq;
    if (parkCourseSearchTerm(text) == null) {
      setState(() {
        _results = const [];
        _phase = _Phase.idle;
      });
      return;
    }
    setState(() => _phase = _Phase.searching);
    _timer = Timer(_searchDelay, () => _search(text, seq));
  }

  Future<void> _search(String text, int seq) async {
    try {
      final results = await widget.social.searchParkCoursesForEvent(text);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = results;
        _phase = _Phase.done;
      });
    } catch (e) {
      debugPrint('park course picker: search failed: $e');
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = const [];
        _phase = _Phase.failed;
      });
    }
  }

  void _pick(ParkCourseOption option) {
    _timer?.cancel();
    _searchSeq++;
    _query.clear();
    setState(() {
      _chosen = option;
      _chosenUnreadable = false;
      _courseId = option.id;
      _results = const [];
      _phase = _Phase.idle;
    });
    widget.onChanged(option.id);
  }

  void _clear() {
    setState(() {
      _chosen = null;
      _chosenUnreadable = false;
      _courseId = null;
    });
    widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final chosen = _chosen;
    if (_courseId != null) {
      return Column(
        key: const Key('event-park-course-field'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.eventCoursePickerLabel, style: theme.textTheme.labelLarge),
          ActionListTile(
            key: const Key('event-park-course-chosen'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.park_outlined),
            title: Text(
              chosen?.name ??
                  (_chosenUnreadable
                      ? l10n.eventCoursePickerLinkedUnreadable
                      : l10n.eventCoursePickerLoading),
            ),
            subtitle: chosen == null
                ? null
                : Text(
                    '${chosen.parkName} · ${formatDistanceForPref(chosen.distanceM)}',
                  ),
            action: TextButton(
              key: const Key('event-park-course-clear'),
              onPressed: _clear,
              child: Text(l10n.eventCoursePickerClear),
            ),
          ),
          if (widget.refusal case final refusal?)
            Text(
              refusal,
              key: const Key('event-park-course-refusal'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          if (chosen != null && !parkCourseIsPickable(chosen))
            Text(
              l10n.eventCoursePickerClosedNow,
              key: const Key('event-park-course-closed'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          const SizedBox(height: 4),
          Text(
            l10n.parksGroupPermitNotice,
            key: const Key('event-park-course-permit'),
            style: muted,
          ),
          if (chosen != null) ...[
            const SizedBox(height: 4),
            Text(
              l10n.eventCoursePickerDistanceHint(
                formatDistanceForPref(chosen.distanceM),
              ),
              key: const Key('event-park-course-distance-hint'),
              style: muted,
            ),
          ],
        ],
      );
    }
    return Column(
      key: const Key('event-park-course-field'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.eventCoursePickerLabel, style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        AppSearchField(
          key: const Key('event-park-course-search'),
          controller: _query,
          hint: l10n.eventCoursePickerSearchPlaceholder,
          hintMaxLines: 6,
          clearTooltip: l10n.commonClearSearch,
          onChanged: _onQuery,
        ),
        const SizedBox(height: 4),
        Text(l10n.eventCoursePickerHint, style: muted),
        switch (_phase) {
          _Phase.searching => Text(
            l10n.eventCoursePickerSearching,
            style: muted,
          ),
          _Phase.failed => Text(
            l10n.eventCoursePickerSearchFailed,
            key: const Key('event-park-course-search-failed'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
          _Phase.done when _results.isEmpty => Text(
            l10n.eventCoursePickerNoMatches,
            key: const Key('event-park-course-empty'),
            style: muted,
          ),
          _ => const SizedBox.shrink(),
        },
        for (final option in _results)
          ListTile(
            key: ValueKey('event-park-course-option-${option.id}'),
            contentPadding: EdgeInsets.zero,
            title: Text(option.name),
            subtitle: Text(
              '${option.parkName} · ${formatDistanceForPref(option.distanceM)}',
            ),
            onTap: () => _pick(option),
          ),
      ],
    );
  }
}
