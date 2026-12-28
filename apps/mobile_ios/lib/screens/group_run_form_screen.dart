import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart' show FieldColumn, wrappingChoiceChip;

import '../event_park_course_picker.dart' show isParkCourseNotLiveError;
import '../auth_error.dart';
import '../device_timezone.dart';
import '../group_run.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../preferences.dart';
import '../rate_limit_message.dart';
import '../screen_names.dart';
import '../social_service.dart';
import '../widgets/char_limit_counter.dart';
import '../widgets/event_park_course_picker.dart';
import '../widgets/full_screen_form.dart';
import 'group_run_pin_screen.dart';

/// A run already posted, as its host's Edit opens it.
class GroupRunExisting {
  const GroupRunExisting({
    required this.id,
    required this.title,
    required this.startsAt,
    required this.timezone,
    required this.recurrenceFreq,
    required this.place,
    required this.lat,
    required this.lng,
    this.distanceM,
    this.paceTargetSec,
    this.parkCourseId,
  });

  final String id;
  final String title;
  final DateTime startsAt;
  final String? timezone;
  final String? recurrenceFreq;
  final String place;
  final double lat;
  final double lng;
  final double? distanceM;
  final double? paceTargetSec;

  /// The park course the run is on (issue #1627).
  final String? parkCourseId;
}

/// "Post a group run", and the host's Edit of one (issue #1623,
/// docs/features/clubless_group_runs.md § What the runner sees). Posting asks
/// for how often and for the public-place tick, which Post waits for; an
/// edit changes the name, day and time, meeting point and distance or pace.
/// Resolves to the new run's id when posted, to its id when saved, and to
/// null when dismissed. Web twin: `GroupRunForm.svelte`.
Future<String?> showGroupRunForm(
  BuildContext context, {
  required SocialService social,
  GroupRunExisting? existing,
  Future<String> Function() deviceTimeZone = deviceIanaTimeZone,
  Route<LatLng?> Function(LatLng? initial, String place)? pinRoute,
}) {
  final key = GlobalKey<_GroupRunFormState>();
  final l10n = AppLocalizations.of(context);
  return showFullScreenForm<String>(
    context,
    name: ScreenName.groupRunForm,
    title: existing == null ? l10n.groupRunPostTitle : l10n.groupRunEdit,
    isDirty: () => key.currentState?.isDirty ?? false,
    isBusy: () => key.currentState?.busy ?? false,
    builder: (_) => GroupRunForm(
      key: key,
      social: social,
      existing: existing,
      deviceTimeZone: deviceTimeZone,
      pinRoute: pinRoute,
    ),
  );
}

class GroupRunForm extends StatefulWidget {
  const GroupRunForm({
    super.key,
    required this.social,
    this.existing,
    this.deviceTimeZone = deviceIanaTimeZone,
    this.pinRoute,
  });

  final SocialService social;
  final GroupRunExisting? existing;
  final Future<String> Function() deviceTimeZone;

  /// Test seam for the pin picker; production pushes [GroupRunPinScreen].
  final Route<LatLng?> Function(LatLng? initial, String place)? pinRoute;

  @override
  State<GroupRunForm> createState() => _GroupRunFormState();
}

const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

class _GroupRunFormState extends State<GroupRunForm> {
  late final String _unit =
      activeDistanceUnit == DistanceUnit.mi ? 'mi' : 'km';
  final _title = TextEditingController();
  final _place = TextEditingController();
  final _distance = TextEditingController();
  final _paceMin = TextEditingController();
  final _paceSec = TextEditingController();
  late String? _parkCourseId = widget.existing?.parkCourseId;
  String? _parkCourseRefusal;
  String _weekday = '';
  String _time = '';
  GroupRunCadence _cadence = GroupRunCadence.weekly;
  LatLng? _point;
  bool _ack = false;
  bool busy = false;
  String? _error;
  List<GroupRunProblem> _shown = const [];
  late final String _baseline;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _title.text = e.title;
      _place.text = e.place;
      _point = LatLng(e.lat, e.lng);
      final start = groupRunWeekdayTime(e.startsAt, e.timezone);
      _weekday = start.weekday;
      _time = start.time;
      final fields = groupRunFieldsFrom(e.distanceM, e.paceTargetSec, _unit);
      _distance.text = fields.distance ?? '';
      _paceMin.text = fields.paceMin ?? '';
      _paceSec.text = fields.paceSec ?? '';
    }
    _baseline = _snapshot();
  }

  String _snapshot() => [
        _title.text,
        _weekday,
        _time,
        _cadence.wire,
        _place.text,
        '${_point?.latitude},${_point?.longitude}',
        _parkCourseId ?? '',
        _distance.text,
        _paceMin.text,
        _paceSec.text,
        '$_ack',
      ].join('\u0000');

  bool get isDirty => _snapshot() != _baseline;

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    _distance.dispose();
    _paceMin.dispose();
    _paceSec.dispose();
    super.dispose();
  }

  GroupRunDraft get _draft => GroupRunDraft(
        title: _title.text,
        weekday: _weekday,
        time: _time,
        cadence: _cadence,
        place: _place.text,
        lat: _point?.latitude,
        lng: _point?.longitude,
        distance: _distance.text,
        paceMin: _paceMin.text,
        paceSec: _paceSec.text,
        ack: _ack,
      );

  List<GroupRunProblem> get _problems =>
      groupRunProblems(_draft, _unit, needAck: widget.existing == null);

  bool _show(GroupRunProblem p) => _shown.contains(p) && _problems.contains(p);

  String _problemText(AppLocalizations l10n, GroupRunProblem p) => switch (p) {
        GroupRunProblem.title => l10n.groupRunProblemTitle,
        GroupRunProblem.weekday => l10n.groupRunProblemWeekday,
        GroupRunProblem.time => l10n.groupRunProblemTime,
        GroupRunProblem.place => l10n.groupRunProblemPlace,
        GroupRunProblem.point => l10n.groupRunProblemPin,
        GroupRunProblem.distance => l10n.groupRunProblemDistance,
        GroupRunProblem.pace => l10n.groupRunProblemPace,
        GroupRunProblem.ack => l10n.groupRunErrorAck,
      };

  String? _errorFor(AppLocalizations l10n, GroupRunProblem p) =>
      _show(p) ? _problemText(l10n, p) : null;

  String _refusalText(AppLocalizations l10n, GroupRunRefusal r) => switch (r) {
        GroupRunRefusal.disabled => l10n.groupRunErrorDisabled,
        GroupRunRefusal.ack => l10n.groupRunErrorAck,
        GroupRunRefusal.limit => l10n.groupRunErrorLimit(groupRunLimit),
        GroupRunRefusal.staysPublic => l10n.groupRunErrorStaysPublic,
        GroupRunRefusal.placeRequired => l10n.groupRunErrorPlaceRequired,
        GroupRunRefusal.displayName => l10n.groupRunErrorDisplayName,
        GroupRunRefusal.invalid => l10n.groupRunErrorInvalid,
      };

  String _cadenceText(AppLocalizations l10n, GroupRunCadence c) => switch (c) {
        GroupRunCadence.weekly => l10n.groupRunCadenceWeekly,
        GroupRunCadence.biweekly => l10n.groupRunCadenceBiweekly,
        GroupRunCadence.once => l10n.groupRunCadenceOnce,
      };

  /// "Monday" in the reader's language. 2024-01-01 was a Monday.
  String _weekdayName(String code, String tag) => DateFormat.EEEE(tag)
      .format(DateTime(2024, 1, 1 + _weekdays.indexOf(code), 12));

  Future<void> _pickTime() async {
    final parts = _time.split(':');
    final initial = parts.length == 2
        ? TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]))
        : const TimeOfDay(hour: 18, minute: 30);
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null || !mounted) return;
    String p2(int n) => n.toString().padLeft(2, '0');
    setState(() => _time = '${p2(picked.hour)}:${p2(picked.minute)}');
  }

  Future<void> _pickPoint() async {
    final route = widget.pinRoute?.call(_point, _place.text) ??
        MaterialPageRoute<LatLng?>(
          settings: ScreenName.groupRunPin.settings,
          builder: (_) =>
              GroupRunPinScreen(initial: _point, placeQuery: _place.text),
        );
    final at = await Navigator.of(context).push(route);
    if (at != null && mounted) setState(() => _point = at);
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    final problems = _problems;
    setState(() {
      _shown = problems;
      _error = null;
    });
    final point = _point;
    if (problems.isNotEmpty || point == null) return;
    setState(() => busy = true);
    final distanceM = groupRunDistanceMetres(_distance.text, _unit);
    final pace = groupRunPaceSecPerKm(_paceMin.text, _paceSec.text, _unit);
    try {
      final existing = widget.existing;
      if (existing != null) {
        final before = groupRunWeekdayTime(existing.startsAt, existing.timezone);
        final moved = before.weekday != _weekday || before.time != _time;
        await widget.social.updateGroupRun(
          existing.id,
          title: _title.text,
          place: _place.text,
          lat: point.latitude,
          lng: point.longitude,
          distanceM: distanceM,
          paceSecPerKm: pace,
          parkCourseId: _parkCourseId,
          startsAt: moved
              ? nextGroupRunStart(_weekday, _time, existing.timezone)
              : null,
          weekday:
              moved && existing.recurrenceFreq != null ? _weekday : null,
        );
        if (mounted) Navigator.of(context).pop(existing.id);
      } else {
        final id = await widget.social.postGroupRun(
          title: _title.text,
          weekday: _weekday,
          time: _time,
          cadence: _cadence.wire,
          timezone: await widget.deviceTimeZone(),
          place: _place.text,
          lat: point.latitude,
          lng: point.longitude,
          publicPlaceAck: _ack,
          distanceM: distanceM,
          paceSecPerKm: pace,
          parkCourseId: _parkCourseId,
        );
        if (mounted) Navigator.of(context).pop(id);
      }
    } catch (e) {
      debugPrint('GroupRunForm submit failed: $e');
      if (!mounted) return;
      if (isParkCourseNotLiveError(e)) {
        setState(() {
          busy = false;
          _parkCourseRefusal = l10n.eventCoursePickerNotLive;
          _error = l10n.eventCoursePickerNotLiveSummary;
        });
        return;
      }
      String? message;
      if (e is PostgrestException) {
        final refusal = groupRunRefusal(code: e.code, message: e.message);
        message = refusal == null
            ? rateLimitErrorMessage(l10n, code: e.code, message: e.message)
            : _refusalText(l10n, refusal);
      }
      final failed = widget.existing == null
          ? l10n.groupRunPostFailed
          : l10n.groupRunSaveFailed;
      setState(() {
        busy = false;
        // An offline or signed-out failure says so; anything else is the
        // form's own "couldn't post", with the raw text left to the log.
        _error = message ??
            (classifyAuthError(e) == AuthErrorKind.generic
                ? failed
                : friendlyError(l10n, e));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final posting = widget.existing == null;
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final canSubmit = !busy && (!posting || _ack);
    return FullScreenFormBody(
      save: EditorSave(
        key: const ValueKey('group-run-submit'),
        label: posting
            ? (busy ? l10n.groupRunPosting : l10n.groupRunPost)
            : (busy ? l10n.groupRunSaving : l10n.groupRunSave),
        busy: busy,
        onPressed: canSubmit ? _submit : null,
      ),
      children: [
        if (posting) ...[
          Text(l10n.groupRunPostIntro, style: muted),
          const SizedBox(height: 12),
        ],
        FieldColumn(children: [
          TextField(
            key: const ValueKey('group-run-title'),
            controller: _title,
            buildCounter: charLimitCounter(_title, groupRunTitleMax),
            decoration: InputDecoration(
              labelText: l10n.groupRunNameLabel,
              hintText: l10n.groupRunNamePlaceholder,
              errorText: _errorFor(l10n, GroupRunProblem.title),
            ),
            onChanged: (_) => setState(() {}),
          ),
          DropdownButtonFormField<String>(
            key: const ValueKey('group-run-weekday'),
            initialValue: _weekday.isEmpty ? null : _weekday,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: l10n.groupRunDayLabel,
              errorText: _errorFor(l10n, GroupRunProblem.weekday),
            ),
            hint: Text(l10n.groupRunDayPlaceholder),
            items: [
              for (final code in _weekdays)
                DropdownMenuItem(
                    value: code, child: Text(_weekdayName(code, tag))),
            ],
            onChanged: (v) => setState(() => _weekday = v ?? ''),
          ),
          InkWell(
            key: const ValueKey('group-run-time'),
            onTap: _pickTime,
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: l10n.groupRunTimeLabel,
                suffixIcon: const Icon(Icons.schedule),
                errorText: _errorFor(l10n, GroupRunProblem.time),
              ),
              child: Text(_time),
            ),
          ),
        ]),
        if (posting) ...[
          const SizedBox(height: 12),
          Text(l10n.groupRunCadenceLabel, style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          Wrap(
            key: const ValueKey('group-run-cadence'),
            spacing: 8,
            children: [
              for (final c in GroupRunCadence.values)
                wrappingChoiceChip(
                  label: _cadenceText(l10n, c),
                  selected: _cadence == c,
                  onSelected: (_) => setState(() => _cadence = c),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        FieldColumn(children: [
          TextField(
            key: const ValueKey('group-run-distance'),
            controller: _distance,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: l10n.groupRunDistanceLabel(_unit),
              errorText: _errorFor(l10n, GroupRunProblem.distance),
            ),
            onChanged: (_) => setState(() {}),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('group-run-pace-min'),
                  controller: _paceMin,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l10n.groupRunPaceLabel(_unit),
                    helperText: l10n.groupRunPaceMinutes,
                    errorText: _errorFor(l10n, GroupRunProblem.pace),
                    errorMaxLines: 3,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  key: const ValueKey('group-run-pace-sec'),
                  controller: _paceSec,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: ' ',
                    helperText: l10n.groupRunPaceSeconds,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
        ]),
        const SizedBox(height: 4),
        Text(l10n.groupRunEffortHint, style: muted),
        const SizedBox(height: 12),
        FieldColumn(children: [
          TextField(
            key: const ValueKey('group-run-place'),
            controller: _place,
            buildCounter: charLimitCounter(_place, groupRunPlaceMax),
            decoration: InputDecoration(
              labelText: l10n.groupRunPlaceLabel,
              hintText: l10n.groupRunPlacePlaceholder,
              errorText: _errorFor(l10n, GroupRunProblem.place),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ]),
        Row(
          children: [
            Expanded(
              child: Text(
                _point == null ? l10n.groupRunPinTapHint : l10n.groupRunPinSet,
                key: const ValueKey('group-run-pin-state'),
                style: _show(GroupRunProblem.point)
                    ? muted?.copyWith(color: theme.colorScheme.error)
                    : muted,
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              key: const ValueKey('group-run-pin'),
              onPressed: busy ? null : _pickPoint,
              icon: const Icon(Icons.place, size: 18),
              label: Text(l10n.groupRunPlaceFind),
            ),
          ],
        ),
        if (_show(GroupRunProblem.point))
          Text(l10n.groupRunProblemPin,
              key: const ValueKey('group-run-pin-error'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.error)),
        const SizedBox(height: 4),
        Text(l10n.groupRunMeetPublicHint,
            key: const ValueKey('group-run-meet-public-hint'), style: muted),
        const SizedBox(height: 8),
        EventParkCoursePicker(
          social: widget.social,
          initialCourseId: widget.existing?.parkCourseId,
          refusal: _parkCourseRefusal,
          onChanged: (id) => setState(() {
            _parkCourseId = id;
            _parkCourseRefusal = null;
          }),
        ),
        if (posting) ...[
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey('group-run-ack'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _ack,
            onChanged: busy ? null : (v) => setState(() => _ack = v ?? false),
            title: Text(l10n.groupRunPublicPlaceAck,
                style: theme.textTheme.bodyLarge
                    ?.copyWith(fontWeight: FontWeight.w600)),
          ),
          Text(l10n.groupRunPublicNote(groupRunLimit),
              key: const ValueKey('group-run-public-note'), style: muted),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: 12),
          Text(error,
              key: const ValueKey('group-run-error'),
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.error)),
        ],
      ],
    );
  }
}
