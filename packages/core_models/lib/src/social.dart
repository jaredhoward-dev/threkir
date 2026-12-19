/// Cross-row domain shapes for the social engagement loop.
///
/// `db_rows.dart` mirrors the Postgres schema row-by-row; these
/// classes represent join-style views (a comment + its author
/// profile, a feed entry = run + author, a notification + the
/// resolved actor profile + a slice of the source run / comment)
/// that view code consumes. Living in `core_models` rather than the
/// Flutter client keeps the same shape on web and android — the
/// android `ApiClient` builds these from row joins; the SvelteKit
/// data layer constructs the equivalent TypeScript interfaces from
/// the same Supabase queries.

import 'generated/db_rows.dart';
import 'iso_parse.dart';

/// Compact public-facing user view used everywhere a profile is
/// referenced from another row — feed avatar, kudos giver pills,
/// comment author, notification actor, segment athlete, …
///
/// `UserProfileRow` has more fields (preferred_unit, subscription
/// _tier, parkrun_number) that no social surface needs. Stripping
/// to id + display_name + avatar_url keeps the join payload small
/// and means a profile leak on a public surface can't accidentally
/// expose the parkrun_number.
class PublicProfile {
  final String id;
  final String? displayName;
  final String? avatarUrl;

  const PublicProfile({
    required this.id,
    this.displayName,
    this.avatarUrl,
  });

  factory PublicProfile.fromRow(UserProfileRow r) => PublicProfile(
        id: r.id,
        displayName: r.displayName,
        avatarUrl: r.avatarUrl,
      );

  factory PublicProfile.fromJson(Map<String, dynamic> json) => PublicProfile(
        id: json['id'] as String,
        displayName: json['display_name'] as String?,
        avatarUrl: json['avatar_url'] as String?,
      );
}

/// Profile + follower / following counts + whether the current
/// viewer follows the target. Powers the `/u/[id]`-equivalent
/// profile screen.
class ProfileSummary extends PublicProfile {
  final int followerCount;
  final int followingCount;
  final bool viewerFollows;

  /// The owner made the profile private (decisions § 1967): follows become
  /// requests and the runs / follower lists open only to approved followers.
  final bool profilePrivate;

  /// The viewer has a pending request to follow this profile.
  final bool viewerRequested;

  /// Whether the viewer may read the profile's activity and lists.
  final bool contentVisible;

  const ProfileSummary({
    required super.id,
    super.displayName,
    super.avatarUrl,
    required this.followerCount,
    required this.followingCount,
    required this.viewerFollows,
    this.profilePrivate = false,
    this.viewerRequested = false,
    this.contentVisible = true,
  });

  ProfileSummary copyWith({
    int? followerCount,
    bool? viewerFollows,
    bool? viewerRequested,
    bool? contentVisible,
  }) =>
      ProfileSummary(
        id: id,
        displayName: displayName,
        avatarUrl: avatarUrl,
        followerCount: followerCount ?? this.followerCount,
        followingCount: followingCount,
        viewerFollows: viewerFollows ?? this.viewerFollows,
        profilePrivate: profilePrivate,
        viewerRequested: viewerRequested ?? this.viewerRequested,
        contentVisible: contentVisible ?? this.contentVisible,
      );
}

/// What a follow tap did: followed a public profile at once, or filed a
/// request with a private one. Mirrors web `FollowOutcome`.
enum FollowOutcome { following, requested }

/// One pending request to follow the signed-in user.
class IncomingFollowRequest {
  final PublicProfile requester;
  final DateTime requestedAt;

  const IncomingFollowRequest({
    required this.requester,
    required this.requestedAt,
  });
}

/// One row of the activity feed: a `RunRow` from someone the viewer
/// follows, with the author profile pre-joined so the entry card
/// can render the avatar + display name without a follow-up fetch.
class FeedEntry {
  final RunRow run;
  final PublicProfile author;

  const FeedEntry({required this.run, required this.author});
}

/// Cross-modal activity-feed entry — a run or a public gym workout.
/// Mirrors web's `ActivityFeedEntry` discriminated union (multi_modal.md
/// § Social feed). Carries `id` / `startedAt` so the feed can merge + cursor
/// both kinds on the same window.
sealed class ActivityFeedEntry {
  PublicProfile get author;
  String get id;
  DateTime get startedAt;
}

/// A run surfaced in the feed.
class RunFeedEntry extends ActivityFeedEntry {
  final RunRow run;
  @override
  final PublicProfile author;

  RunFeedEntry({required this.run, required this.author});

  @override
  String get id => run.id;
  @override
  DateTime get startedAt => run.startedAt;
}

/// A public gym workout surfaced in the feed as a "lift card" — only the
/// non-sensitive headline (title / set count / total volume in canonical kg).
/// No notes / RPE / per-set detail leak into the feed.
class LiftFeedEntry extends ActivityFeedEntry {
  @override
  final String id;
  @override
  final DateTime startedAt;
  final String? title;
  final int setCount;
  final double volumeKg;
  @override
  final PublicProfile author;

  LiftFeedEntry({
    required this.id,
    required this.startedAt,
    required this.title,
    required this.setCount,
    required this.volumeKg,
    required this.author,
  });
}

/// A comment with the author profile resolved. Used by the
/// comments thread on run-detail / public-share screens.
class RunCommentWithAuthor {
  final RunCommentRow comment;
  final PublicProfile author;

  const RunCommentWithAuthor({required this.comment, required this.author});
}

/// Notification + resolved actor + a small slice of the source
/// row(s) needed to render the verb line ("Alice gave kudos to your
/// 12 km", "Bob replied to your comment"). The view code shouldn't
/// need a follow-up `runs` fetch to render distance, so we carry
/// `run_distance_m` on the view; same for the comment excerpt.
class NotificationView {
  final NotificationRow row;
  final PublicProfile? actor;
  final double? runDistanceM;
  final String? commentExcerpt;
  final String? eventTitle;
  final String? eventClubSlug;

  /// The event's club kind; a `host` club's event is a runner's posted group
  /// run (decisions § 2982), opened by its id.
  final String? eventClubKind;
  final String? clubName;
  final String? clubSlug;

  /// The name of a park course month-close notice's course; null when the
  /// reader can no longer see the course (its park or segment pulled).
  final String? parkCourseName;

  const NotificationView({
    required this.row,
    this.actor,
    this.runDistanceM,
    this.commentExcerpt,
    this.eventTitle,
    this.eventClubSlug,
    this.eventClubKind,
    this.clubName,
    this.clubSlug,
    this.parkCourseName,
  });

  /// This notification with its row stamped read at [at]. The row half goes
  /// through the generated `copyWith`, so no column — the link to the
  /// notification's target among them — can be dropped by the rebuild
  /// (decisions § 1836). An already-read row keeps its original stamp.
  NotificationView markedRead(DateTime at) => NotificationView(
        row: row.readAt != null ? row : row.copyWith(readAt: at),
        actor: actor,
        runDistanceM: runDistanceM,
        commentExcerpt: commentExcerpt,
        eventTitle: eventTitle,
        eventClubSlug: eventClubSlug,
        eventClubKind: eventClubKind,
        clubName: clubName,
        clubSlug: clubSlug,
        parkCourseName: parkCourseName,
      );
}

/// Per-run kudos + comment count rollup with the viewer's own
/// kudos state. Drives the kudos pill / comment chip on every
/// surface that lists runs.
class EngagementSummary {
  final int kudosCount;
  final bool viewerHasKudos;
  final int commentCount;

  const EngagementSummary({
    required this.kudosCount,
    required this.viewerHasKudos,
    required this.commentCount,
  });
}

/// One row of a segment leaderboard: an effort + the athlete +
/// the rank. Rank is computed client-side after sorting by
/// `time_seconds`, dedupe-by-user.
class SegmentLeaderboardEntry {
  final SegmentEffortRow effort;
  final PublicProfile athlete;
  final int rank;

  const SegmentLeaderboardEntry({
    required this.effort,
    required this.athlete,
    required this.rank,
  });
}

/// One row of the social-people search / suggested list: profile +
/// public-runs count + how many of the viewer's clubs they share +
/// whether the viewer follows them. Drives the People discovery
/// surface (web: `/social?tab=people`, mobile: feed AppBar entry).
class PeopleSuggestion extends PublicProfile {
  final int publicRunsCount;
  final int sharedClubs;
  final bool viewerFollows;

  /// Public @handle (issue #465). Null until the runner claims one.
  final String? handle;

  const PeopleSuggestion({
    required super.id,
    super.displayName,
    super.avatarUrl,
    required this.publicRunsCount,
    required this.sharedClubs,
    required this.viewerFollows,
    this.handle,
  });
}

/// One row of the opt-in "runners nearby" coarse discovery list (issue #466):
/// a runner's public identity plus a coarse distance BUCKET. Never a
/// coordinate and never exact metres — the bucket is computed server-side by
/// `discoverable_runners_near`, which is what stops a caller triangulating
/// someone who opted in. Mirror of web's `NearbyRunner` in
/// `apps/web/src/lib/core/data.ts`.
class NearbyRunner extends PublicProfile {
  /// Index into the shared bucket ladder (`nearby.dart` / `nearby.ts`), not a
  /// distance. Render it through `nearbyBucketUpperBoundM` — never as a number.
  final int bucket;
  final bool viewerFollows;

  const NearbyRunner({
    required super.id,
    super.displayName,
    super.avatarUrl,
    required this.bucket,
    required this.viewerFollows,
  });
}

/// A discoverable public-club event returned by `search_public_events`
/// (the cross-club activity Events surface — web `/social?tab=events`,
/// mobile the Social Events tab). Mirror of the web `PublicEventResult`
/// interface in `apps/web/src/lib/core/data.ts`: an event + its club's
/// name/slug + the cheapest current price, if any. Distinct from the
/// club-scoped event detail row — this is the discovery projection.
class PublicEventResult {
  final String id;
  final String clubId;
  final String clubName;
  final String clubSlug;
  final String title;
  final String category;
  final String? discipline;
  final DateTime startsAt;
  final String? timezone;
  final int? durationMin;
  final String? recurrenceFreq;
  final List<String>? recurrenceByday;
  final int? capacity;
  final int? priceCents;
  final String? currency;

  /// Metres from the search centre to the club's public point; null when the
  /// search had no centre.
  final double? distanceM;

  /// A runner's posted group run (decisions § 2982): [clubName] is then the
  /// host's name, and the row opens the run's own page, never a club.
  final bool hostRun;

  /// The park course the event names (issue #1627), as the read returns it:
  /// the event reads' `park_course` embed shape, or null. The app parses it.
  final Object? parkCourse;

  const PublicEventResult({
    required this.id,
    required this.clubId,
    required this.clubName,
    required this.clubSlug,
    required this.title,
    required this.category,
    this.discipline,
    required this.startsAt,
    this.timezone,
    this.durationMin,
    this.recurrenceFreq,
    this.recurrenceByday,
    this.capacity,
    this.priceCents,
    this.currency,
    this.distanceM,
    this.hostRun = false,
    this.parkCourse,
  });

  factory PublicEventResult.fromRow(Map<String, dynamic> row) {
    final byday = row['recurrence_byday'];
    return PublicEventResult(
      id: row['id'] as String,
      clubId: row['club_id'] as String,
      clubName: row['club_name'] as String,
      clubSlug: row['club_slug'] as String,
      title: row['title'] as String,
      category: row['category'] as String,
      discipline: row['discipline'] as String?,
      startsAt: parseIsoStrictRequired(row['starts_at'], 'starts_at'),
      timezone: row['timezone'] as String?,
      durationMin: (row['duration_min'] as num?)?.toInt(),
      recurrenceFreq: row['recurrence_freq'] as String?,
      recurrenceByday:
          byday is List ? byday.map((e) => e as String).toList() : null,
      capacity: (row['capacity'] as num?)?.toInt(),
      priceCents: (row['price_cents'] as num?)?.toInt(),
      currency: row['currency'] as String?,
      distanceM: (row['distance_m'] as num?)?.toDouble(),
      hostRun: row['host_run'] == true,
      parkCourse: row['park_course'],
    );
  }
}

/// One row of a run's segment-effort summary: the effort + the parent
/// segment + the rank against the segment's leaderboard. Backs the
/// per-run effort chips on the run-detail page.
class SegmentEffortWithSegment {
  final SegmentEffortRow effort;
  final SegmentRow segment;

  /// Null when `segment_effort_ranks` did not answer for this effort. The
  /// rank does not live on the effort row, so an absent answer is a genuinely
  /// unknown standing — never `1`, which is a crown (decisions §746).
  final int? rank;

  const SegmentEffortWithSegment({
    required this.effort,
    required this.segment,
    required this.rank,
  });
}

/// One row of a free-standing catalogue-segment leaderboard (decisions §233).
/// The global-catalogue twin of [SegmentLeaderboardEntry]; mirrors the web
/// `GlobalSegmentLeaderboardEntry` interface.
class GlobalSegmentLeaderboardEntry {
  final GlobalSegmentEffortRow effort;
  final PublicProfile athlete;
  final int rank;

  /// Server-derived: recorded live on the phone or a watch, no import
  /// provenance, scored with the mock check and never rewritten by its owner
  /// after scoring (decisions § 2639). The client never writes it; a row
  /// without the key reads as not verified.
  final bool verified;

  const GlobalSegmentLeaderboardEntry({
    required this.effort,
    required this.athlete,
    required this.rank,
    this.verified = false,
  });
}

/// A park with the calendar year it is now where the park is (`park_season`,
/// migration 20271115002383). Mirrors the web `Park` type.
class ParkListing {
  final ParkRow park;
  final int season;

  /// The calendar month (1-12) it is now where the park is (`park_month`),
  /// read beside [season] so the two agree at midnight on 1 January.
  final int month;

  /// `parks.kind`: `trail` for a long linear trail that belongs to no park,
  /// else `park`. Read from the row beside [park] (decisions § 2582); null
  /// where the column is not there yet, which reads as a park.
  final String? kind;

  const ParkListing({
    required this.park,
    required this.season,
    required this.month,
    this.kind,
  });
}

/// A park course with the catalogue segment it is timed on. [checkpoints] is
/// the raw `checkpoints` jsonb; the app reads it with `parseCourseCheckpoints`.
/// Mirrors the web `ParkCourse` type.
class ParkCourseListing {
  final ParkCourseRow course;
  final GlobalSegmentRow segment;

  const ParkCourseListing({required this.course, required this.segment});
}

/// One listed park course as the park lists read it (`fetchAllParkCourses`):
/// the facts a list row and a park card show, and its segment's stored
/// preview in place of the whole line, so the read stays small however many
/// courses the catalogue holds (decisions § 2706). It is not a
/// [ParkCourseListing], so a course screen cannot be handed one; it reads its
/// own course by [id]. Mirrors the web `ParkCourseSummary` type.
class ParkCourseSummary {
  /// The `park_courses` columns the list reads, and its segment's
  /// (`global_segments`) as an embed, never `waypoints`.
  static const String select =
      'id, park_id, slug, status, laps, course_shape, '
      'global_segments(id, name, distance_m, surface, preview)';

  final String id;
  final String parkId;
  final String slug;
  final String status;
  final int? laps;
  final String courseShape;
  final String segmentId;
  final String name;
  final double distanceM;

  /// `road`, `trail` or `mixed` for a catalogue course; null when the segment
  /// has none. Read by the Races & courses course filter.
  final String? surface;

  /// `global_segments.preview` as stored, `{line, box}`; the app reads it with
  /// `parseCoursePreview`.
  final Object? preview;

  const ParkCourseSummary({
    required this.id,
    required this.parkId,
    required this.slug,
    required this.status,
    this.laps,
    required this.courseShape,
    required this.segmentId,
    required this.name,
    required this.distanceM,
    this.surface,
    this.preview,
  });

  /// One row of [select]; null when RLS hid the segment (a pulled one).
  static ParkCourseSummary? fromRow(Map<String, dynamic> row) {
    final segment = row['global_segments'];
    if (segment is! Map) return null;
    // PostgREST may send a numeric as a string; the row types read both.
    final distance = segment['distance_m'];
    return ParkCourseSummary(
      id: row['id'] as String,
      parkId: row['park_id'] as String,
      slug: row['slug'] as String,
      status: row['status'] as String,
      laps: (row['laps'] as num?)?.toInt(),
      courseShape: row['course_shape'] as String,
      segmentId: segment['id'] as String,
      name: segment['name'] as String,
      distanceM: distance is num
          ? distance.toDouble()
          : double.tryParse('$distance') ?? double.nan,
      surface: switch (segment['surface']) {
        final String s when s.trim().isNotEmpty => s,
        _ => null,
      },
      preview: segment['preview'],
    );
  }
}

/// One catalogue segment as Segments explore reads it
/// (`fetchGlobalSegmentSummaries`): what its pin, card, list row and filters
/// show, and its stored preview in place of its line, so the read stays small
/// however many segments the catalogue holds (decisions § 2728). It is not a
/// [GlobalSegmentRow], so the detail screen cannot be handed one; it reads its
/// own segment by [id]. Mirrors the web `GlobalSegmentSummary` type.
class GlobalSegmentSummary {
  /// The `global_segments` columns the explore read selects, never
  /// `waypoints`. Mirrors web `GLOBAL_SEGMENT_SUMMARY_COLUMNS`.
  static const String select =
      'id, name, surface, region, distance_m, elevation_m, preview';

  final String id;
  final String name;
  final String surface;
  final String? region;
  final double distanceM;
  final double? elevationM;

  /// `global_segments.preview` as stored, `{line, box}`; the app reads it with
  /// `parseCoursePreview`.
  final Object? preview;

  const GlobalSegmentSummary({
    required this.id,
    required this.name,
    required this.surface,
    this.region,
    required this.distanceM,
    this.elevationM,
    this.preview,
  });

  static double? _numeric(Object? v) =>
      v is num ? v.toDouble() : (v == null ? null : double.tryParse('$v'));

  /// One row of [select]. PostgREST may send a numeric as a string.
  factory GlobalSegmentSummary.fromRow(Map<String, dynamic> row) =>
      GlobalSegmentSummary(
        id: row['id'] as String,
        name: row['name'] as String,
        surface: row['surface'] as String,
        region: row['region'] as String?,
        distanceM: _numeric(row['distance_m']) ?? double.nan,
        elevationM: _numeric(row['elevation_m']),
        preview: row['preview'],
      );
}

/// The fastest visible time on a park course in its park's current season
/// (`park_course_records`). Mirrors the web `ParkCourseRecord` type.
class ParkCourseRecord {
  final int season;
  final double timeSeconds;
  final String? displayName;

  const ParkCourseRecord({
    required this.season,
    required this.timeSeconds,
    this.displayName,
  });
}

/// The fastest time on a catalogue segment's board and the caller's own place
/// on it (`global_segment_board_standing`, decisions § 3003), counted past the
/// rows a board page shows. Mirrors the web `BoardStanding`.
class BoardStanding {
  /// Null when nobody is on the board.
  final double? leaderSeconds;

  /// The caller's place, time and verified flag; null when they hold none.
  final ({int rank, double seconds, bool verified})? mine;

  const BoardStanding({this.leaderSeconds, this.mine});
}

/// One row of the most-completions board on a catalogue segment
/// (`global_segment_completions`): distinct local days with a visible effort.
/// Tied counts share a rank. Mirrors the web `CompletionsEntry`.
class GlobalSegmentCompletionsEntry {
  final PublicProfile athlete;
  final int completions;
  final DateTime lastCompletedAt;
  final int rank;

  const GlobalSegmentCompletionsEntry({
    required this.athlete,
    required this.completions,
    required this.lastCompletedAt,
    required this.rank,
  });
}

/// One catalogue-segment effort a run earned, joined to the segment and ranked.
/// The global-catalogue twin of [SegmentEffortWithSegment]; mirrors the web
/// `GlobalSegmentEffortWithSegment` interface.
class GlobalSegmentEffortWithSegment {
  final GlobalSegmentEffortRow effort;
  final GlobalSegmentRow segment;

  /// Null when `global_segment_effort_ranks` did not answer for this effort —
  /// same contract as [SegmentEffortWithSegment.rank].
  final int? rank;

  const GlobalSegmentEffortWithSegment({
    required this.effort,
    required this.segment,
    required this.rank,
  });
}

/// A single (lat, lng) sample returned by `heatmap_points_in_bbox`.
/// Mobile mirror of the web `HeatmapPoint` interface; renders as a
/// low-opacity circle on the heatmap layer so stacking creates the
/// heat-density visual.
class HeatmapPoint {
  final double lat;
  final double lng;

  const HeatmapPoint({required this.lat, required this.lng});
}

/// A discoverable public route pin returned by `discoverable_routes_in_bbox`.
/// Mobile mirror of the web `DiscoverableRoutePin` interface — featured /
/// popular / friends' / hidden-gem routes the discovery map drops a pin
/// at (the start point).
class DiscoverableRoutePin {
  final String id;
  final String name;
  final String? slug;
  final bool featured;
  final double distanceM;
  final double? elevationM;
  final String surface;
  final int runCount;
  final double lat;
  final double lng;

  /// Published by a verified organiser (migration 20271021000030). Official
  /// routes rank first; outside the `official` lens at most a quarter of the
  /// viewport's pins rank ahead of community routes.
  final bool official;

  const DiscoverableRoutePin({
    required this.id,
    required this.name,
    this.slug,
    required this.featured,
    required this.distanceM,
    this.elevationM,
    required this.surface,
    required this.runCount,
    required this.lat,
    required this.lng,
    this.official = false,
  });
}

/// A club pin returned by `clubs_in_bbox`. Mobile mirror of the web
/// club-pin shape used by the discovery map's club layer.
class ClubPin {
  final String id;
  final String name;
  final String? slug;
  final String? avatarUrl;
  final String? locationLabel;
  final int memberCount;
  final double lat;
  final double lng;

  /// Verified clubs rank first in `clubs_in_bbox` (migration
  /// 20271021000031); the club sheet carries the badge.
  final bool isVerified;

  const ClubPin({
    required this.id,
    required this.name,
    this.slug,
    this.avatarUrl,
    this.locationLabel,
    required this.memberCount,
    required this.lat,
    required this.lng,
    this.isVerified = false,
  });
}

/// An upcoming verified race returned by `upcoming_races_in_bbox` (migration
/// 20271125002408). Mobile mirror of the web `UpcomingRacePin`: the pin sits
/// at a publicly shown course's start, else the listing's location.
/// [official] races (claimed by a verified organiser club) rank first.
class UpcomingRacePin {
  final String id;
  final String name;

  /// `YYYY-MM-DD`, the race's local calendar day.
  final String raceDate;
  final int? distanceM;
  final String? locationLabel;
  final bool official;
  final bool hasCourse;
  final double lat;
  final double lng;

  const UpcomingRacePin({
    required this.id,
    required this.name,
    required this.raceDate,
    this.distanceM,
    this.locationLabel,
    this.official = false,
    this.hasCourse = false,
    required this.lat,
    required this.lng,
  });
}

/// A public club event returned by `public_events_in_bbox` (migration
/// 20280202120000) for Explore's Events layer. [lat]/[lng] are the CLUB's
/// public point; the meeting point is never returned. A recurring series
/// comes back as its definition, for the client to expand to its next
/// occurrence, skipping [cancelledStarts] (the occurrences called off, from
/// now on). Mirrors the web `ClubEventRow`.
class PublicEventPin {
  final String id;
  final String title;
  final DateTime startsAt;
  final String? timezone;
  final String? recurrenceFreq;
  final List<String>? recurrenceByday;
  final DateTime? recurrenceUntil;
  final int? recurrenceCount;
  final List<DateTime> cancelledStarts;
  final String clubId;
  final String clubName;
  final String? clubSlug;
  final double lat;
  final double lng;

  /// A runner's posted group run (decisions § 2982): its club is the run's
  /// hidden host club, [clubName] the host's name, and the pin is the run's
  /// public meeting point.
  final bool hostRun;

  /// The park course the event names (issue #1627), as the read returns it:
  /// the event reads' `park_course` embed shape, or null. The app parses it.
  final Object? parkCourse;

  const PublicEventPin({
    required this.id,
    required this.title,
    required this.startsAt,
    this.timezone,
    this.recurrenceFreq,
    this.recurrenceByday,
    this.recurrenceUntil,
    this.recurrenceCount,
    this.cancelledStarts = const [],
    required this.clubId,
    required this.clubName,
    this.clubSlug,
    required this.lat,
    required this.lng,
    this.hostRun = false,
    this.parkCourse,
  });
}

/// The closest thing per layer to a point, from `explore_nearest` (migration
/// 20280126100000): Explore's empty view offers it instead of a bare "nothing
/// here". [layer] is `routes`, `races` or `events` (migration 20280202130000:
/// the closest public club with an upcoming public event, by its public point,
/// never a meeting point). Mirrors the web `ExploreNearest`.
class ExploreNearestHit {
  final String layer;
  final String id;
  final String name;
  final double lat;
  final double lng;
  final double distanceM;

  const ExploreNearestHit({
    required this.layer,
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    required this.distanceM,
  });
}

/// One row of `happening_near` (migration 20280130100000, decisions § 2902):
/// something with a public location around a point. [kind] is `event`,
/// `club`, `race`, `park_course` or `route`, or `fallback` for the single row
/// that says nothing is within the widened radius. [details] is the RPC's
/// per-kind jsonb.
class HappeningNearRow {
  final String kind;
  final String? id;
  final String name;
  final double? lat;
  final double? lng;
  final double? distanceM;
  final DateTime? startsAt;
  final Map<String, dynamic> details;
  final double? searchRadiusM;
  final bool widened;
  final bool fallback;

  const HappeningNearRow({
    required this.kind,
    this.id,
    this.name = '',
    this.lat,
    this.lng,
    this.distanceM,
    this.startsAt,
    this.details = const {},
    this.searchRadiusM,
    this.widened = false,
    this.fallback = false,
  });

  factory HappeningNearRow.fromRow(Map<String, dynamic> row) {
    final details = row['details'];
    return HappeningNearRow(
      kind: row['kind'] as String,
      id: row['id'] as String?,
      name: (row['name'] as String?) ?? '',
      lat: (row['lat'] as num?)?.toDouble(),
      lng: (row['lng'] as num?)?.toDouble(),
      distanceM: (row['distance_m'] as num?)?.toDouble(),
      startsAt: parseIsoStrictValue(row['starts_at']),
      details: details is Map ? details.cast<String, dynamic>() : const {},
      searchRadiusM: (row['search_radius_m'] as num?)?.toDouble(),
      widened: row['widened'] == true,
      fallback: row['fallback'] == true || row['kind'] == 'fallback',
    );
  }
}

/// A safety contact the owner added (decisions §131). Mobile mirror of the
/// web `SafetyContact` interface. Carries only the owner-readable columns the
/// settings list shows — never `confirm_token` (the email-link capability) or
/// `owner_id`. `confirmedAt == null` means pending (the contact hasn't opted
/// in yet, so no finish alerts are sent).
///
/// [contactPhone] and [smsOptInAt] are the two halves of the SMS escalation
/// leg (migration `20270410_001`): the owner stores the number, the CONTACT
/// consents to being texted. Both are required before an SMS is ever
/// enqueued, which is why [isSmsReachable] reads them together — a stored
/// number on its own reaches nobody.
class SafetyContact {
  final String id;
  final String contactEmail;
  final String? contactPhone;
  final String? contactUserId;
  final DateTime? confirmedAt;
  final DateTime? smsOptInAt;
  final DateTime createdAt;

  const SafetyContact({
    required this.id,
    required this.contactEmail,
    this.contactPhone,
    this.contactUserId,
    this.confirmedAt,
    this.smsOptInAt,
    required this.createdAt,
  });

  bool get isConfirmed => confirmedAt != null;

  /// Whether an overdue alert would actually reach this contact by SMS. The
  /// scan's join requires all three, so anything less is email-only.
  bool get isSmsReachable =>
      isConfirmed && contactPhone != null && smsOptInAt != null;

  /// A number is on file but the contact has not consented to SMS — the
  /// state the owner must not read as "SMS is on".
  bool get isSmsAwaitingOptIn => contactPhone != null && smsOptInAt == null;

  factory SafetyContact.fromJson(Map<String, dynamic> json) => SafetyContact(
        id: json['id'] as String,
        contactEmail: json['contact_email'] as String,
        contactPhone: json['contact_phone'] as String?,
        contactUserId: json['contact_user_id'] as String?,
        confirmedAt: parseIsoStrictValue(json['confirmed_at']),
        smsOptInAt: parseIsoStrictValue(json['sms_opt_in_at']),
        createdAt: parseIsoStrictRequired(json['created_at'], 'created_at'),
      );
}

/// A pending safety-contact request addressed to the signed-in user's account
/// email (decisions §131). Mobile mirror of the web `PendingSafetyRequest`
/// interface. Returned by the `my_pending_safety_requests` SECURITY DEFINER
/// RPC, which only ever surfaces rows whose `contact_email` equals the
/// caller's own email — so it leaks nothing about other users.
class PendingSafetyRequest {
  final String id;
  final String ownerName;

  /// Whether the owner stored a phone number for this relationship. The RPC
  /// reports the FACT, never the number — so the confirm surface can offer
  /// the SMS opt-in only where it would do something, without disclosing a
  /// third party's phone to the person being asked.
  final bool hasPhone;
  final DateTime createdAt;

  const PendingSafetyRequest({
    required this.id,
    required this.ownerName,
    this.hasPhone = false,
    required this.createdAt,
  });

  factory PendingSafetyRequest.fromJson(Map<String, dynamic> json) =>
      PendingSafetyRequest(
        id: json['id'] as String,
        ownerName: (json['owner_name'] as String?) ?? '',
        hasPhone: json['has_phone'] == true,
        createdAt: parseIsoStrictRequired(json['created_at'], 'created_at'),
      );
}

/// A relationship in which SOMEONE ELSE named the signed-in user as their
/// safety contact and the user confirmed — the mirror image of
/// [SafetyContact], and the only place `set_safety_sms_opt_in` can be called
/// from once the confirm step is behind you. Mobile mirror of the web
/// `SafetyContactOf` interface (`apps/web/src/lib/core/data.ts`).
///
/// [hasPhone] reports the FACT that the owner stored a number, never the
/// digits — the same posture `my_pending_safety_requests` takes. It gates
/// whether the SMS consent toggle would do anything; there is no owner
/// UPDATE policy, so a contact could not correct a wrong number from here
/// even if it were shown.
class SafetyContactOf {
  final String id;
  final String ownerId;
  final String? ownerName;
  final bool hasPhone;
  final DateTime? smsOptInAt;
  final DateTime createdAt;

  const SafetyContactOf({
    required this.id,
    required this.ownerId,
    this.ownerName,
    this.hasPhone = false,
    this.smsOptInAt,
    required this.createdAt,
  });

  bool get isSmsOptedIn => smsOptInAt != null;

  factory SafetyContactOf.fromJson(
    Map<String, dynamic> json,
    String? ownerName,
  ) =>
      SafetyContactOf(
        id: json['id'] as String,
        ownerId: json['owner_id'] as String,
        ownerName: ownerName,
        hasPhone: json['contact_phone'] != null,
        smsOptInAt: parseIsoStrictValue(json['sms_opt_in_at']),
        createdAt: parseIsoStrictRequired(json['created_at'], 'created_at'),
      );
}

/// A public achievement-badge award from someone the viewer follows, paired
/// with the awardee's profile — the feed badge-strip entry. Mobile mirror of
/// the web `BadgeAwardFeedEntry` interface (`apps/web/src/lib/core/data.ts`).
/// Public rows only (RLS), newest first, cursor-paged over `(earned_at, id)`.
class BadgeAwardEntry {
  final AchievementRow badge;
  final String authorId;
  final String? authorName;
  final String? authorAvatarUrl;

  const BadgeAwardEntry({
    required this.badge,
    required this.authorId,
    this.authorName,
    this.authorAvatarUrl,
  });
}
