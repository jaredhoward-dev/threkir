import 'explore_viewport.dart' show DistanceBucket;
import 'l10n/gen/app_localizations.dart';

/// The label for a route distance filter choice, in the bands
/// `distanceBucketBounds` filters on: 5 / 10 / 21 km, or 3 / 6 / 13 miles.
/// Shared by Explore and Routes so the two offer the same choices.
String distanceBucketLabel(
        AppLocalizations l10n, DistanceBucket bucket, bool useMiles) =>
    switch (bucket) {
      DistanceBucket.any => l10n.exploreRoutesDistanceAny,
      DistanceBucket.short => useMiles
          ? l10n.exploreRoutesDistanceUnderMi
          : l10n.exploreRoutesDistanceUnderKm,
      DistanceBucket.medium => useMiles
          ? l10n.exploreRoutesDistanceMidMi
          : l10n.exploreRoutesDistanceMidKm,
      DistanceBucket.long => useMiles
          ? l10n.exploreRoutesDistanceLongMi
          : l10n.exploreRoutesDistanceLongKm,
      DistanceBucket.ultra => useMiles
          ? l10n.exploreRoutesDistanceUltraMi
          : l10n.exploreRoutesDistanceUltraKm,
    };
