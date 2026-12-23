// Which keys of an archived row this build's schema can actually accept.
//
// A restore reads rows out of a ZIP the user supplied, so the column set is
// whatever build wrote the archive — and PostgREST refuses a payload naming a
// column the table does not have (PGRST204) for the WHOLE row. An archive
// written before `runs.kind` was dropped (migration `20261206_001`) therefore
// failed every run it carried, one 400 at a time, after each run's track blob
// had already been uploaded to Storage: a restore that imports nothing and
// leaves an orphaned object per run behind. Dropping the unknown key instead
// lands the rest of the row, which is the same call the profile's own
// `subscription_tier` / `subscription_at` / `parkrun_number` removes make.
//
// The three sets are stated here rather than derived at runtime because
// stating them is what makes a column a migration ADDS fail:
// `restore_columns_test.dart` reads the `col*` constants out of the generated
// `db_rows.dart` and demands set EQUALITY, so a new column has to be admitted
// here deliberately instead of being silently discarded off every archive
// that carries it. That is the same both-directions check the web side gets
// from `satisfies Record<keyof Insertable<T>, true>`, which Dart has no
// structural analogue for.
//
// The moderation and derived-cache columns stay in the sets on purpose. They
// are frozen server-side by `20270704000003`, which REVERTS a non-service-role
// write rather than raising, so listing them costs nothing and re-spelling the
// freeze list here would be a second copy of it to drift. `runs.updated_at`
// stays for the same reason: since `20270918000005` the server stamps it on
// every write, so an archive's value is overwritten rather than refused.
const Set<String> kRunRestoreColumns = <String>{
  'activity_type',
  'concluded_at',
  'created_at',
  'distance_m',
  'duration_s',
  'elevation_gain_m',
  'event_id',
  'external_id',
  'fastest_10k_s',
  'fastest_5k_s',
  'fastest_half_marathon_s',
  'fastest_marathon_s',
  'hr_series_url',
  'id',
  'is_dnf',
  'is_public',
  'followers_only',
  'metadata',
  'race_listing_id',
  'route_id',
  'safety_audience',
  'source',
  'started_at',
  'track_url',
  'updated_at',
  'user_id',
};

/// Who may see a row. A run or route the account still holds keeps the
/// audience it has now: an old file must not show again what its owner has
/// hidden since (decisions § 3211). A row the restore adds takes the file's.
const Set<String> kAudienceColumns = <String>{
  'is_public',
  'followers_only',
  'safety_audience',
};

const Set<String> kRouteRestoreColumns = <String>{
  'club_id',
  'created_at',
  'description',
  'distance_m',
  'elevation_m',
  'featured_at',
  'geom',
  'geom_public',
  'id',
  'is_featured',
  'is_public',
  'followers_only',
  'is_starred',
  'name',
  'official_distance_m',
  'run_count',
  'shadow_hidden',
  'slug',
  'start_point',
  'surface',
  'tags',
  'updated_at',
  'user_id',
  'waypoints',
};

// `set_count`, `volume_kg` and `exercise_key` are the server's own work over
// the sets, so they are left out and worked out again as the sets land.
const Set<String> kServerDerivedLogColumns = <String>{
  'exercise_key',
  'set_count',
  'volume_kg',
};

const Set<String> kGymWorkoutRestoreColumns = <String>{
  'created_at',
  'duration_s',
  'external_id',
  'id',
  'is_public',
  'last_modified_at',
  'metadata',
  'notes',
  'started_at',
  'title',
  'user_id',
};

const Set<String> kGymSetRestoreColumns = <String>{
  'duration_s',
  'exercise_id',
  'exercise_name',
  'id',
  'reps',
  'rpe',
  'set_index',
  'set_type',
  'weight_kg',
  'workout_id',
};

const Set<String> kFoodLogRestoreColumns = <String>{
  'calories',
  'carbs_g',
  'cholesterol_mg',
  'created_at',
  'external_id',
  'fat_g',
  'fiber_g',
  'id',
  'is_estimate',
  'is_public',
  'item_name',
  'last_modified_at',
  'logged_by_connector',
  'meal_slot',
  'product_ref',
  'protein_g',
  'saturated_fat_g',
  'sodium_mg',
  'started_at',
  'sugar_g',
  'user_id',
};

/// What a route copied into another account leaves behind: its public address
/// and its club belong to the original, and the rest is the server's own.
const Set<String> kRouteCopyLeftBehind = <String>{
  'club_id',
  'featured_at',
  'is_featured',
  'run_count',
  'shadow_hidden',
  'slug',
};

const Set<String> kProfileRestoreColumns = <String>{
  'age_confirmed_at',
  'ai_disclosure_version',
  'avatar_url',
  'billing_issue_at',
  'coach_consent_at',
  'created_at',
  'date_of_birth',
  'display_name',
  'gender',
  'handle',
  'health_data_consent_at',
  'height_cm',
  'id',
  'onboarded_at',
  'parkrun_number',
  'preferred_unit',
  'profile_private',
  'shadow_hidden',
  'subscription_at',
  'subscription_tier',
  'terms_accepted_at',
  'tier_updated_event_ts',
};

/// The row as this build's schema can accept it, plus the names that were not
/// columns of it.
class KeptColumns {
  const KeptColumns(this.row, this.dropped);

  final Map<String, dynamic> row;
  final List<String> dropped;
}

/// Filter [row] down to [columns], reporting what was left behind.
///
/// A `Set.contains` is an exact membership test on a decoded JSON map, so the
/// prototype-chain hazard the web half has to spell `Object.hasOwn` for —
/// `constructor` / `toString` / `__proto__` all answering true through `in` —
/// does not arise here.
KeptColumns keepKnownColumns(
  Map<String, dynamic> row,
  Set<String> columns,
) {
  final kept = <String, dynamic>{};
  final dropped = <String>[];
  for (final key in row.keys) {
    if (columns.contains(key)) {
      kept[key] = row[key];
    } else {
      dropped.add(key);
    }
  }
  return KeptColumns(kept, dropped);
}
