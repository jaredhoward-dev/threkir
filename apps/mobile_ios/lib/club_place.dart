import 'geocoding.dart' show PlaceLookup, PlaceLookupStatus;

/// The point a club is stored at, or null for a place with no match (or too
/// short to look up): the name is free text and need not be on a map. The
/// caller asks about [PlaceLookupStatus.unavailable] first.
String? clubPointFrom(PlaceLookup lookup) {
  final place = lookup.place;
  return place == null ? null : 'SRID=4326;POINT(${place.lng} ${place.lat})';
}

/// What a saved club form writes for the location. The name and the point go
/// together or not at all, so a point never outlives the place it stands for.
typedef ClubPlace = ({String? label, String? point});

sealed class ClubPlaceAnswer {
  const ClubPlaceAnswer();
}

/// Leave both columns as they are.
class ClubPlaceKept extends ClubPlaceAnswer {
  const ClubPlaceKept();
}

class ClubPlaceSet extends ClubPlaceAnswer {
  final ClubPlace place;
  const ClubPlaceSet(this.place);
}

/// The organiser has to say whether to go on without a point.
class ClubPlaceUnavailable extends ClubPlaceAnswer {
  const ClubPlaceUnavailable();
}

/// The location to write for the [typed] place. [saved] is the name the club
/// already has (null for a new one). A name left alone keeps its point and is
/// not looked up, unless the club has none: then this save tries for one, and
/// says nothing if it does not get it. Web's `clubPlaceFields` is the same
/// rule (decisions § 3445).
Future<ClubPlaceAnswer> clubPlaceFields({
  required String typed,
  required String? saved,
  required bool withoutPlace,
  required Future<bool> Function() lacksPoint,
  required Future<PlaceLookup> Function(String label) lookup,
}) async {
  final label = typed.trim();
  final untouched = label == (saved ?? '').trim();
  if (untouched && (label.isEmpty || !await lacksPoint())) {
    return const ClubPlaceKept();
  }
  final answer =
      label.isNotEmpty && !withoutPlace ? await lookup(label) : null;
  final point = answer == null ? null : clubPointFrom(answer);
  if (untouched) {
    return point == null
        ? const ClubPlaceKept()
        : ClubPlaceSet((label: label, point: point));
  }
  if (answer?.status == PlaceLookupStatus.unavailable) {
    return const ClubPlaceUnavailable();
  }
  return ClubPlaceSet((label: label.isEmpty ? null : label, point: point));
}
