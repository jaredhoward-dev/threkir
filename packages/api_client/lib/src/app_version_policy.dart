/// One platform's app version policy as `public.app_version_policy` returns
/// it (decisions § 2874): the oldest store build that may still be used and
/// the build the app recommends. Either is null when none is set.
class AppVersionPolicy {
  final String? minimum;
  final String? recommended;

  const AppVersionPolicy({this.minimum, this.recommended});

  static AppVersionPolicy fromRow(Map<String, dynamic> row) {
    String? text(Object? v) =>
        v is String && v.trim().isNotEmpty ? v.trim() : null;
    return AppVersionPolicy(
      minimum: text(row['minimum_version']),
      recommended: text(row['recommended_version']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppVersionPolicy &&
      other.minimum == minimum &&
      other.recommended == recommended;

  @override
  int get hashCode => Object.hash(minimum, recommended);

  @override
  String toString() =>
      'AppVersionPolicy(minimum: $minimum, recommended: $recommended)';
}
