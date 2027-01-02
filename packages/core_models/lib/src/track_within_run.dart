import 'route_follow.dart';
import 'waypoint.dart';

/// Room for a figure rounded elsewhere; a crop worth hiding moves it by more.
const kRunFiguresToleranceMetres = 10;

/// Room for a watch that writes its first or last point just outside the run.
const kTrackTimesTolerance = Duration(seconds: 5);

/// Whether [track], measured itself, holds nothing outside the run that starts
/// at [startedAt] and has these figures. The figures stated beside a track do
/// not say: an archive can hold the file as it was recorded next to the figures
/// of the cropped activity. [elapsed] is the time from start to finish with the
/// stops, when it is known. Web's `trackWithinRun` in `core/run_track_attach.ts`
/// has the same rule.
bool trackWithinRun(
  List<Waypoint> track, {
  required DateTime startedAt,
  required double distanceMetres,
  required Duration duration,
  Duration? elapsed,
}) {
  DateTime? first;
  DateTime? last;
  for (final p in track) {
    final at = p.timestamp;
    if (at == null) continue;
    if (first == null || at.isBefore(first)) first = at;
    if (last == null || at.isAfter(last)) last = at;
  }
  if (first != null && last != null) {
    if (first.isBefore(startedAt.subtract(kTrackTimesTolerance))) return false;
    final end = startedAt.add(elapsed ?? duration).add(kTrackTimesTolerance);
    if (!last.isAfter(end)) return true;
    // Without [elapsed] there may have been stops, and the length is left.
    if (elapsed != null) return false;
  }
  return (track.lastOrNull?.cumulativeDistanceMetres ?? _metres(track)) <=
      distanceMetres + kRunFiguresToleranceMetres;
}

/// Room for a position written out with fewer decimals, about a centimetre.
const _sameDegrees = 1e-7;

/// Whether the map [stored] is [part] and nothing else: every point, at its
/// place and its time. Web's `isSameTrack` in `core/run_track_attach.ts` has
/// the same rule.
bool isSameTrack(List<Waypoint> stored, List<Waypoint> part) {
  if (part.length < 2 || stored.length != part.length) return false;
  for (var i = 0; i < part.length; i++) {
    final (s, p) = (stored[i], part[i]);
    if ((s.lat - p.lat).abs() > _sameDegrees ||
        (s.lng - p.lng).abs() > _sameDegrees ||
        s.timestamp?.millisecondsSinceEpoch !=
            p.timestamp?.millisecondsSinceEpoch) {
      return false;
    }
  }
  return true;
}

double _metres(List<Waypoint> track) {
  var sum = 0.0;
  for (var i = 1; i < track.length; i++) {
    final (a, b) = (track[i - 1], track[i]);
    sum += metresBetween((lat: a.lat, lng: a.lng), (lat: b.lat, lng: b.lng));
  }
  return sum;
}
