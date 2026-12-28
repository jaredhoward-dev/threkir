// A group run a runner posts without a club (issue #1623, decisions § 2982,
// docs/features/clubless_group_runs.md). The run is an ordinary event inside a
// hidden host club (`clubs.kind = 'host'`), so the event readers carry a
// `host_run` mark and every link to one goes to `/events/<id>`, never to a
// club page. Pure: the posting form, the run's page and the link builders read
// these. Dart twin of `apps/web/src/lib/social/group_run.ts` (the `group_run`
// parity pair); the mirror suite is `test/group_run_test.dart`.

import 'package:core_models/core_models.dart' show DistanceUnit, kMetresPerMile;

import 'char_limit.dart';
import 'preferences.dart' show UnitFormat;
import 'recurrence.dart'
    show instantForWallInZoneOrLocal, wallTimeInZoneOrLocal;

/// Live posted runs one account may have at a time. The server holds the
/// rule (`c_live_limit` in `post_group_run`); the form only says it.
const int groupRunLimit = 3;
const int groupRunTitleMax = 120;

/// The place name is also the host club's `location_label`, which keeps 80.
const int groupRunPlaceMax = 80;

enum GroupRunCadence {
  weekly('weekly'),
  biweekly('biweekly'),
  once('once');

  const GroupRunCadence(this.wire);

  /// The `p_cadence` value `post_group_run` takes.
  final String wire;
}

const _isoWeekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
const int _dayMs = 86400000;

/// The page an event opens. A posted run (its club is a host club) and an
/// event whose club slug is unknown open the stable-id `/events/<id>`, which
/// renders the run and forwards a club event to its club's page.
String eventPath(String eventId, {String? slug, String? kind, bool? hostRun}) {
  if (hostRun == true || kind == 'host' || slug == null || slug.isEmpty) {
    return '/events/$eventId';
  }
  return '/clubs/$slug/events/$eventId';
}

/// The cadence a posted run's recurrence reads as. A run is weekly, every two
/// weeks, or a one-off; anything else the form never wrote.
GroupRunCadence groupRunCadence(String? freq) => switch (freq) {
      'weekly' => GroupRunCadence.weekly,
      'biweekly' => GroupRunCadence.biweekly,
      _ => GroupRunCadence.once,
    };

/// A refusal `post_group_run` or the host-run event triggers raise, each with
/// its own sentence in the catalogues.
enum GroupRunRefusal {
  disabled,
  ack,
  limit,
  staysPublic,
  placeRequired,
  displayName,
  invalid,
}

/// The refusal [message] (with SQLSTATE [code]) names, or null for any other
/// failure (the caller words that as it words any failed write). The raise
/// text is the machine code, so it is matched as a whole word, never as part
/// of a longer one.
GroupRunRefusal? groupRunRefusal({String? code, String? message}) {
  final text = message ?? '';
  bool says(String token) =>
      RegExp('(^|[^a-z_])$token([^a-z_]|\$)').hasMatch(text);
  if (says('group_runs_disabled')) return GroupRunRefusal.disabled;
  if (says('public_place_ack_required')) return GroupRunRefusal.ack;
  if (says('group_run_limit_reached')) return GroupRunRefusal.limit;
  if (says('host_run_public')) return GroupRunRefusal.staysPublic;
  if (says('host_run_meeting_point_required')) {
    return GroupRunRefusal.placeRequired;
  }
  if (code == '22023' && text.contains('display name required')) {
    return GroupRunRefusal.displayName;
  }
  if (code == '22023' && text.contains('post_group_run:')) {
    return GroupRunRefusal.invalid;
  }
  return null;
}

/// What the form holds. Distance and pace are typed in the reader's unit.
class GroupRunDraft {
  const GroupRunDraft({
    required this.title,
    required this.weekday,
    required this.time,
    required this.cadence,
    required this.place,
    required this.lat,
    required this.lng,
    this.distance,
    this.paceMin,
    this.paceSec,
    required this.ack,
  });

  final String title;

  /// An ISO weekday code (`MO`..`SU`), or empty when none is picked.
  final String weekday;

  /// `HH:MM`.
  final String time;
  final GroupRunCadence cadence;
  final String place;
  final double? lat;
  final double? lng;
  final String? distance;
  final String? paceMin;
  final String? paceSec;
  final bool ack;
}

enum GroupRunProblem { title, weekday, time, place, point, distance, pace, ack }

/// Null for a blank field, NaN for one that is not a number.
double? _num(String? v) {
  if (v == null) return null;
  final t = v.trim();
  if (t.isEmpty) return null;
  final n = double.tryParse(t.replaceFirst(',', '.'));
  return n != null && n.isFinite ? n : double.nan;
}

/// Metres for a distance typed in [unit] (`km` or `mi`); null when blank,
/// NaN when not a number.
double? groupRunDistanceMetres(String? v, String unit) {
  final n = _num(v);
  if (n == null || n.isNaN) return n;
  return (n * (unit == 'mi' ? kMetresPerMile : 1000)).roundToDouble();
}

bool _isWhole(double v) => v.isFinite && v == v.truncateToDouble();

/// Seconds per kilometre for a pace typed as minutes and seconds per [unit],
/// to the hundredth `events.pace_target_sec` stores, so 9:00/mi reads back
/// as 9:00/mi (decisions § 2991); null when both are blank, NaN when
/// either is not a whole, in-range number.
double? groupRunPaceSecPerKm(String? min, String? sec, String unit) {
  final m = _num(min);
  final s = _num(sec);
  if (m == null && s == null) return null;
  final mm = m ?? 0;
  final ss = s ?? 0;
  if (mm.isNaN || ss.isNaN || !_isWhole(mm) || !_isWhole(ss)) return double.nan;
  if (mm < 0 || ss < 0 || ss > 59) return double.nan;
  final perUnit = mm * 60 + ss;
  if (perUnit <= 0) return double.nan;
  final perKm = UnitFormat.paceSecPerKm(perUnit, _distanceUnit(unit));
  return (perKm * 100).roundToDouble() / 100;
}

DistanceUnit _distanceUnit(String unit) =>
    unit == 'mi' ? DistanceUnit.mi : DistanceUnit.km;

/// The distance and pace fields an edit opens with, in [unit]: the stored
/// metres to two decimals (a trailing zero dropped), the stored seconds per
/// km as whole minutes and seconds per [unit]; null for what the run does
/// not set.
({String? distance, String? paceMin, String? paceSec}) groupRunFieldsFrom(
    num? distanceM, num? paceSecPerKm, String unit) {
  final perUnitM = unit == 'mi' ? kMetresPerMile : 1000;
  final distance = distanceM == null
      ? null
      : _trimFixed((distanceM / perUnitM).toStringAsFixed(2));
  if (paceSecPerKm == null || !(paceSecPerKm > 0)) {
    return (distance: distance, paceMin: null, paceSec: null);
  }
  final total = UnitFormat.paceSecPerUnit(
          paceSecPerKm.toDouble(), _distanceUnit(unit))
      .round();
  return (
    distance: distance,
    paceMin: '${total ~/ 60}',
    paceSec: '${total % 60}',
  );
}

String _trimFixed(String s) =>
    s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;

final _hhmm = RegExp(r'^(\d{2}):(\d{2})$');

bool _validTime(String t) {
  final m = _hhmm.firstMatch(t);
  return m != null && int.parse(m[1]!) < 24 && int.parse(m[2]!) < 60;
}

/// Every reason the draft cannot be posted yet, in the form's order; empty
/// when it can. The server checks the same bounds (`post_group_run`).
List<GroupRunProblem> groupRunProblems(GroupRunDraft d, String unit,
    {bool needAck = true}) {
  final out = <GroupRunProblem>[];
  final title = d.title.trim();
  if (title.isEmpty || !withinChars(title, groupRunTitleMax)) {
    out.add(GroupRunProblem.title);
  }
  if (!_isoWeekdays.contains(d.weekday)) out.add(GroupRunProblem.weekday);
  if (!_validTime(d.time)) out.add(GroupRunProblem.time);
  final place = d.place.trim();
  if (place.isEmpty || !withinChars(place, groupRunPlaceMax)) {
    out.add(GroupRunProblem.place);
  }
  final lat = d.lat;
  final lng = d.lng;
  if (lat == null ||
      lng == null ||
      !lat.isFinite ||
      !lng.isFinite ||
      lat.abs() > 90 ||
      lng.abs() > 180) {
    out.add(GroupRunProblem.point);
  }
  final metres = groupRunDistanceMetres(d.distance, unit);
  if (metres != null && (metres.isNaN || metres <= 0 || metres > 500000)) {
    out.add(GroupRunProblem.distance);
  }
  final pace = groupRunPaceSecPerKm(d.paceMin, d.paceSec, unit);
  if (pace != null && (pace.isNaN || pace > 3600)) {
    out.add(GroupRunProblem.pace);
  }
  if (needAck && !d.ack) out.add(GroupRunProblem.ack);
  return out;
}

/// The first occurrence a run posted now on [weekday] at [time] starts: that
/// weekday's date in [zone] (today included), or a week later when that
/// instant has passed. The rule `post_group_run` applies, so an edit that
/// moves the day or time lands where a fresh post would.
DateTime nextGroupRunStart(String weekday, String time, String? zone,
    {DateTime? now}) {
  final at = now ?? DateTime.now();
  final parts = time.split(':');
  final hour = int.parse(parts[0]);
  final minute = int.parse(parts[1]);
  final target = _isoWeekdays.indexOf(weekday);
  final today = wallTimeInZoneOrLocal(at, zone);
  final ahead = (target - (today.weekday - 1) + 7) % 7;
  DateTime on(int days) {
    final d = DateTime.fromMillisecondsSinceEpoch(
        DateTime.utc(today.year, today.month, today.day)
                .millisecondsSinceEpoch +
            days * _dayMs,
        isUtc: true);
    return instantForWallInZoneOrLocal(
        DateTime.utc(d.year, d.month, d.day, hour, minute), zone);
  }

  final first = on(ahead);
  return first.isAfter(at) ? first : on(ahead + 7);
}

/// The weekday and `HH:MM` a run's start reads on its own clock, for the edit
/// form.
({String weekday, String time}) groupRunWeekdayTime(
    DateTime startsAt, String? zone) {
  final w = wallTimeInZoneOrLocal(startsAt, zone);
  String p2(int n) => n.toString().padLeft(2, '0');
  return (
    weekday: _isoWeekdays[w.weekday - 1],
    time: '${p2(w.hour)}:${p2(w.minute)}',
  );
}
