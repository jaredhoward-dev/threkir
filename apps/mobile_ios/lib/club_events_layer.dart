// Explore's Events layer (issue #1596): `public_events_in_bbox` rows grouped
// into one pin per club, at the club's public point (never the meeting point,
// which the read does not return). Each club lists its upcoming public events
// soonest first, a recurring series as its next occurrence in its own
// timezone (the `recurrence` parity pair), skipping an occurrence the
// organiser called off, as the server's ordering does. Web groups the same
// way in `apps/web/src/lib/explore/club_events.ts`.

import 'package:core_models/core_models.dart' as cm;

import 'catalogue_browse.dart' show compareFoldedNames;
import 'recurrence.dart';

class ClubEvent {
  const ClubEvent({
    required this.id,
    required this.title,
    required this.next,
    required this.timezone,
    required this.recurring,
  });

  final String id;
  final String title;

  /// The next occurrence not called off: the one-off's start, or a series'
  /// next instance.
  final DateTime next;
  final String? timezone;
  final bool recurring;
}

class ClubEventsPin {
  const ClubEventsPin({
    required this.clubId,
    required this.clubName,
    required this.clubSlug,
    required this.lat,
    required this.lng,
    required this.events,
  });

  final String clubId;
  final String clubName;
  final String? clubSlug;
  final double lat;
  final double lng;

  /// Soonest first; never empty.
  final List<ClubEvent> events;
}

/// A pin's events are capped so a club with a long calendar stays one short card.
const int clubEventsShown = 5;

/// The first occurrence at or after [now] that is not in [cancelled]. At most
/// `cancelled.length` occurrences can be skipped, so expanding one more than
/// that finds it. Mirrors web's `nextUncancelledInstance`.
DateTime? nextUncancelledInstance(
    EventRecurrence e, List<DateTime> cancelled, DateTime now) {
  final skip = cancelled.map((d) => d.millisecondsSinceEpoch).toSet();
  // elapsed-time: a ten-year search horizon, mirroring web's TEN_YEARS_MS.
  final xs = expandInstances(e, now, now.add(const Duration(days: 365 * 10)),
      max: skip.length + 1);
  for (final d in xs) {
    if (!skip.contains(d.millisecondsSinceEpoch)) return d;
  }
  return null;
}

/// One pin per club with at least one upcoming event. An event whose series
/// has ended (by `recurrence_until` or `recurrence_count`), whose one-off
/// start has passed, or whose every remaining occurrence is called off is
/// dropped; a club left with none is not pinned. Clubs come back soonest-next
/// first, ties by name then id.
List<ClubEventsPin> groupClubEvents(List<cm.PublicEventPin> rows,
    {DateTime? now}) {
  final at = now ?? DateTime.now();
  final byClub = <String, List<ClubEvent>>{};
  final first = <String, cm.PublicEventPin>{};
  for (final r in rows) {
    final next = nextUncancelledInstance(
      EventRecurrence(
        startsAt: r.startsAt,
        freq: recurrenceFromString(r.recurrenceFreq),
        byday: r.recurrenceByday
            ?.map(weekdayFromCode)
            .whereType<Weekday>()
            .toList(),
        until: r.recurrenceUntil,
        count: r.recurrenceCount,
        timezone: r.timezone,
      ),
      r.cancelledStarts,
      at,
    );
    if (next == null) continue;
    first.putIfAbsent(r.clubId, () => r);
    byClub.putIfAbsent(r.clubId, () => []).add(ClubEvent(
          id: r.id,
          title: r.title,
          next: next,
          timezone: r.timezone,
          recurring: r.recurrenceFreq != null,
        ));
  }
  final pins = <ClubEventsPin>[];
  byClub.forEach((clubId, events) {
    events.sort((a, b) {
      final c = a.next.compareTo(b.next);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    final r = first[clubId]!;
    pins.add(ClubEventsPin(
      clubId: clubId,
      clubName: r.clubName,
      clubSlug: r.clubSlug,
      lat: r.lat,
      lng: r.lng,
      events: events,
    ));
  });
  pins.sort((a, b) {
    final c = a.events.first.next.compareTo(b.events.first.next);
    if (c != 0) return c;
    return compareFoldedNames(a.clubName, a.clubId, b.clubName, b.clubId);
  });
  return pins;
}
